import Foundation

/// A recognised word. The box is in fractions of the page, measured from its top left.
struct Word: Codable, Hashable, Sendable { var text: String; var x: Float, y: Float, w: Float, h: Float; var line: Int }

enum Paper: String, CaseIterable, Sendable {
    case auto, a4, letter
    var label: String { switch self { case .auto: "Fit to scan"; case .a4: "A4"; case .letter: "US Letter" } }
    var size: (w: Float, h: Float) { switch self { case .auto: (0, 0); case .a4: (595.28, 841.89); case .letter: (612, 792) } }
}

/// Something that locks the contents of a PDF with a password.
protocol PdfLock { var id: Data { get }; var entry: String { get }; func lock(_ d: Data) throws -> Data }

extension Data { var hex: String { let c = Array("0123456789ABCDEF".utf8); return String(decoding: flatMap { [c[Int($0 >> 4)], c[Int($0 & 15)]] }, as: UTF8.self) } }

/// Writes a PDF of JPEG pages with recognised words laid invisibly on top, so it can be searched and copied from.
final class Pdf {
    private let out: (Data) throws -> Void
    private let lock: PdfLock?
    private var pos = 0
    private var offsets: [Int] = []
    private var pages: [Int] = []
    private var catalog = 0, tree = 0, font = 0, info = 0

    private func put(_ d: Data) throws { try out(d); pos += d.count }
    private func put(_ s: String) throws { try put(Data(s.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })) }
    private func reserve() -> Int { offsets.append(-1); return offsets.count }
    private func obj(_ id: Int, _ body: String) throws { offsets[id - 1] = pos; try put("\(id) 0 obj\n\(body)\nendobj\n") }
    /// Text inside the file's own notes. In a locked file it has to be locked as well.
    private func text(_ b: Data) throws -> String { "<" + (try lock?.lock(b) ?? b).hex + ">" }
    private func stream(_ id: Int, _ dict: String, _ plain: Data) throws {
        let data = try lock?.lock(plain) ?? plain
        offsets[id - 1] = pos
        try put("\(id) 0 obj\n<<\(dict)/Length \(data.count)>>\nstream\n"); try put(data); try put("\nendstream\nendobj\n")
    }

    init(lock: PdfLock? = nil, _ out: @escaping (Data) throws -> Void) throws {
        self.out = out; self.lock = lock
        try put("%PDF-1.\(lock == nil ? 5 : 7)\n%\u{e2}\u{e3}\u{cf}\u{d3}\n")
        catalog = reserve(); tree = reserve(); font = reserve(); info = reserve()
        let cid = reserve(), uni = reserve(), desc = reserve()
        try obj(font, "<</Type/Font/Subtype/Type0/BaseFont/Hidden/Encoding/Identity-H/DescendantFonts[\(cid) 0 R]/ToUnicode \(uni) 0 R>>")
        try obj(cid, "<</Type/Font/Subtype/CIDFontType2/BaseFont/Hidden/CIDSystemInfo<</Registry \(text(Data("Adobe".utf8)))/Ordering \(text(Data("Identity".utf8)))/Supplement 0>>/DW 500/FontDescriptor \(desc) 0 R>>")
        try obj(desc, "<</Type/FontDescriptor/FontName/Hidden/Flags 4/FontBBox[0 0 500 1000]/ItalicAngle 0/Ascent 800/Descent -200/CapHeight 700/StemV 80>>")
        // Character codes are UTF-16 units, mapped to themselves 256 at a time (a range may not cross a high byte).
        var map = "/CIDInit/ProcSet findresource begin\n12 dict begin\nbegincmap\n/CMapName/Hidden def\n/CMapType 2 def\n1 begincodespacerange\n<0000><FFFF>\nendcodespacerange\n"
        for from in stride(from: 0, to: 256, by: 100) {
            let to = min(256, from + 100)
            map += "\(to - from) beginbfrange\n"
            for hi in from..<to { let s = hex(hi, 2); map += "<\(s)00><\(s)FF><\(s)00>\n" }
            map += "endbfrange\n"
        }
        map += "endcmap\nCMapName currentdict/CMap defineresource pop\nend\nend"
        try stream(uni, "", Data(map.utf8))
    }

    func page(_ jpeg: Data, _ w: Int, _ h: Int, _ paper: Paper, _ words: [Word]) throws {
        let W = Float(w), H = Float(h)
        var pw = paper.size.w, ph = paper.size.h
        if paper == .auto {
            // Same paper area as A4, in the scan's own shape.
            let k = (Paper.a4.size.w * Paper.a4.size.h / (W * H)).squareRoot(); pw = W * k; ph = H * k
        } else if w > h { swap(&pw, &ph) }
        let k = min(pw / W, ph / H)
        let iw = W * k, ih = H * k, x0 = (pw - iw) / 2, y0 = (ph - ih) / 2
        var c = "q \(n(iw)) 0 0 \(n(ih)) \(n(x0)) \(n(y0)) cm /I Do Q\n"
        if !words.isEmpty {
            c += "BT 3 Tr\n"
            for (i, wd) in words.enumerated() {
                let units = Array(wd.text.utf16); if units.isEmpty { continue }
                let size = max(1, wd.h * ih)
                let last = i + 1 >= words.count || words[i + 1].line != wd.line
                var s = units.map { hex(Int($0), 4) }.joined()
                if !last { s += "0020" }
                let scale = wd.w * iw / (Float(units.count) * 0.5 * size) * 100
                c += "/F \(n(size)) Tf \(n(scale)) Tz 1 0 0 1 \(n(x0 + wd.x * iw)) \(n(y0 + (1 - wd.y - wd.h * 0.8) * ih)) Tm <\(s)> Tj\n"
            }
            c += "ET"
        }
        let img = reserve(), body = reserve(), page = reserve()
        try stream(img, "/Type/XObject/Subtype/Image/Width \(w)/Height \(h)/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode", jpeg)
        try stream(body, "", Data(c.utf8))
        try obj(page, "<</Type/Page/Parent \(tree) 0 R/MediaBox[0 0 \(n(pw)) \(n(ph))]/Resources<</XObject<</I \(img) 0 R>>/Font<</F \(font) 0 R>>>>/Contents \(body) 0 R>>")
        pages.append(page)
    }

    func finish(_ title: String) throws {
        try obj(tree, "<</Type/Pages/Count \(pages.count)/Kids[\(pages.map { "\($0) 0 R" }.joined(separator: " "))]>>")
        try obj(catalog, "<</Type/Catalog/Pages \(tree) 0 R\(lock == nil ? "" : "/Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 8>>>>")>>")
        try obj(info, "<</Title \(text(Data([0xFE, 0xFF] + title.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] })))/Producer \(text(Data("Flatleaf".utf8)))>>")
        var more = ""
        if let lock { let e = reserve(); try obj(e, lock.entry); more = "/Encrypt \(e) 0 R/ID[<\(lock.id.hex)><\(lock.id.hex)>]" }
        let xref = pos
        try put("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n")
        for o in offsets { let s = String(o); try put(String(repeating: "0", count: max(0, 10 - s.count)) + s + " 00000 n \n") }
        try put("trailer\n<</Size \(offsets.count + 1)/Root \(catalog) 0 R/Info \(info) 0 R\(more)>>\nstartxref\n\(xref)\n%%EOF\n")
    }

    private func n(_ v: Float) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(v)) }
    private func hex(_ v: Int, _ digits: Int) -> String { let s = String(v, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, digits - s.count)) + s }
}

/// Picks a likely title: the tallest line of real words in the top part of the page. `shape` is the page's width / height.
/// Gives none for a sideways page, where every line would look tall.
func suggestTitle(_ words: [Word], _ shape: Float) -> String? {
    let long = words.filter { $0.text.count >= 4 }
    if long.filter({ $0.w * shape < $0.h }).count * 2 > long.count { return nil }
    var best: (Float, String)?
    for l in Dictionary(grouping: words, by: \.line).sorted(by: { $0.key < $1.key }).map(\.value) {
        let t = l.map(\.text).joined(separator: " "), letters = t.filter(\.isLetter).count
        if l[0].y >= 0.45 || letters < 3 || letters * 2 <= t.count { continue }
        let score = l.map(\.h).reduce(0, +) / Float(l.count) - l[0].y * 0.01
        if best == nil || score > best!.0 { best = (score, t) }
    }
    guard let t = best?.1 else { return nil }
    let s = t.replacingOccurrences(of: "[\\\\/:*?\"<>|\\n]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    return s.isEmpty ? nil : String(s.prefix(60))
}

/// A title turned into a file name that is safe everywhere. Names are limited to 255 bytes, and many scripts use 3 per letter.
func fileName(_ title: String) -> String {
    let edge = CharacterSet(charactersIn: ". ")
    let s = title.replacingOccurrences(of: "[\\\\/:*?\"<>|\\p{Cntrl}]", with: "-", options: .regularExpression).trimmingCharacters(in: edge)
    var out = "", bytes = 0
    for c in s { bytes += String(c).utf8.count; if bytes > 180 { break }; out.append(c) }
    out = out.trimmingCharacters(in: edge)
    return out.isEmpty ? "Scan" : out
}
