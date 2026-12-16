import Foundation

// Read-only subset of zmk-studio-messages (6cb4c28). Studio uses protobuf
// wire types 0 and 2, with AB/AC/AD framing across arbitrary transport chunks.
struct StudioFrame {
    private var receiving = false, escaped = false
    private var bytes = Data()
    static func encode(_ payload: Data) -> Data {
        var result = Data([0xab])
        for b in payload {
            if (0xab...0xad).contains(b) { result.append(0xac) }
            result.append(b)
        }
        result.append(0xad)
        return result
    }
    mutating func feed(_ b: UInt8) -> Data? {
        if !escaped && b == 0xab { receiving = true; bytes = Data(); return nil }
        guard receiving else { return nil }
        if !escaped && b == 0xad { receiving = false; return bytes }
        if !escaped && b == 0xac { escaped = true; return nil }
        escaped = false
        if bytes.count >= 1_048_576 { receiving = false; bytes = Data() }
        else { bytes.append(b) }
        return nil
    }
}

struct Proto {
    enum Failure: Error { case invalid }
    var numbers = [Int: Int]()
    var fields = [Int: [Data]]()
    static func varint(_ value: Int) -> Data {
        var n = value, bytes = Data()
        while n >= 128 { bytes.append(UInt8(n & 127) | 128); n >>= 7 }
        bytes.append(UInt8(n))
        return bytes
    }
    static func number(_ field: Int, _ n: Int) -> Data { varint(field << 3) + varint(n) }
    static func message(_ field: Int, _ bytes: Data) -> Data {
        varint(field << 3 | 2) + varint(bytes.count) + bytes
    }
    init(_ data: Data) throws {
        var i = data.startIndex
        func read() throws -> Int {
            var n = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard i < data.endIndex else { throw Failure.invalid }
                let b = data[i]; i += 1
                n |= Int(b & 127) << shift
                if b < 128 && n <= 0xffffffff { return n }
            }
            throw Failure.invalid
        }
        while i < data.endIndex {
            let tag = try read(), field = tag >> 3
            guard field > 0 else { throw Failure.invalid }
            switch tag & 7 {
            case 0: numbers[field] = try read()
            case 2:
                let length = try read()
                guard length <= data.endIndex - i else { throw Failure.invalid }
                fields[field, default: []].append(data.subdata(in: i..<(i + length)))
                i += length
            default: throw Failure.invalid
            }
        }
    }
    func child(_ field: Int) throws -> Proto {
        guard let data = fields[field]?.first else { throw Failure.invalid }
        return try Proto(data)
    }
    func string(_ field: Int) -> String {
        String(decoding: fields[field]?.first ?? Data(), as: UTF8.self)
    }
}

struct StudioBinding {
    let id, a, b: Int
    init(_ data: Data) throws {
        let p = try Proto(data)
        let encoded = p.numbers[1] ?? 0 // sint32, unlike the unsigned parameters
        id = (encoded >> 1) ^ -(encoded & 1)
        a = p.numbers[2] ?? 0
        b = p.numbers[3] ?? 0
    }

    static func usage(_ value: Int) -> String {
        let page = (value >> 16) & 255, code = value & 65535
        let names = ["Enter","Esc","Backspace","Tab","Space","-","=","[","]","\\","#",";","'","`",",",".","/","Caps"]
        let navigation = ["Print","Scroll","Pause","Insert","Home","PgUp","Delete","End","PgDn","→","←","↓","↑"]
        let mods = ["⌃","⇧","⌥","⌘","R⌃","R⇧","R⌥","R⌘"]
        let key: String
        switch (page, code) {
        case (7, 4...29): key = String(UnicodeScalar(65 + code - 4)!)
        case (7, 30...39): key = String((code - 29) % 10)
        case (7, 40...57): key = names[code - 40]
        case (7, 58...69): key = "F\(code - 57)"
        case (7, 70...82): key = navigation[code - 70]
        case (7, 104...115): key = "F\(code - 91)"
        case (7, 224...231): key = mods[code - 224]
        case (12, 0xe2): key = "Mute"
        case (12, 0xe9): key = "Vol+"
        case (12, 0xea): key = "Vol−"
        case (12, 0xcd): key = "Play/Pause"
        default: key = String(format: "0x%X", value & 0xffffff)
        }
        return mods.indices.filter { value & (1 << (24 + $0)) != 0 }.map { mods[$0] }.joined() + key
    }

    func legend(_ behaviors: [Int: String], _ layers: [Int: String],
                _ legends: [String: [String: String]]) -> Keycap {
        let name = behaviors[id] ?? "Behavior \(id)"
        // Follow the behavior, not the key position or firmware-local numeric ID.
        if let label = legends["\(name) \(a) \(b)"] ?? legends[name] { return Keycap(label) }
        let target = layers[a] ?? "Layer \(a)"
        switch name.lowercased() {
        case "key press": return Keycap(Self.usage(a))
        case "sticky key": return Keycap(["t": Self.usage(a), "h": "sticky"])
        case "mod-tap": return Keycap(["t": Self.usage(b), "h": Self.usage(a)])
        case "layer-tap": return Keycap(["t": Self.usage(b), "h": target])
        case "momentary layer": return Keycap(["t": target, "h": "hold"])
        case "sticky layer": return Keycap(["t": target, "h": "sticky"])
        case "toggle layer": return Keycap(["t": target, "h": "toggle"])
        case "to layer": return Keycap(["t": target, "h": "select"])
        case "transparent": return Keycap("▽")
        case "none", "no operation": return Keycap("")
        default:
            let caption = name.contains("_") ? name.split(separator: "_").joined(separator: " ").capitalized : name
            return Keycap(["t": caption, "h": b != 0 ? "\(a), \(b)" : a != 0 ? "\(a)" : ""])
        }
    }
}

final class StudioReader {
    enum Request { case lockState, keymap, behavior(Int) }
    let count: Int
    let legends: [String: [String: String]]
    let send: (Data) -> Void
    let changed: (String) -> Void
    private var frame = StudioFrame()
    private var sequence = Int.random(in: 1...60000)
    private var pending: Request?
    private var dirty = false
    private var names = [Int: String]()
    private var bindings = [Int: [StudioBinding]]()
    private var behaviors = [Int: String]()
    private var needed = [Int]()
    private(set) var snapshot = [Int: [Keycap]]()

    init(count: Int, legends: [String: [String: String]] = [:], send: @escaping (Data) -> Void, changed: @escaping (String) -> Void) {
        self.legends = legends
        self.count = count; self.send = send; self.changed = changed
    }
    func start() { request(.lockState) }
    private func request(_ kind: Request) {
        pending = kind
        sequence = sequence % 65535 + 1
        let body: Data
        switch kind {
        case .lockState: body = Proto.message(3, Proto.number(2, 1))
        case .keymap: body = Proto.message(5, Proto.number(1, 1))
        case .behavior(let id): body = Proto.message(4, Proto.message(2, Proto.number(1, id)))
        }
        send(StudioFrame.encode(Proto.number(1, sequence) + body))
    }
    private func locked() {
        pending = nil; dirty = false
        changed("Locked — use Studio Unlock")
    }
    private func refresh() {
        if pending != nil { dirty = true; return }
        dirty = false
        changed("Reading keymap…")
        request(.keymap)
    }
    func receive(_ data: Data) {
        for byte in data {
            guard let payload = frame.feed(byte) else { continue }
            do { try handle(Proto(payload)) }
            catch { pending = nil; changed("Invalid Studio response — retry sync") }
        }
    }
    private func handle(_ response: Proto) throws {
        if response.fields[2] != nil {
            let event = try response.child(2)
            if event.fields[2] != nil, let state = try event.child(2).numbers[1] {
                if state == 1 { pending = nil; refresh() } else { locked() }
            } else if event.fields[5] != nil { refresh() }
            return
        }
        let reply = try response.child(1)
        guard reply.numbers[1] == sequence, let kind = pending else { return }
        pending = nil
        if reply.fields[2] != nil {
            if try reply.child(2).numbers[2] == 1 { locked(); return }
            if case .behavior = kind { advance(); return }
            changed("Studio request failed — retry sync")
            return
        }
        switch kind {
        case .lockState:
            if try reply.child(3).numbers[2] == 1 { refresh() } else { locked() }
        case .keymap:
            let map = try reply.child(5).child(1)
            var next = [Int: [StudioBinding]](), labels = [Int: String]()
            for data in map.fields[1] ?? [] {
                let layer = try Proto(data), id = layer.numbers[1] ?? 0
                let keys = try (layer.fields[3] ?? []).map(StudioBinding.init)
                guard keys.count == count, next[id] == nil else {
                    changed("Layout mismatch — check layouts.json"); return
                }
                next[id] = keys
                labels[id] = layer.string(2).isEmpty ? "Layer \(id)" : layer.string(2)
            }
            guard !next.isEmpty else { throw Proto.Failure.invalid }
            bindings = next; names = labels
            let ids = Set(next.values.flatMap { $0.map(\.id) })
            needed = ids.filter { $0 >= 0 && $0 <= 65535 && behaviors[$0] == nil }.sorted(by: >)
            advance()
        case .behavior(let id):
            let details = try reply.child(4).child(2)
            guard (details.numbers[1] ?? 0) == id else { throw Proto.Failure.invalid }
            if !details.string(2).isEmpty { behaviors[id] = details.string(2) }
            advance()
        }
    }
    private func advance() {
        if dirty { refresh(); return }
        if let id = needed.popLast() { request(.behavior(id)); return }
        snapshot = bindings.mapValues { $0.map { $0.legend(behaviors, names, legends) } }
        changed("Synced")
    }
}
