import Foundation

/// Every scan in one ZIP file, which Flatleaf on iPhone and on Android can both read. Each scan has a folder with its photos
/// and recognised words, and then `doc.json`: a scan only counts once that has been read. Finished pages are left out, because
/// they are drawn again from the photos. Nothing in the ZIP is squeezed: photos would not get any smaller.
enum Backup {
    static let mark = "flatleaf.json"
    struct NotOurs: Error {}
    struct Damaged: Error {}

    enum Part: Equatable { case doc(String), photo(String, String), words(String, String) }
    /// What an entry is, by its name. Anything unexpected is refused, so nothing can be written outside a scan's own folder.
    static func part(_ name: String) -> Part? {
        func plain(_ s: Substring) -> Bool { (1...64).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 } }
        let l = name.split(separator: "/", omittingEmptySubsequences: false)
        guard l.count == 2, plain(l[0]) else { return nil }
        let d = String(l[0]); if l[1] == "doc.json" { return .doc(d) }
        for (end, photo) in [(".src.jpg", true), (".words.json", false)] where l[1].hasSuffix(end) {
            let p = l[1].dropLast(end.count); if plain(p) { return photo ? .photo(d, String(p)) : .words(d, String(p)) }
        }
        return nil
    }

    // MARK: How a scan is written down. The Android app keeps its scans like this.

    struct Line: Codable { var w: Float, c: Int32, g: Int, p: [Float]
        init(_ s: Stroke) { w = s.width; c = Int32(bitPattern: s.color); g = s.group; p = s.pts.flatMap { [$0.x, $0.y] } }
        var stroke: Stroke { Stroke(pts: stride(from: 0, to: p.count - 1, by: 2).map { Pt(p[$0], p[$0 + 1]) }, width: w, color: UInt32(bitPattern: c), group: g) }
    }
    struct Sheet: Codable { var id: String, quad: [Float], filter: String, bright: Float, contrast: Float, turn: Int, erase: [Line], ink: [Line], w: Int, h: Int, rev: Int, ready: Bool, text: String? }
    struct Scan: Codable { var id: String, title: String, auto: Bool, created: Int64, modified: Int64, pages: [Sheet] }

    static func json(_ w: [Word]) throws -> Data { try JSONSerialization.data(withJSONObject: w.map { [$0.text, Double($0.x), Double($0.y), Double($0.w), Double($0.h), $0.line] as [Any] }) }
    static func words(_ d: Data) throws -> [Word] {
        guard let a = try JSONSerialization.jsonObject(with: d) as? [[Any]] else { throw Damaged() }
        return try a.map { r in
            guard r.count == 6, let t = r[0] as? String else { throw Damaged() }
            let n = r.dropFirst().compactMap { ($0 as? NSNumber)?.doubleValue }; guard n.count == 5 else { throw Damaged() }
            return Word(text: t, x: Float(n[0]), y: Float(n[1]), w: Float(n[2]), h: Float(n[3]), line: Int(n[4]))
        }
    }

    // MARK: The ZIP file

    final class Writer {
        private let out: (Data) throws -> Void
        private var pos: UInt64, list = Data(), n = 0
        /// `from` is where in the file writing starts; only tests set it.
        init(from: UInt64 = 0, _ out: @escaping (Data) throws -> Void) throws {
            pos = from; self.out = out
            try put(Backup.mark, Data(#"{"app":"Flatleaf","format":1}"#.utf8))
        }
        private func write(_ d: Data) throws { try out(d); pos += UInt64(d.count) }

        func put(_ name: String, _ d: Data) throws {
            let nm = Data(name.utf8), at = pos, far = at >= 0xFFFFFFFF
            // Version, plain UTF-8 name, not squeezed, 1 January 1980, checksum, size twice, length of the name.
            var h = Data(); h.add(UInt16(far ? 45 : 20)); h.add(UInt16(0x0800)); h.add(UInt16(0)); h.add(UInt16(0)); h.add(UInt16(33)); h.add(Backup.sum(d)); h.add(UInt32(d.count)); h.add(UInt32(d.count)); h.add(UInt16(nm.count))
            var a = Data(); a.add(UInt32(0x04034b50)); a.append(h); a.add(UInt16(0)); a.append(nm)
            try write(a); try write(d)
            list.add(UInt32(0x02014b50)); list.add(UInt16(45)); list.append(h); list.add(UInt16(far ? 12 : 0))
            list.add(UInt16(0)); list.add(UInt16(0)); list.add(UInt16(0)); list.add(UInt32(0)); list.add(far ? 0xFFFFFFFF : UInt32(at)); list.append(nm)
            // Past 4 GB the place no longer fits its field and goes in a longer one.
            if far { list.add(UInt16(1)); list.add(UInt16(8)); list.add(at) }
            n += 1
        }

        func finish() throws {
            let at = pos, size = UInt64(list.count), far = at >= 0xFFFFFFFF || n >= 0xFFFF
            try write(list)
            var e = Data()
            if far {
                let here = pos
                e.add(UInt32(0x06064b50)); e.add(UInt64(44)); e.add(UInt16(45)); e.add(UInt16(45)); e.add(UInt32(0)); e.add(UInt32(0)); e.add(UInt64(n)); e.add(UInt64(n)); e.add(size); e.add(at)
                e.add(UInt32(0x07064b50)); e.add(UInt32(0)); e.add(here); e.add(UInt32(1))
            }
            let k = UInt16(min(n, 0xFFFF))
            e.add(UInt32(0x06054b50)); e.add(UInt16(0)); e.add(UInt16(0)); e.add(k); e.add(k); e.add(UInt32(size)); e.add(far ? 0xFFFFFFFF : UInt32(at)); e.add(UInt16(0))
            try write(e)
        }
    }

    /// Reads a backup from front to back and hands over each part in turn. The first thing in the file says what it is.
    static func read(_ f: FileHandle, _ each: (Part, Data) throws -> Void) throws {
        func take(_ n: Int) throws -> Data { let d = n == 0 ? Data() : try f.read(upToCount: n) ?? Data(); guard d.count == n else { throw Damaged() }; return d }
        var ours = false
        while true {
            let sig = try f.read(upToCount: 4) ?? Data()
            if sig.count == 4 && ours && (sig.num(0, 4) == 0x02014b50 || sig.num(0, 4) == 0x06054b50) { return }
            guard sig.count == 4, sig.num(0, 4) == 0x04034b50 else { if ours { throw Damaged() }; throw NotOurs() }
            let h = try take(26), size = h.num(14, 4), name = String(decoding: try take(Int(h.num(22, 2))), as: UTF8.self)
            if !ours && name != mark { throw NotOurs() }
            ours = true
            _ = try take(Int(h.num(24, 2)))
            // Only files as Flatleaf writes them: not squeezed, with their size up front.
            guard h.num(2, 2) & 9 == 0, h.num(4, 2) == 0, h.num(18, 4) == size, size < 512 << 20 else { throw Damaged() }
            let d = try take(Int(size))
            guard sum(d) == UInt32(h.num(10, 4)) else { throw Damaged() }
            if let p = part(name) { try each(p, d) }
        }
    }

    private static let table: [UInt32] = (0..<256).map { (i: UInt32) in (0..<8).reduce(i) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
    /// The checksum ZIP files use (CRC-32).
    static func sum(_ d: Data) -> UInt32 {
        table.withUnsafeBufferPointer { t in d.withUnsafeBytes { b in
            var c: UInt32 = 0xFFFFFFFF
            for x in b.bindMemory(to: UInt8.self) { c = t[Int((c ^ UInt32(x)) & 255)] ^ (c >> 8) }
            return c ^ 0xFFFFFFFF
        } }
    }
}

private extension Data {
    /// Adds a number, its smallest byte first.
    mutating func add<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    func num(_ at: Int, _ n: Int) -> UInt64 { (0..<n).reversed().reduce(0) { $0 << 8 | UInt64(self[startIndex + at + $1]) } }
}
