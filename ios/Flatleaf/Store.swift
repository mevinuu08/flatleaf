import SwiftUI
import Vision
import PDFKit
import OSLog
import os

let log = Logger(subsystem: "app.flatleaf.scan", category: "app")

/// One page: the untouched photo plus a list of edits. The finished picture is always redrawn from the photo.
struct Page: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var quad = Quad.full
    var look = Look.clean
    var bright: Float = 0, contrast: Float = 0
    var turn = 0
    var erase: [Stroke] = [], ink: [Stroke] = []
    var w = 3, h = 4
    var rev = 0
    var ready = false
    /// Recognised text; nil until it has been read.
    var text: String?
    var failed = false
    /// Reading failed this time; it is tried again when the app next starts.
    var unread = false

    enum CodingKeys: CodingKey { case id, quad, look, bright, contrast, turn, erase, ink, w, h, rev, ready, text }

    func sameEdits(_ o: Page) -> Bool { quad == o.quad && look == o.look && bright == o.bright && contrast == o.contrast && turn == o.turn && erase == o.erase && ink == o.ink }
    var unfinished: Bool { !ready || text == nil }
}

struct Doc: Identifiable, Hashable, Codable, Sendable {
    var id: String, title: String, autoTitle: Bool, created: Date, modified: Date
    var pages: [Page]
}

/// Scans as they are written in a backup, and back again.
extension Backup.Scan {
    init(_ d: Doc) {
        func ms(_ t: Date) -> Int64 { Int64((t.timeIntervalSince1970 * 1000).rounded()) }
        self.init(id: d.id, title: d.title, auto: d.autoTitle, created: ms(d.created), modified: ms(d.modified), pages: d.pages.map { p in
            Backup.Sheet(id: p.id, quad: p.quad.list.flatMap { [$0.x, $0.y] }, filter: p.look.rawValue.uppercased(), bright: p.bright, contrast: p.contrast, turn: p.turn, erase: p.erase.map(Backup.Line.init), ink: p.ink.map(Backup.Line.init),
                         w: p.w, h: p.h, rev: p.rev, ready: p.ready, text: p.text) })
    }
    var doc: Doc {
        get throws {
            func day(_ t: Int64) -> Date { Date(timeIntervalSince1970: Double(t) / 1000) }
            return try Doc(id: id, title: title, autoTitle: auto, created: day(created), modified: day(modified), pages: pages.map { s in
                guard s.quad.count == 8, let look = Look(rawValue: s.filter.lowercased()), s.w > 0, s.h > 0 else { throw Backup.Damaged() }
                let q = (0..<4).map { Pt(s.quad[$0 * 2], s.quad[$0 * 2 + 1]) }
                // Drawn again from the photo, whatever the backup says about finished pages.
                return Page(id: s.id, quad: Quad(q[0], q[1], q[2], q[3]), look: look, bright: s.bright, contrast: s.contrast, turn: s.turn & 3, erase: s.erase.map(\.stroke), ink: s.ink.map(\.stroke), w: s.w, h: s.h, text: s.text)
            })
        }
    }
}

/// Where everything is kept.
enum Files {
    static let root = URL.applicationSupportDirectory.appending(path: "docs")
    static func dir(_ doc: String) -> URL { root.appending(path: doc) }
    static func json(_ doc: String) -> URL { dir(doc).appending(path: "doc.json") }
    static func gone(_ doc: String) -> URL { dir(doc).appending(path: "gone") }
    static func src(_ doc: String, _ p: String) -> URL { dir(doc).appending(path: "\(p).src.jpg") }
    static func out(_ doc: String, _ p: Page) -> URL { dir(doc).appending(path: "\(p.id).\(p.rev).jpg") }
    static func thumb(_ doc: String, _ p: Page) -> URL { dir(doc).appending(path: "\(p.id).\(p.rev).t.jpg") }
    static func words(_ doc: String, _ p: String) -> URL { dir(doc).appending(path: "\(p).words.json") }
    static func list(_ u: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] }
    static func remove(_ u: URL) { try? FileManager.default.removeItem(at: u) }
    /// The page a file belongs to.
    static func page(_ u: URL) -> String { String(u.lastPathComponent.prefix { $0 != "." }) }
    static func temp(_ name: String) -> URL { URL.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)") }

    static func words(_ doc: String, _ p: Page) -> [Word] {
        guard let t = p.text, !t.isEmpty, let d = try? Data(contentsOf: words(doc, p.id)) else { return [] }
        return (try? JSONDecoder().decode([Word].self, from: d)) ?? []
    }
}

/// Something on its way in: a photo or a file, copied to a temporary place when its turn comes.
struct Incoming { let name: String?; let fetch: () async throws -> URL }

func offMain<T>(_ f: @escaping () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try autoreleasepool { try f() } }.value
}

/// All documents. State is changed on the main thread only; pictures are made one at a time in the background.
@MainActor @Observable
final class Store {
    static let shared = Store()

    private(set) var docs: [Doc] = []
    private(set) var importing = 0
    /// False until the saved scans have been read from disk.
    private(set) var loaded = false
    var message: String?

    // Settings
    private static let saved = UserDefaults.standard
    var look = Look(rawValue: saved.string(forKey: "look") ?? "") ?? .clean { didSet { Self.saved.set(look.rawValue, forKey: "look") } }
    var nameFromHeading = saved.object(forKey: "heading") as? Bool ?? true { didSet { Self.saved.set(nameFromHeading, forKey: "heading") } }
    var lock = saved.bool(forKey: "lock") { didSet { Self.saved.set(lock, forKey: "lock") } }
    /// How pages were last sent or saved, offered first the next time.
    var format = Format(rawValue: saved.string(forKey: "format") ?? "") ?? .pdf { didSet { Self.saved.set(format.rawValue, forKey: "format") } }
    /// The hint about holding and dragging pages is shown until it has been done once.
    var knowsDrag = saved.bool(forKey: "drag") { didSet { Self.saved.set(knowsDrag, forKey: "drag") } }
    var signatures = (try? JSONDecoder().decode([[Stroke]].self, from: saved.data(forKey: "signatures") ?? Data())) ?? [] { didSet { Self.saved.set(try? JSONEncoder().encode(signatures), forKey: "signatures") } }

    /// Something just deleted, which can still be brought back. Its files are kept until `end` runs.
    final class Undo { let text: String, restore: () -> Void, end: () -> Void
        init(_ text: String, restore: @escaping () -> Void, end: @escaping () -> Void) { self.text = text; self.restore = restore; self.end = end } }
    private(set) var undo: Undo?
    @ObservationIgnored private var hidden = Set<String>()
    /// Pages still arriving for a scan that was just deleted, kept in case it is brought back.
    @ObservationIgnored private var late: [String: [Page]] = [:]

    /// Everything that changes files runs here, in the order it was asked for.
    private let disk = DispatchQueue(label: "app.flatleaf.disk", qos: .userInitiated)
    /// Drawing and reading each go one page at a time, but side by side: the next page is drawn while the last is read.
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The newest state of each scan still to be saved, so that several changes in a row are saved once.
    private let waiting = OSAllocatedUnfairLock(initialState: [String: Doc]())
    /// What a backup is busy with, or nil.
    private(set) var copying: String?

    private init() {}

    func start() {
        guard !loaded, tail == nil else { return }
        tail = Task {
            let found: [Doc] = await withCheckedContinuation { c in disk.async { c.resume(returning: Self.load()) } }
            // A file opened from another app can start a scan before this is done; it is then both here and on disk.
            docs += found.filter { doc($0.id) == nil }; loaded = true
            for d in found { for p in d.pages where p.unfinished { make(d.id, p.id) } }
        }
    }

    private nonisolated static func load() -> [Doc] {
        try? FileManager.default.createDirectory(at: Files.root, withIntermediateDirectories: true)
        // Exports stay for a day in case another app is still sending them.
        for u in Files.list(.temporaryDirectory) {
            let age = -((try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast).timeIntervalSinceNow
            if u.lastPathComponent.hasPrefix("import") || (u.lastPathComponent.hasPrefix("out") && age > 86_400) { Files.remove(u) }
        }
        let dirs = Files.list(Files.root), found = OSAllocatedUnfairLock(initialState: [Doc]())
        // Several at a time: with many scans this is most of what the app does before it can be used.
        DispatchQueue.concurrentPerform(iterations: dirs.count) { i in if let d = open(dirs[i]) { found.withLock { $0.append(d) } } }
        return found.withLock { $0 }.sorted { $0.modified > $1.modified }
    }

    private nonisolated static func open(_ dir: URL) -> Doc? {
        let id = dir.lastPathComponent, json = Files.json(id)
        // Photos whose scan was never saved, or was deleted. An unreadable scan is left alone.
        if FileManager.default.fileExists(atPath: Files.gone(id).path) || !FileManager.default.fileExists(atPath: json.path) { Files.remove(dir); return nil }
        do {
            let d = try JSONDecoder().decode(Doc.self, from: Data(contentsOf: json))
            // Files of deleted pages, if the app was closed before they were removed.
            let keep = Set(d.pages.map(\.id) + ["doc"])
            for f in Files.list(dir) where !keep.contains(Files.page(f)) { Files.remove(f) }
            return d
        } catch { log.error("cannot read a scan: \(error)"); return nil }
    }

    func doc(_ id: String) -> Doc? { docs.first { $0.id == id } }
    func page(_ doc: String, _ id: String) -> Page? { self.doc(doc)?.pages.first { $0.id == id } }
    private static func newId() -> String { String(UUID().uuidString.lowercased().prefix(13)) }

    // MARK: Changes to documents

    private func put(_ d: Doc) {
        if let i = docs.firstIndex(where: { $0.id == d.id }) { docs[i] = d } else { docs.insert(d, at: 0) }
        let id = d.id; waiting.withLock { $0[id] = d }
        disk.async { [waiting] in
            guard let d = waiting.withLock({ $0.removeValue(forKey: id) }) else { return }
            do {
                try FileManager.default.createDirectory(at: Files.dir(d.id), withIntermediateDirectories: true)
                try JSONEncoder().encode(d).write(to: Files.json(d.id), options: .atomic)
            } catch { log.error("save failed: \(error)"); Task { @MainActor in self.message = "Could not save. Is the storage full?" } }
        }
    }

    func newDoc(_ title: String? = nil) -> String {
        let now = Date(), id = Self.newId()
        put(Doc(id: id, title: title ?? "Scan " + now.formatted(.dateTime.day().month().year().hour().minute()), autoTitle: title == nil, created: now, modified: now, pages: []))
        return id
    }

    func rename(_ id: String, _ t: String) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var d = doc(id), !t.isEmpty else { return }
        d.title = String(t.prefix(120)); d.autoTitle = false; d.modified = Date(); put(d)
    }

    /// Shows "Undo" for a while. Only the latest deletion can be undone.
    private func offer(_ u: Undo) {
        settle(); undo = u
        Task { try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning ? 25 : 7)); if undo === u { settle() } }
    }
    /// Makes the last deletion final.
    func settle() { let u = undo; undo = nil; u?.end() }
    func takeBack() { let u = undo; undo = nil; u?.restore() }

    func delete(_ ids: Set<String>) {
        settle()
        let old = docs.filter { ids.contains($0.id) }; if old.isEmpty { return }
        let keys = old.map(\.id)
        hidden.formUnion(keys); docs.removeAll { keys.contains($0.id) }
        // Marked on disk, so that a deleted scan stays deleted if the app is closed before "Undo" runs out.
        disk.async { for k in keys { FileManager.default.createFile(atPath: Files.gone(k).path, contents: nil) } }
        offer(Undo(old.count == 1 ? "Scan deleted" : "\(old.count) scans deleted", restore: { [self] in
            hidden.subtract(keys)
            disk.async { for k in keys { Files.remove(Files.gone(k)) } }
            let back = old.map { d in var d = d; d.pages += late.removeValue(forKey: d.id) ?? []; return d }
            for d in back { put(d); for p in d.pages where p.unfinished { make(d.id, p.id) } }
            // Deleted before its first page came in, and none of the files could be opened.
            if importing == 0 { drop(back.filter(\.pages.isEmpty).map(\.id)) }
        }, end: { [self] in hidden.subtract(keys); for k in keys { late[k] = nil }; drop(keys) }))
    }

    /// Removes documents for good.
    private func drop(_ ids: [String]) {
        if ids.isEmpty { return }
        docs.removeAll { ids.contains($0.id) }
        disk.async { for i in ids { Files.remove(Files.dir(i)) } }
    }

    /// Puts the pages of the later documents after those of the first.
    func merge(_ ids: [String]) {
        if importing > 0 { message = "Wait until the import has finished."; return }
        settle()
        work { [self] in
            // Pages are only handed over to be read from the queue this runs in, so nothing is read while files are copied.
            await reading?.value
            let all = ids.compactMap(doc)
            guard let first = all.first, all.count > 1 else { return }
            let ok: Bool = await withCheckedContinuation { c in disk.async {
                do {
                    for d in all.dropFirst() { for f in Files.list(Files.dir(d.id)) where Files.page(f) != "doc" && f.lastPathComponent != "gone" {
                        let to = Files.dir(first.id).appending(path: f.lastPathComponent)
                        Files.remove(to); try FileManager.default.copyItem(at: f, to: to)
                    } }
                    c.resume(returning: true)
                } catch { log.error("merge: \(error)"); c.resume(returning: false) }
            } }
            if !ok { message = "Could not combine them. Nothing was changed."; return }
            guard var now = doc(first.id) else { return }
            let rest = all.dropFirst().compactMap { doc($0.id) }, more = there(first.id, rest.flatMap(\.pages))
            now.pages += more; now.modified = Date(); put(now)
            for p in more where p.unfinished { make(first.id, p.id) }
            drop(rest.map(\.id)); message = "Combined into “\(now.title)”."
        }
    }

    /// Pages whose files were just copied to `doc`. One that was drawn anew in the meantime has to be drawn there too.
    private func there(_ doc: String, _ l: [Page]) -> [Page] { l.map { p in var q = p; if q.ready && !FileManager.default.fileExists(atPath: Files.out(doc, p).path) { q.ready = false }; return q } }

    /// Puts copies of some pages in a scan of their own.
    func copyOut(_ doc: String, _ ids: Set<String>) {
        work { [self] in
            await reading?.value
            let id = Self.newId()
            let ok: Bool = await withCheckedContinuation { c in disk.async {
                do {
                    try FileManager.default.createDirectory(at: Files.dir(id), withIntermediateDirectories: true)
                    for f in Files.list(Files.dir(doc)) where ids.contains(Files.page(f)) { try FileManager.default.copyItem(at: f, to: Files.dir(id).appending(path: f.lastPathComponent)) }
                    c.resume(returning: true)
                } catch { log.error("copy: \(error)"); c.resume(returning: false) }
            } }
            guard ok, let d = self.doc(doc), case let pages = there(id, d.pages.filter { ids.contains($0.id) }), !pages.isEmpty else { message = "Could not copy the pages. Is the storage full?"; drop([id]); return }
            let now = Date()
            put(Doc(id: id, title: String(d.title.prefix(112)) + ", part", autoTitle: false, created: now, modified: now, pages: pages)); message = "Copied to a new scan."
            for p in pages where p.unfinished { make(id, p.id) }
        }
    }

    // MARK: Keeping a copy of everything

    /// Writes every scan into one file and returns it. The file is made in a temporary place, to be put where the person likes.
    func backUp() async -> URL? {
        if copying != nil { return nil }
        settle(); let all = docs.filter { !$0.pages.isEmpty }; copying = "Backing up…"; defer { copying = nil }
        do {
            let out = Files.temp("out"), day = Date().formatted(.iso8601.year().month().day())
            return try await offMain {
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                let to = out.appending(path: "Flatleaf backup \(day).zip")
                do {
                    try Data().write(to: to)
                    let h = try FileHandle(forWritingTo: to); defer { try? h.close() }
                    let zip = try Backup.Writer { try h.write(contentsOf: $0) }
                    for (i, d) in all.enumerated() {
                        Task { @MainActor in if self.copying != nil { self.copying = "Backing up \(i + 1) of \(all.count)…" } }
                        var kept: [Page] = []
                        for p in d.pages {
                            // A page deleted a moment ago has no photo any more, and is left out.
                            guard let photo = try? Data(contentsOf: Files.src(d.id, p.id)) else { continue }
                            try autoreleasepool { try zip.put("\(d.id)/\(p.id).src.jpg", photo); let w = Files.words(d.id, p); if !w.isEmpty { try zip.put("\(d.id)/\(p.id).words.json", Backup.json(w)) } }
                            kept.append(p)
                        }
                        if !kept.isEmpty { var d = d; d.pages = kept; try zip.put("\(d.id)/doc.json", JSONEncoder().encode(Backup.Scan(d))) }
                    }
                    try zip.finish()
                } catch { Files.remove(out); throw error }
                return to
            }
        } catch { log.error("backup: \(error)"); message = "The backup could not be made. Is there enough space?"; return nil }
    }

    /// Adds the scans in a backup that are not here already.
    func bringBack(_ from: URL) async {
        if copying != nil { return }
        settle(); copying = "Reading the backup…"; defer { copying = nil }
        // A scan deleted a moment ago may still be on its way out.
        await withCheckedContinuation { c in disk.async { c.resume() } }
        let here = Set(docs.map(\.id)), count = OSAllocatedUnfairLock(initialState: (new: 0, bad: 0, same: Set<String>()))
        var fault: Error?
        do {
            try await offMain {
                let open = from.startAccessingSecurityScopedResource(); defer { if open { from.stopAccessingSecurityScopedResource() } }
                let f = try FileHandle(forReadingFrom: from); defer { try? f.close() }
                func into(_ d: String) throws { try FileManager.default.createDirectory(at: Files.dir(d), withIntermediateDirectories: true) }
                try Backup.read(f) { part, data in try autoreleasepool {
                    switch part {
                    case .photo(let d, let p): if here.contains(d) { return }; try into(d); try data.write(to: Files.src(d, p))
                    case .words(let d, let p): if here.contains(d) { return }; try into(d); if let w = try? Backup.words(data) { try JSONEncoder().encode(w).write(to: Files.words(d, p)) }
                    case .doc(let id):
                        if here.contains(id) { count.withLock { _ = $0.same.insert(id) }; return }
                        guard var d = try? JSONDecoder().decode(Backup.Scan.self, from: data).doc else { count.withLock { $0.bad += 1 }; Files.remove(Files.dir(id)); return }
                        d.id = id; d.pages = d.pages.filter { FileManager.default.fileExists(atPath: Files.src(id, $0.id).path) }
                        if d.pages.isEmpty { count.withLock { $0.bad += 1 }; Files.remove(Files.dir(id)); return }
                        let n = count.withLock { $0.new += 1; return $0.new }, scan = d
                        DispatchQueue.main.sync { MainActor.assumeIsolated { self.put(scan); self.copying = "Brought back \(n)…"; for p in scan.pages { self.make(scan.id, p.id) } } }
                    }
                } }
            }
        } catch { log.error("restore: \(error)"); fault = error }
        let (new, bad, same) = count.withLock { ($0.new, $0.bad, $0.same.count) }, brought = "Brought back \(Flatleaf.count(new, "scan"))."
        message = fault is Backup.NotOurs ? "That file is not a Flatleaf backup."
            : fault != nil && new == 0 ? "The backup could not be read. It may be damaged, or the storage may be full."
            : fault != nil || bad > 0 ? brought + " The rest of the backup is damaged, or the storage is full."
            : new == 0 ? "Everything in that backup is already here."
            : same > 0 ? brought + " The other \(same) \(same == 1 ? "was" : "were") already here." : brought
    }

    func deletePages(_ doc: String, _ ids: Set<String>) {
        settle()
        guard var d = self.doc(doc) else { return }
        let old = d.pages.enumerated().filter { ids.contains($0.element.id) }.map { ($0.offset, $0.element) }
        if old.isEmpty { return }
        if old.count == d.pages.count { delete([doc]); return }
        let keys = Set(old.map(\.1.id))
        hidden.formUnion(keys)
        d.pages.removeAll { keys.contains($0.id) }; d.modified = Date(); put(d)
        offer(Undo(old.count == 1 ? "Page deleted" : "\(old.count) pages deleted", restore: { [self] in
            hidden.subtract(keys)
            guard var now = self.doc(doc) else { return }
            for (i, p) in old { now.pages.insert(p, at: min(i, now.pages.count)) }
            put(now)
            for (_, p) in old where p.unfinished { make(doc, p.id) }
        }, end: { [self] in
            hidden.subtract(keys)
            disk.async { for f in Files.list(Files.dir(doc)) where keys.contains(Files.page(f)) { Files.remove(f) } }
        }))
    }

    /// Puts pages in the given order. Pages that arrived meanwhile stay at the end.
    func reorder(_ doc: String, _ ids: [String]) {
        guard var d = self.doc(doc) else { return }
        let all = ids.compactMap { id in d.pages.first { $0.id == id } } + d.pages.filter { !ids.contains($0.id) }
        if all.map(\.id) != d.pages.map(\.id) { d.pages = all; d.modified = Date(); put(d) }
    }

    func move(_ doc: String, _ id: String, by: Int) {
        guard var l = self.doc(doc)?.pages.map(\.id), let i = l.firstIndex(of: id), l.indices.contains(i + by) else { return }
        l.insert(l.remove(at: i), at: i + by); reorder(doc, l)
    }

    private func set(_ doc: String, _ id: String, touch: Bool = true, _ f: (inout Page) -> Void) {
        guard var d = self.doc(doc), let i = d.pages.firstIndex(where: { $0.id == id }) else { return }
        f(&d.pages[i]); if touch { d.modified = Date() }; put(d)
    }

    /// Changes how a page looks and redraws it. `reread` is for edits that change what the page says or where.
    func edit(_ doc: String, _ id: String, reread: Bool, _ f: (inout Page) -> Void) {
        set(doc, id) { f(&$0); $0.ready = false; $0.failed = false; $0.unread = false; if reread { $0.text = nil } }
        make(doc, id)
    }

    func turn(_ doc: String, _ id: String) { edit(doc, id, reread: true) { $0.turn = ($0.turn + 1) % 4; $0.erase = $0.erase.map(\.turned); $0.ink = $0.ink.map(\.turned) } }

    // MARK: Adding pages

    /// Adds a page from an upright picture. When `find` is set, looks for the page in it.
    private func add(_ doc: String, _ pic: CGImage, find: Bool, look: Look) async throws {
        var p = Page(id: Self.newId(), look: look)
        let id = p.id
        p.quad = try await offMain {
            try FileManager.default.createDirectory(at: Files.dir(doc), withIntermediateDirectories: true)
            try Pictures.jpeg(pic, 0.92).write(to: Files.src(doc, id))
            return find ? EdgeFinder.find(Pictures.img(pic, side: 840))?.trimmed() ?? .full : .full
        }
        guard var d = self.doc(doc) else {
            if hidden.contains(doc) { late[doc, default: []].append(p) } else { disk.async { Files.remove(Files.dir(doc)) } }
            return
        }
        d.pages.append(p); d.modified = Date(); put(d)
        make(doc, id)
    }

    /// Runs an import of `n` things, then drops the document if nothing came of it.
    private func arriving(_ id: String, _ n: Int, _ bad: @escaping (Int) -> String, _ one: @escaping (Int) async throws -> Void) {
        importing += 1
        Task {
            while !loaded { try? await Task.sleep(for: .milliseconds(20)) }
            var failed = 0
            for i in 0..<n { do { try await one(i) } catch { log.error("import: \(error)"); failed += 1 } }
            importing -= 1
            if failed > 0 { message = bad(failed) }
            if doc(id)?.pages.isEmpty == true { drop([id]) }
        }
    }

    /// Imports pictures and PDFs into one document. Returns its id at once; pages arrive as they are read.
    @discardableResult
    func bring(_ items: [Incoming], into: String? = nil) -> String {
        var name: String?
        if items.count == 1, let n = items[0].name, n.lowercased().hasSuffix(".pdf") { name = String(n.dropLast(4).prefix(120)).trimmingCharacters(in: .whitespaces) }
        let id = into ?? newDoc(name?.isEmpty == false ? name : nil), look = look
        arriving(id, items.count, { $0 == 1 ? "One file could not be opened. A PDF with a password has to be unlocked first." : "\($0) files could not be opened." }) { [self] i in
            let tmp = try await items[i].fetch(); defer { Files.remove(tmp) }
            let pdf = try await offMain { () -> PDFDocument? in
                let h = try FileHandle(forReadingFrom: tmp); defer { try? h.close() }
                guard try h.read(upToCount: 5) == Data("%PDF-".utf8) else { return nil }
                guard let d = PDFDocument(url: tmp), !d.isLocked else { throw Pictures.Unreadable() }
                return d
            }
            guard let pdf else { try await add(id, offMain { try Pictures.decode(tmp, 3200) }, find: true, look: look); return }
            for k in 0..<pdf.pageCount { try await add(id, offMain { try Self.draw(pdf.page(at: k)) }, find: false, look: .original) }
        }
        return id
    }

    private nonisolated static func draw(_ p: PDFPage?) throws -> CGImage {
        guard let p else { throw Pictures.Unreadable() }
        var size = p.bounds(for: .cropBox).size
        if p.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        guard size.width > 0, size.height > 0 else { throw Pictures.Unreadable() }
        let k = 2200 / max(size.width, size.height)
        return try Pictures.sheet(max(1, Int(size.width * k)), max(1, Int(size.height * k))) { c in
            c.translateBy(x: 0, y: size.height * k); c.scaleBy(x: k, y: -k); p.draw(with: .cropBox, to: c)
        }
    }

    /// Adds pages photographed by the system's scanner, which has already cut them out and flattened them.
    @discardableResult
    func scanned(_ count: Int, into: String?, _ page: @escaping (Int) -> UIImage) -> String {
        let id = into ?? newDoc(), look = look
        arriving(id, count, { _ in "A page could not be saved. Is the storage full?" }) { [self] i in
            try await add(id, offMain { try Pictures.upright(page(i)) }, find: false, look: look)
        }
        return id
    }

    /// Lays two pages on one A4 sheet. Cards come out at their real size.
    func sheet(_ doc: String, _ ids: Set<String>) {
        guard let d = self.doc(doc) else { return }
        let ps = Array(d.pages.filter { ids.contains($0.id) && $0.ready }.prefix(2))
        if ps.count < 2 { message = "Wait until both pages are ready."; return }
        Task {
            do {
                let s = try await offMain {
                    let pics = try ps.map { try Pictures.decode(Files.out(doc, $0), 3200) }
                    return try Pictures.sheet(1654, 2339) { _ in
                        let mm = 1654 / 210.0
                        for (i, pic) in pics.enumerated() {
                            let w = Double(pic.width), h = Double(pic.height), r = w / h
                            let card = (1.5...1.68).contains(max(r, 1 / r))
                            let k = card ? 85.6 * mm / max(w, h) : min(170 * mm / w, 125 * mm / h)
                            UIImage(cgImage: pic).draw(in: CGRect(x: 827 - w * k / 2, y: 2339 * (i == 0 ? 0.27 : 0.73) - h * k / 2, width: w * k, height: h * k))
                        }
                    }
                }
                try await add(doc, s, find: false, look: .original); message = "Added as the last page."
            } catch { log.error("sheet: \(error)"); message = "The sheet could not be made." }
        }
    }

    // MARK: Making pictures and reading text

    /// Runs one job at a time, in order, and asks iOS for a little time to finish it if the app is left.
    private func work(_ queue: ReferenceWritableKeyPath<Store, Task<Void, Never>?> = \.tail, _ f: @escaping () async -> Void) {
        let before = self[keyPath: queue]
        self[keyPath: queue] = Task {
            await before?.value
            var pass = UIBackgroundTaskIdentifier.invalid
            pass = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(pass); pass = .invalid }
            await f()
            if pass != .invalid { UIApplication.shared.endBackgroundTask(pass) }
        }
    }

    private func make(_ doc: String, _ id: String) {
        work { [self] in
            guard let p = page(doc, id) else { return }
            if !p.ready && !p.failed {
                var r: Page?
                do { r = try await offMain { try Self.render(doc, p) } } catch { log.error("render: \(error)") }
                guard let now = page(doc, id) else {
                    // Deleted while it was being drawn: do not leave its picture behind.
                    if self.doc(doc) != nil && !hidden.contains(id) { disk.async { for f in Files.list(Files.dir(doc)) where Files.page(f) == id { Files.remove(f) } } }
                    return
                }
                if let r {
                    if now.sameEdits(p) {
                        set(doc, id, touch: false) { $0.w = r.w; $0.h = r.h; $0.rev = r.rev; $0.ready = true }
                        disk.async {
                            let keep = ["\(id).src.jpg", "\(id).words.json", "\(id).\(r.rev).jpg", "\(id).\(r.rev).t.jpg"]
                            for f in Files.list(Files.dir(doc)) where Files.page(f) == id && !keep.contains(f.lastPathComponent) { Files.remove(f) }
                        }
                    }
                } else if now.sameEdits(p) { set(doc, id, touch: false) { $0.failed = true }; message = "A page could not be processed. Its photo is still saved." }
            }
            work(\.reading) { await self.read(doc, id) }
        }
    }

    /// The last page drawn, before its look. Let go by itself when memory runs short.
    private final class Kept { let key: [AnyHashable], pic: Img; init(_ k: [AnyHashable], _ p: Img) { key = k; pic = p }
        static func key(_ doc: String, _ p: Page) -> [AnyHashable] { [doc, p.id, p.quad, p.turn, p.erase] } }
    private nonisolated(unsafe) static let kept = NSCache<NSString, Kept>()

    private nonisolated static func render(_ doc: String, _ p: Page) throws -> Page {
        // Trying another look or signing a page does not start from the photo again.
        let key = Kept.key(doc, p)
        var i: Img
        if let k = kept.object(forKey: "last"), k.key == key { i = k.pic } else {
            kept.removeAllObjects(); i = base(try Pictures.decode(Files.src(doc, p.id), 3200), p, 3000); kept.setObject(Kept(key, i), forKey: "last")
        }
        i = Filters.apply(i, p.look, p.bright, p.contrast)
        let c = Pictures.cg(i, ink: p.ink)
        var n = p; n.w = c.width; n.h = c.height; n.rev += 1; n.ready = true
        try Pictures.jpeg(c, 0.88).write(to: Files.out(doc, n))
        try Pictures.jpeg(Pictures.cg(Pictures.img(c, side: 520)), 0.85).write(to: Files.thumb(doc, n))
        return n
    }

    /// The page flattened, turned and erased, before its look is applied.
    private nonisolated static func base(_ src: CGImage, _ p: Page, _ side: Int) -> Img {
        Filters.erase(Geometry.rotate(Geometry.warp(Pictures.img(src), p.quad, side), p.turn), p.erase)
    }

    nonisolated static func preview(_ doc: String, _ p: Page, _ side: Int) async throws -> Img {
        try await offMain { base(try Pictures.decode(Files.src(doc, p.id), side * 2), p, side) }
    }

    private func read(_ doc: String, _ id: String) async {
        guard let p = page(doc, id), p.ready, p.text == nil else { return }
        var words: [Word]?
        do { words = try await offMain { try Reader.words(Files.out(doc, p)) } } catch { log.error("read: \(error)") }
        // Edited while it was being read: it will be read again.
        guard let now = page(doc, id), now.ready, now.rev == p.rev else { return }
        guard let words else { set(doc, id, touch: false) { $0.unread = true }; return }
        disk.async { try? JSONEncoder().encode(words).write(to: Files.words(doc, id), options: .atomic) }
        let lines = Dictionary(grouping: words, by: \.line).sorted { $0.key < $1.key }
        set(doc, id, touch: false) { $0.unread = false; $0.text = lines.map { $0.value.map(\.text).joined(separator: " ") }.joined(separator: "\n") }
        if nameFromHeading, var d = self.doc(doc), d.autoTitle, d.pages.first?.id == id, let t = suggestTitle(words, Float(p.w) / Float(p.h)) { d.title = t; d.autoTitle = false; put(d) }
    }
}

/// Reads the words on a page with the system's own text recognition, on the device.
enum Reader {
    static func words(_ url: URL) throws -> [Word] {
        let pic = try Pictures.decode(url, 3200)
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: pic).perform([r])
        var out: [Word] = []
        for (line, o) in (r.results ?? []).enumerated() {
            guard let t = o.topCandidates(1).first else { continue }
            for w in t.string.split(whereSeparator: \.isWhitespace) {
                let b = (try? t.boundingBox(for: w.startIndex..<w.endIndex))??.boundingBox ?? o.boundingBox
                out.append(Word(text: String(w), x: Float(b.minX), y: Float(1 - b.maxY), w: Float(b.width), h: Float(b.height), line: line))
            }
        }
        return out
    }
}
