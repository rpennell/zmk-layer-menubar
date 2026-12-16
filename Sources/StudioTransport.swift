import CoreBluetooth
import IOKit.hid
import IOKit.serial

// Only attach to a keyboard that has already sent a valid layer report.
// All callbacks, including serial reads, are serialized on the main queue.
final class StudioSession: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private let product: String
    private let location: UInt32?
    private let layout: KeyboardLayout
    private let changed: () -> Void
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rpc: CBCharacteristic?
    private let service = CBUUID(string: "00000000-0196-6107-c967-c5cfb1c2482a")
    private let characteristic = CBUUID(string: "00000001-0196-6107-c967-c5cfb1c2482a")
    private var source: DispatchSourceRead?
    private var port: IONotificationPortRef?
    private var iterator: io_iterator_t = 0
    private var fd: Int32 = -1
    private(set) var status = "Connecting…"
    private(set) lazy var reader = StudioReader(count: layout.keys.count, legends: layout.legends ?? [:], send: { [weak self] in self?.write($0) },
                                                changed: { [weak self] in self?.update($0) })

    init(device: IOHIDDevice, layout: KeyboardLayout, changed: @escaping () -> Void) {
        product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
        location = (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.uint32Value
        self.layout = layout
        self.changed = changed
        super.init()
    }
    func start(transport: String, allowPrompt: Bool) {
        if transport.lowercased().contains("bluetooth") {
            // An ad-hoc rebuild can look like a new app to macOS. Don't prompt
            // on launch; only an explicit sync request may ask for new access.
            switch CBManager.authorization {
            case .notDetermined where !allowPrompt:
                update("Bluetooth access needed — choose Retry Studio Sync")
                return
            case .denied, .restricted:
                update("Bluetooth blocked — check Privacy & Security")
                return
            default: break
            }
            central = CBCentralManager(delegate: self, queue: .main,
                options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else if transport == "USB", let location, location != 0 {
            watchSerial()
        } else { update("Unsupported connection") }
    }
    private func update(_ text: String) {
        status = text
        changed()
    }
    deinit {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        source?.cancel()
        if iterator != 0 { IOObjectRelease(iterator) }
        if let port { IONotificationPortDestroy(port) }
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager.state == .poweredOn else {
            update(manager.state == .unauthorized ? "Bluetooth permission required" : "Bluetooth unavailable")
            return
        }
        let matches = manager.retrieveConnectedPeripherals(withServices: [service, CBUUID(string: "1812")])
            .filter { $0.name?.caseInsensitiveCompare(product) == .orderedSame }
        guard matches.count == 1, let device = matches.first else {
            update(matches.isEmpty ? "No connected Studio device — retry sync" : "Ambiguous Bluetooth name")
            return
        }
        peripheral = device
        device.delegate = self
        manager.connect(device)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        update("Bluetooth connection failed")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        rpc = nil
        update("Bluetooth disconnected")
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            update("Studio service unavailable"); return
        }
        peripheral.discoverCharacteristics([characteristic], for: found)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let found = service.characteristics?.first(where: { $0.uuid == characteristic }) else {
            update("Studio RPC unavailable"); return
        }
        rpc = found
        peripheral.setNotifyValue(true, for: found)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.isNotifying else { update("Studio subscription failed"); return }
        update("Checking lock…")
        reader.start()
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let data = characteristic.value, error == nil { reader.receive(data) }
        else { update("Bluetooth read failed") }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if error != nil { update("Bluetooth write failed") }
    }

    private func watchSerial() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { update("USB unavailable"); return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        update("Waiting for USB Studio port")
        let result = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
            IOServiceMatching(kIOSerialBSDServiceValue), { context, iterator in
                guard let context else { return }
                Unmanaged<StudioSession>.fromOpaque(context).takeUnretainedValue().discoverSerial(iterator)
            }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
        if result == KERN_SUCCESS { discoverSerial(iterator) } else { update("USB discovery failed") }
    }
    private func discoverSerial(_ iterator: io_iterator_t) {
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { return }
            defer { IOObjectRelease(entry) }
            let flags = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            guard fd < 0,
                  let usb = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, "locationID" as CFString,
                                                           nil, flags) as? NSNumber, usb.uint32Value == location,
                  let path = IORegistryEntryCreateCFProperty(entry, kIOCalloutDeviceKey as CFString,
                                                            nil, 0)?.takeRetainedValue() as? String,
                  path.hasPrefix("/dev/cu.usbmodem") else { continue }
            openSerial(path)
        }
    }
    private func openSerial(_ path: String) {
        let handle = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard handle >= 0 else { update("USB busy — close Studio and retry"); return }
        var original = termios()
        guard tcgetattr(handle, &original) == 0 else { close(handle); update("Serial unavailable"); return }
        var raw = original
        cfmakeraw(&raw)
        cfsetspeed(&raw, speed_t(B115200))
        guard tcsetattr(handle, TCSANOW, &raw) == 0 else { close(handle); update("Serial setup failed"); return }
        fd = handle
        let input = DispatchSource.makeReadSource(fileDescriptor: handle, queue: .main)
        input.setCancelHandler {
            var saved = original
            tcsetattr(handle, TCSANOW, &saved)
            close(handle)
        }
        input.setEventHandler { [weak self] in
            guard let self else { return }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let n = read(handle, &bytes, bytes.count)
            if n > 0 { self.reader.receive(Data(bytes.prefix(n))) }
            else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                self.source?.cancel()
                self.fd = -1
                self.update("USB disconnected")
            }
        }
        source = input
        input.resume()
        update("Checking lock…")
        reader.start()
    }
    private func write(_ data: Data) {
        if let rpc, let peripheral {
            peripheral.writeValue(data, for: rpc, type: .withResponse)
        } else if fd >= 0 {
            let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n != data.count { update("USB write failed — retry sync") }
        }
    }
}
