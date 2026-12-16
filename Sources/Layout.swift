import Foundation
import CoreGraphics

struct KeyPosition: Decodable {
    let x, y: CGFloat
    var width, height, rotation, rx, ry: CGFloat?

    var rect: CGRect { CGRect(x: x, y: y, width: width ?? 1, height: height ?? 1) }
    var transform: CGAffineTransform {
        let cx = rx ?? rect.midX, cy = ry ?? rect.midY
        return CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: (rotation ?? 0) * .pi / 180)
            .translatedBy(x: -cx, y: -cy)
    }
    var valid: Bool {
        let values: [CGFloat?] = [x, y, width, height, rotation, rx, ry]
        return values.compactMap { $0 }.allSatisfy { abs($0) < 100000 }
            && (width ?? 1) > 0 && (height ?? 1) > 0 && (rx == nil) == (ry == nil)
    }
}

struct KeyboardLayout: Decodable {
    let name, productContains: String
    var vendorID, productID: UInt16?
    var keymap: String?
    var legends: [String: [String: String]]?
    let keys: [KeyPosition]

    var bounds: CGRect {
        keys.reduce(CGRect.null) { $0.union($1.rect.applying($1.transform)) }
    }

    func matches(product: String, vendor: UInt16?, id: UInt16?) -> Bool {
        product.localizedCaseInsensitiveContains(productContains)
            && (vendorID == nil || vendorID == vendor)
            && (productID == nil || productID == id)
    }

    static func decode(_ data: Data) throws -> [Self] {
        let layouts = try JSONDecoder().decode([Self].self, from: data)
        for layout in layouts {
            let file = layout.keymap ?? "keymap.json"
            guard !layout.name.isEmpty,
                  !layout.productContains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !file.contains("/"), file.hasSuffix(".json"),
                  !layout.keys.isEmpty, layout.keys.allSatisfy({ $0.valid }),
                  layout.bounds.width > 0, layout.bounds.height > 0 else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid layout: \(layout.name)"))
            }
        }
        return layouts
    }

    // Preserve standalone builds that shipped without a layout file.
    static let legacy = KeyboardLayout(name: "Toucan", productContains: "Toucan", keys: (0..<42).map { (i: Int) -> KeyPosition in
        let col = i < 36 ? i % 12 : i - 33
        return KeyPosition(x: CGFloat(col) + (col >= 6 ? 0.5 : 0), y: CGFloat(i / 12))
    })
}

struct KeyboardProfile {
    let layout: KeyboardLayout
    let map: Keymap?

    static func load(from directories: [URL]) -> [Self] {
        func find(_ name: String) -> URL? {
            directories.lazy.map { $0.appendingPathComponent(name) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        var layouts = [KeyboardLayout.legacy]
        if let url = find("layouts.json") ?? find("default-layouts.json") {
            do { layouts = try KeyboardLayout.decode(Data(contentsOf: url)) }
            catch {
                fputs("Cannot load \(url.path): \(error)\n", stderr)
                return []
            }
        }
        return layouts.map { layout in
            let map = find(layout.keymap ?? "keymap.json").flatMap {
                try? Keymap(data: Data(contentsOf: $0), count: layout.keys.count)
            }
            return Self(layout: layout, map: map)
        }
    }
}
