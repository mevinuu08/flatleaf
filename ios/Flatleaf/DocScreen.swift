import SwiftUI

@MainActor @Observable
final class Picks {
    var ids = Set<String>()
    func flip(_ id: String) { if ids.contains(id) { ids.remove(id) } else { ids.insert(id) } }
}

struct DocScreen: View {
    let d: Doc
    @State private var picks = Picks()
    @State private var adding = false
    @State private var photos = false
    @State private var files = false
    @State private var naming = false
    @State private var sharing = false
    @State private var name = ""
    private let store = Store.shared, nav = Nav.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if picks.ids.isEmpty {
                    IconBtn(.back, "Back") { nav.back() }; Spacer()
                    IconBtn(.words, "Show the words") { nav.go(.text(d.id, nil)) }
                    IconBtn(.trash, "Delete scan") { nav.back(); store.delete([d.id]) }
                } else {
                    IconBtn(.close, "Stop selecting") { picks.ids = [] }
                    Text("\(picks.ids.count) picked").font(.title).padding(.leading, 4); Spacer()
                }
            }.padding(.horizontal, 6).padding(.top, 4)
            PageGrid(doc: d, importing: store.importing > 0, picks: picks, open: { nav.go(.page(d.id, $0)) }) { name = d.title; naming = true }.ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .bottom) { dock }
        .modifier(Importer(photos: $photos, files: $files, into: d.id) { _ in })
        .onChange(of: d.pages.map(\.id)) { picks.ids.formIntersection(d.pages.map(\.id)) }
        .onChange(of: picks.ids.isEmpty) { adding = false }
        .alert("Name this scan", isPresented: $naming) {
            TextField("Name", text: $name)
            if let idea { Button("Use “\(idea)”") { store.rename(d.id, idea) } }
            Button("Cancel", role: .cancel) {}
            Button("Save name") { store.rename(d.id, name) }
        }
        .sheet(isPresented: $sharing) { ShareSheet(d: d, pages: picks.ids.isEmpty ? d.pages : d.pages.filter { picks.ids.contains($0.id) }) }
    }

    /// The heading on the first page, if the scan is called something else.
    private var idea: String? { d.pages.first.flatMap { suggestTitle(Files.words(d.id, $0), Float($0.w) / Float($0.h)) }.flatMap { $0 == d.title ? nil : $0 } }

    @ViewBuilder private var dock: some View {
        if !picks.ids.isEmpty {
            Dock {
                Tool(.send, "Send") { sharing = true }
                if picks.ids.count == 2 { Tool(.sheet, "One sheet") { store.sheet(d.id, picks.ids); picks.ids = [] } }
                if picks.ids.count < d.pages.count { Tool(.split, "New scan") { store.copyOut(d.id, picks.ids); picks.ids = [] } }
                Tool(.trash, "Delete") { let l = picks.ids; picks.ids = []; if l.count == d.pages.count { nav.back() }; store.deletePages(d.id, l) }
            }
        } else if adding { BringIn(camera: { nav.camera = .init(into: d.id) }, photos: { photos = true }, files: { files = true }) { adding = false } }
        else {
            Dock {
                Press("Add pages", .plus, quiet: true) { adding = true }
                Press("Send or save", .send) { sharing = true }.disabled(d.pages.isEmpty)
            }
        }
    }
}

/// The pages of a scan. Hold one to pick it; keep holding and drag to move it.
struct PageGrid: UIViewRepresentable {
    enum Slot: Hashable { case title, page(String), arriving }
    let doc: Doc, importing: Bool, picks: Picks
    let open: (String) -> Void, rename: () -> Void

    func makeCoordinator() -> Hand { Hand(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let hand = context.coordinator
        let layout = UICollectionViewCompositionalLayout { section, env in
            let wide = env.container.effectiveContentSize.width
            if section == 0 {
                let s = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(70))
                let g = NSCollectionLayoutSection(group: .vertical(layoutSize: s, subitems: [NSCollectionLayoutItem(layoutSize: s)]))
                g.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 22, bottom: 10, trailing: 22); return g
            }
            let n = max(2, Int((wide - 44 + 24) / (148 + 24))), w = max(40, (wide - 44 - CGFloat(n - 1) * 24) / CGFloat(n)), h = w / 0.76 + 28
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(w), heightDimension: .absolute(h)))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(h)), subitems: [item])
            row.interItemSpacing = .fixed(24)
            let g = NSCollectionLayoutSection(group: row); g.interGroupSpacing = 20
            g.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22); return g
        }
        let v = UICollectionView(frame: .zero, collectionViewLayout: layout)
        v.backgroundColor = .clear; v.alwaysBounceVertical = true; v.contentInsetAdjustmentBehavior = .never
        v.contentInset.bottom = 150; v.verticalScrollIndicatorInsets.bottom = 110; v.delegate = hand
        let hold = UILongPressGestureRecognizer(target: hand, action: #selector(Hand.hold)); hold.minimumPressDuration = 0.35
        v.addGestureRecognizer(hold)
        hand.attach(v); return v
    }

    func updateUIView(_ v: UICollectionView, context: Context) { context.coordinator.grid = self; context.coordinator.show() }

    @MainActor final class Hand: NSObject, UICollectionViewDelegate {
        var grid: PageGrid
        private weak var view: UICollectionView?
        private var source: UICollectionViewDiffableDataSource<Int, Slot>!
        private var held: String?, start = CGPoint.zero, grip = CGPoint.zero, moved = false, lifted = false
        init(_ g: PageGrid) { grid = g }

        func attach(_ v: UICollectionView) {
            view = v
            let cell = UICollectionView.CellRegistration<UICollectionViewCell, Slot> { [weak self] c, _, slot in
                guard let g = self?.grid else { return }
                c.contentConfiguration = UIHostingConfiguration { SlotView(doc: g.doc.id, slot: slot, picks: g.picks, open: g.open, rename: g.rename).id(slot) }.margins(.all, 0)
                c.backgroundConfiguration = .clear()
            }
            source = UICollectionViewDiffableDataSource(collectionView: v) { $0.dequeueConfiguredReusableCell(using: cell, for: $1, item: $2) }
            source.reorderingHandlers.canReorderItem = { if case .page = $0 { true } else { false } }
            source.reorderingHandlers.didReorder = { [weak self] t in
                guard let self else { return }
                Store.shared.reorder(grid.doc.id, t.finalSnapshot.itemIdentifiers(inSection: 1).compactMap { if case .page(let id) = $0 { id } else { nil } })
                Store.shared.knowsDrag = true
            }
        }

        func show() {
            guard held == nil else { return }
            var s = NSDiffableDataSourceSnapshot<Int, Slot>()
            s.appendSections([0, 1]); s.appendItems([.title], toSection: 0)
            s.appendItems(grid.doc.pages.map { .page($0.id) } + (grid.importing ? [.arriving] : []), toSection: 1)
            let old = source.snapshot()
            if old.itemIdentifiers != s.itemIdentifiers { source.apply(s, animatingDifferences: old.numberOfItems > 0 && view?.window != nil) }
        }

        @objc func hold(_ g: UILongPressGestureRecognizer) {
            guard let view else { return }
            let at = g.location(in: view)
            switch g.state {
            case .began:
                guard let path = view.indexPathForItem(at: at), case .page(let id)? = source.itemIdentifier(for: path), let cell = view.cellForItem(at: path) else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                held = id; start = at; grip = CGPoint(x: cell.center.x - at.x, y: cell.center.y - at.y); moved = false
                lifted = view.beginInteractiveMovementForItem(at: path)
                UIView.animate(withDuration: 0.18) { cell.contentView.transform = CGAffineTransform(rotationAngle: -0.035).scaledBy(x: 1.06, y: 1.06) }
            case .changed:
                if held == nil { return }
                if hypot(at.x - start.x, at.y - start.y) > 10 { moved = true }
                if moved && lifted { view.updateInteractiveMovementTargetPosition(CGPoint(x: at.x + grip.x, y: at.y + grip.y)) }
            default:
                guard let id = held else { return }
                if moved && lifted && g.state == .ended { view.endInteractiveMovement() } else { view.cancelInteractiveMovement() }
                if !moved && g.state == .ended { grid.picks.flip(id) }
                held = nil
                UIView.animate(withDuration: 0.18) { for c in view.visibleCells { c.contentView.transform = .identity } }
                // Pages may have come or gone while one was in the air.
                DispatchQueue.main.async { self.show() }
            }
        }

        func collectionView(_ v: UICollectionView, targetIndexPathForMoveOfItemFromOriginalIndexPath a: IndexPath, atCurrentIndexPath now: IndexPath, toProposedIndexPath to: IndexPath) -> IndexPath {
            let last = max(0, grid.doc.pages.count - 1)
            return to.section == 0 ? IndexPath(item: 0, section: 1) : IndexPath(item: min(to.item, last), section: 1)
        }

        func collectionView(_ v: UICollectionView, didSelectItemAt p: IndexPath) {
            v.deselectItem(at: p, animated: false)
            guard case .page(let id)? = source.itemIdentifier(for: p) else { return }
            if grid.picks.ids.isEmpty { grid.open(id) } else { grid.picks.flip(id) }
        }
    }
}

private struct SlotView: View {
    let doc: String, slot: PageGrid.Slot, picks: Picks
    let open: (String) -> Void, rename: () -> Void
    private let store = Store.shared
    var body: some View {
        let d = store.doc(doc)
        Group {
            switch slot {
            case .title:
                VStack(alignment: .leading, spacing: 2) {
                    Button(action: rename) {
                        HStack(spacing: 10) { Text(d?.title ?? "").font(.big).lineLimit(3).multilineTextAlignment(.leading); Icon(.pen, size: 20).foregroundStyle(C.soft) }.padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(Soft()).accessibilityHint("Rename")
                    if (d?.pages.count ?? 0) > 1 && !store.knowsDrag { Text("Hold a page to pick it. Keep holding and drag to move it.").font(.note).foregroundStyle(C.soft) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            case .arriving:
                VStack(spacing: 12) { ProgressView(); Text("Bringing pages in…").font(.label) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .page(let id):
                let i = d?.pages.firstIndex { $0.id == id }, on = picks.ids.contains(id)
                VStack(spacing: 6) {
                    Leaf(doc: doc, page: i.flatMap { d?.pages[$0] }, align: .bottom).padding(4).overlay(alignment: .bottomTrailing) { if on { Ticked() } }
                    Text(i.map { "\($0 + 1)" } ?? "").font(.label).foregroundStyle(C.soft).frame(height: 20)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Page \((i ?? 0) + 1)").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { if picks.ids.isEmpty { open(id) } else { picks.flip(id) } }
                .accessibilityAction(named: on ? "Stop selecting" : "Select") { picks.flip(id) }
                .accessibilityAction(named: "Move earlier") { store.move(doc, id, by: -1) }
                .accessibilityAction(named: "Move later") { store.move(doc, id, by: 1) }
            }
        }
        .foregroundStyle(C.ink).font(.text).tint(C.primary)
    }
}

struct ShareSheet: View {
    let d: Doc, pages: [Page]
    @State private var store = Store.shared
    @State private var paper = Paper.auto
    @State private var small = false
    @State private var locked = false
    // Never written down anywhere, so it is gone when this window closes.
    @State private var password = ""
    @State private var busy = false
    @State private var tall: CGFloat = 420
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // The pages as they are now: they may finish while this is open.
        let pages = pages.compactMap { store.page(d.id, $0.id) }
        let f = store.format == .long && pages.count < 2 ? .images : store.format
        let usable = pages.filter(\.ready), waiting = pages.contains { !$0.ready && !$0.failed }
        let whole = !busy && !usable.isEmpty && !waiting, key = f == .pdf && locked ? password : nil, can = whole && key.map(Locked.fits) != false
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text(pages.count == d.pages.count ? "Send or save as" : "Send or save \(count(pages.count, "page")) as").font(.big).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    IconBtn(.close, "Close") { dismiss() }.disabled(busy).padding(.top, -8).padding(.trailing, -12)
                }.padding(.bottom, 6)
                Flow { ForEach(Format.allCases.filter { $0 != .long || pages.count > 1 }, id: \.self) { o in Choice(o.label, f == o) { store.format = o } } }
                Text(f.note).foregroundStyle(C.soft).padding(.top, 10).padding(.bottom, 14)
                if f == .pdf {
                    Text("Page size").font(.strong).padding(.bottom, 8)
                    Flow { ForEach(Paper.allCases, id: \.self) { p in Choice(p.label, paper == p) { paper = p } } }.padding(.bottom, 6)
                }
                if f == .pdf {
                    Tick(label: "Lock it with a password", note: "Nobody can open the file without it, so keep it somewhere safe.", on: $locked)
                    if locked {
                        TextField("", text: $password, prompt: Text("Password").foregroundStyle(C.soft)).keyboardType(.asciiCapable).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done).accessibilityLabel("Password")
                            .padding(.horizontal, 16).frame(minHeight: 50).overlay { Pebble().strokeBorder(C.line, lineWidth: 1.5) }.padding(.bottom, 6)
                        if !password.isEmpty && !Locked.fits(password) { Text("Use only plain letters, numbers and signs. iPhones can't open a PDF whose password has others, such as é or ම.").font(.note).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8) }
                    }
                }
                if f != .text { Tick(label: "Make it smaller", note: "Easier to email, with a little less detail.", on: $small) }
                if waiting { Text("Some pages are still being cleaned up…").foregroundStyle(C.soft).padding(.vertical, 8) }
                else if !f.isPicture && pages.contains(where: { $0.ready && $0.text == nil && !$0.unread }) { Text("Still reading the words…").foregroundStyle(C.soft).padding(.vertical, 8) }
                HStack(spacing: 10) {
                    Press("Save", .save, quiet: true) { run(usable, f, key) { save($0, f) } }.disabled(!can)
                    Press("Send", .send, busy: busy) { run(usable, f, key) { files in Export.share(files) { sent in busy = false; if sent { dismiss() } } } }.disabled(!can)
                }.padding(.top, 12)
                if f != .text {
                    Button { run(usable, .pdf, nil) { files in Export.print(files[0], d.title) { busy = false } } } label: { HStack(spacing: 8) { Icon(.print, size: 22); Text("Print").font(.strong) }.foregroundStyle(C.primary).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle()) }
                        .buttonStyle(Soft()).disabled(!whole).opacity(whole ? 1 : 0.45).padding(.top, 4)
                }
            }
            .padding(EdgeInsets(top: 28, leading: 22, bottom: 12, trailing: 22)).frame(maxWidth: 620).frame(maxWidth: .infinity)
            .background { GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { tall = g.size.height } } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(C.ink).font(.text).tint(C.primary)
        .presentationDetents([.height(tall)]).presentationBackground(C.panel).presentationDragIndicator(.hidden)
        .interactiveDismissDisabled(busy)
    }

    private func run(_ usable: [Page], _ f: Format, _ key: String?, _ then: @escaping ([URL]) -> Void) {
        busy = true
        Task {
            do { then(try await Export.make(d, usable, f, paper, small: small, password: key)) }
            catch { log.error("export: \(error)"); busy = false; store.message = "The file could not be made. The device may be short of space."; dismiss() }
        }
    }

    private func save(_ files: [URL], _ f: Format) {
        if !f.isPicture { Export.saveAs(files) { ok in busy = false; if ok { store.message = "Saved."; dismiss() } }; return }
        Task {
            do { store.message = try await Export.gallery(files) ? "Saved to Photos." : "Flatleaf isn't allowed to add to Photos. You can change that in Settings." }
            catch { log.error("photos: \(error)"); store.message = "The pictures could not be saved." }
            busy = false; dismiss()
        }
    }
}

struct TextScreen: View {
    let d: Doc, page: String?
    var body: some View {
        let pages = d.pages.filter { page == nil || $0.id == page }, all = Export.text(pages)
        VStack(spacing: 0) {
            Bar(title: "The words") { IconBtn(.copy, "Copy all text") { UIPasteboard.general.string = all; Store.shared.message = "Copied." }.disabled(all.isEmpty) }
            Group {
                if pages.contains(where: { $0.text == nil && !$0.unread }) { Text("Still reading…") }
                else if pages.contains(where: \.unread) { Text("The text could not be read. Flatleaf will try again the next time it starts.") }
                else if all.isEmpty { Text("No words found here. Sharp photos in even light work best.") }
            }
            .foregroundStyle(C.soft).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.vertical, 8)
            Words(pages: pages.compactMap { p in p.text.flatMap { t in t.isEmpty ? nil : (pages.count > 1 ? "Page \((d.pages.firstIndex(of: p) ?? 0) + 1)" : nil, t) } }).ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Text that can be selected freely, across pages too.
private struct Words: UIViewRepresentable {
    let pages: [(String?, String)]
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView(); v.isEditable = false; v.backgroundColor = .clear; v.adjustsFontForContentSizeCategory = true; v.alwaysBounceVertical = true
        v.textContainerInset = UIEdgeInsets(top: 4, left: 17, bottom: 60, right: 17); return v
    }
    func updateUIView(_ v: UITextView, context: Context) {
        func face(_ n: String, _ s: CGFloat) -> UIFont { UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(name: "AlegreyaSans-" + n, size: s) ?? .systemFont(ofSize: s)) }
        let s = NSMutableAttributedString(), gap = NSMutableParagraphStyle(); gap.lineSpacing = 3
        for (head, text) in pages {
            if s.length > 0 { s.append(NSAttributedString(string: "\n\n")) }
            if let head { s.append(NSAttributedString(string: head + "\n", attributes: [.font: face("Bold", 16), .foregroundColor: UIColor(C.soft)])) }
            s.append(NSAttributedString(string: text, attributes: [.font: face("Regular", 18), .foregroundColor: UIColor(C.ink), .paragraphStyle: gap]))
        }
        if v.attributedText.string != s.string { v.attributedText = s }
    }
}
