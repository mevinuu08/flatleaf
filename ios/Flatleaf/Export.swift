import UIKit
import Photos

enum Format: String, CaseIterable, Sendable {
    case pdf, images, long, text
    var label: String { switch self { case .pdf: "PDF"; case .images: "Images"; case .long: "Long image"; case .text: "Text" } }
    var note: String {
        switch self {
        case .pdf: "One file with every page. The words in it can be searched and copied."
        case .images: "A separate picture (JPG) of each page."
        case .long: "One tall picture, handy for chats."
        case .text: "Just the words, without the pages."
        }
    }
    var isPicture: Bool { self == .images || self == .long }
}

enum Export {
    /// Makes the files to share or save, in a temporary folder.
    static func make(_ d: Doc, _ pages: [Page], _ f: Format, _ paper: Paper, small: Bool, password: String? = nil) async throws -> [URL] {
        try await offMain {
            // Each export gets its own folder: the app that received the last one may still be reading it.
            let out = Files.temp("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            func jpeg(_ p: Page) throws -> Data {
                try autoreleasepool { small ? try Pictures.jpeg(Pictures.decode(Files.out(d.id, p), 1600), 0.62) : try Data(contentsOf: Files.out(d.id, p)) }
            }
            let base = fileName(d.title)
            switch f {
            case .pdf:
                let t = out.appending(path: base + ".pdf")
                try Data().write(to: t)
                let h = try FileHandle(forWritingTo: t); defer { try? h.close() }
                let pdf = try Pdf(lock: password.map { try Locked($0) }) { try h.write(contentsOf: $0) }
                for p in pages {
                    let j = try jpeg(p)
                    guard let s = CGImageSourceCreateWithData(j as CFData, nil), let i = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                          let w = i[kCGImagePropertyPixelWidth] as? Int, let h = i[kCGImagePropertyPixelHeight] as? Int else { throw Pictures.Unreadable() }
                    try pdf.page(j, w, h, paper, Files.words(d.id, p))
                }
                try pdf.finish(d.title)
                return [t]
            case .images:
                return try pages.enumerated().map { i, p in
                    let t = out.appending(path: pages.count == 1 ? base + ".jpg" : "\(base) \(i + 1).jpg")
                    try jpeg(p).write(to: t); return t
                }
            case .text:
                let t = out.appending(path: base + ".txt")
                try text(pages).write(to: t, atomically: true, encoding: .utf8)
                return [t]
            case .long:
                let tall = pages.reduce(0) { $0 + Double($1.h) / Double($1.w) }
                let w = max(200, Int(min(small ? 900 : 1240, 20000 / tall)))
                var bad: Error?
                let c = try Pictures.sheet(w, max(1, Int(tall * Double(w)))) { _ in
                    var y = 0.0
                    for p in pages {
                        let h = Double(p.h) / Double(p.w) * Double(w)
                        do { try autoreleasepool { UIImage(cgImage: try Pictures.decode(Files.out(d.id, p), max(w, Int(h)))).draw(in: CGRect(x: 0, y: y, width: Double(w), height: h)) } } catch { bad = error }
                        y += h
                    }
                }
                if let bad { throw bad }
                let t = out.appending(path: base + ".jpg")
                try Pictures.jpeg(c, small ? 0.65 : 0.86).write(to: t)
                return [t]
            }
        }
    }

    static func text(_ pages: [Page]) -> String { pages.compactMap(\.text).filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n") }

    /// Puts pictures in the photo library. Asks only for leave to add, never to look.
    static func gallery(_ files: [URL]) async throws -> Bool {
        let may = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard may == .authorized || may == .limited else { return false }
        try await PHPhotoLibrary.shared().performChanges { for f in files { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: f, options: nil) } }
        return true
    }

    @MainActor static var top: UIViewController? {
        var v = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let n = v?.presentedViewController { v = n }
        return v
    }

    /// The system's share window.
    @MainActor static func share(_ files: [URL], done: @escaping (Bool) -> Void) {
        let v = UIActivityViewController(activityItems: files, applicationActivities: nil)
        v.completionWithItemsHandler = { _, sent, _, _ in done(sent) }
        guard let top else { done(false); return }
        // On an iPad it hangs from a point; below the middle of the screen suits the button that opens it.
        v.popoverPresentationController?.sourceView = top.view
        v.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 60, width: 1, height: 1)
        top.present(v, animated: true)
    }

    /// The system's print window.
    @MainActor static func print(_ pdf: URL, _ title: String, done: @escaping () -> Void) {
        let c = UIPrintInteractionController.shared, i = UIPrintInfo.printInfo(); i.jobName = title; c.printInfo = i; c.printingItem = pdf
        let end: UIPrintInteractionController.CompletionHandler = { _, _, _ in done() }
        guard let top, UIPrintInteractionController.canPrint(pdf) else { done(); return }
        let ok = UIDevice.current.userInterfaceIdiom == .pad ? c.present(from: CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 60, width: 1, height: 1), in: top.view, animated: true, completionHandler: end) : c.present(animated: true, completionHandler: end)
        if !ok { done() }
    }

    private final class Shelf: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(_ d: @escaping (Bool) -> Void) { done = d }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt u: [URL]) { done(true); keep = nil }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done(false); keep = nil }
    }
    @MainActor private static var keep: Shelf?

    /// Lets the person choose where in Files a copy should go.
    @MainActor static func saveAs(_ files: [URL], done: @escaping (Bool) -> Void) {
        guard let top else { done(false); return }
        let v = UIDocumentPickerViewController(forExporting: files, asCopy: true)
        keep = Shelf(done); v.delegate = keep; top.present(v, animated: true)
    }
}
