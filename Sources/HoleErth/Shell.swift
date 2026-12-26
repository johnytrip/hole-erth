import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The three places of the app.
enum Place: String, CaseIterable { case think = "THINK", find = "FIND", page = "PAGE" }

/// Where you are, and how a word travels between the places.
@MainActor
final class Desk: ObservableObject {
    @Published var place: Place { didSet { if remembers { UserDefaults.standard.set(place.rawValue, forKey: "place") } } }
    @Published var sheet: SheetKind?
    /// When each running sheet's time is up.
    @Published private(set) var ends: [UUID: Date] = [:]
    private let remembers: Bool

    /// Everything that makes up "where you were".
    struct Spot: Equatable {
        var place: Place, sheet: SheetKind?, search: String, similar: String?, mode: Explore, picture: String?
        var disc: Library.Opened?, inside = false, covers = false
    }
    @Published private(set) var trail: [Spot] = []
    private var typing = Date.distantPast, returning: Spot?

    /// Called when anything about the spot changed. Typing a word is one step, not one for each letter; walking the wall is none.
    func moved(from old: Spot, to new: Spot, now: Date = Date()) {
        if let r = returning { if r == new { returning = nil }; return }
        var a = old, b = new; a.picture = nil; b.picture = nil
        if a.disc == nil { a.disc = b.disc }        // the app opening yesterday's disc isn't a step
        if a == b {     // only another picture: a step only when it leads from a find to another page of its issue
            guard let p = old.picture, let q = new.picture, let x = PageRef(id: p), let y = PageRef(id: q), x.issue == y.issue,
                  Digger.shared.finds.contains(where: { $0.item.id == p }), !Digger.shared.finds.contains(where: { $0.item.id == q }) else { return }
        }
        a.search = b.search
        if a == b, old.search != new.search {
            let same = now.timeIntervalSince(typing) < 2
            typing = now
            if same { return }
        }
        trail.append(old)
        if trail.count > 60 { trail.removeFirst() }
    }

    func goBack(_ lib: Library) {
        guard let s = trail.popLast() else { return }
        NSApp?.keyWindow?.makeFirstResponder(nil)
        if s != spot(lib) { returning = s }
        if let d = s.disc { if d != lib.opened { lib.reopen(d, search: s.search, picture: s.picture) } } else if lib.opened != nil { lib.closeDisc() }
        covers = s.covers; inside = s.inside
        link = address(lib)
        if lib.searchText != s.search { lib.searchText = s.search }
        lib.exploreMode = s.mode
        if lib.similarTo != s.similar { lib.similarTo = s.similar }
        lib.selection = s.picture; sheet = s.sheet; place = s.place
        typing = .distantPast
        // Whatever couldn't be restored exactly must not stop the next step from being noted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.returning = nil }
    }

    func spot(_ lib: Library) -> Spot {
        Spot(place: place, sheet: sheet, search: lib.searchText, similar: lib.similarTo, mode: lib.exploreMode, picture: lib.selection, disc: lib.opened, inside: inside, covers: covers)
    }

    init(remembers: Bool = true) {
        self.remembers = remembers
        place = remembers ? UserDefaults.standard.string(forKey: "place").flatMap(Place.init) ?? .think : .think
    }

    func startClock(_ p: SheetPage) { if ends[p.id] == nil { ends[p.id] = Date().addingTimeInterval(Double(p.kind.minutes) * 60) } }

    /// "4:12 left", or what to say once the time is up.
    static func clock(until end: Date, now: Date) -> String {
        let s = Int(end.timeIntervalSince(now).rounded(.up))
        return s > 0 ? String(format: "%d:%02d left", s / 60, s % 60) : "Time’s up"
    }

    // MARK: Looking inside things

    /// Only the disc, folder or files you opened are on the wall.
    @Published var inside = false { didSet { Digger.shared.inside = inside } }
    /// Whole discs, zines and catalogues on the wall instead of single pictures.
    @Published var covers = false { didSet { Digger.shared.resting = covers; if covers && inside { inside = false } } }
    /// The card shows what you are inside of, although a picture is picked.
    @Published var about = false
    /// The big preview over FIND, and the sheet for a pile.
    @Published var large: Big?
    @Published var pile: Pile?
    /// The link in the box. It is never searched for, and it stays there for as long as you are inside of what it leads to.
    @Published var link: String?
    /// The link of the archive.org disc you are inside of.
    private func address(_ lib: Library) -> String? {
        guard inside, case .archive(let d)? = lib.opened else { return nil }
        return "archive.org/details/" + d
    }
    /// The link in the box still has to be opened.
    func waiting(_ lib: Library) -> Bool {
        guard let l = link, ArchiveOrg.looksLikeLink(l) else { return false }
        guard inside, case .archive(let d)? = lib.opened else { return true }
        return ArchiveOrg.link(l)?.id != d
    }
    /// What is being fetched before it can open.
    @Published private(set) var fetching: String?
    private var request = 0

    private func goInside(_ lib: Library) {
        covers = false; inside = true; place = .find
        if link == nil || waiting(lib) { link = address(lib) }
    }

    /// Out of the disc, folder or file, which closes it. From then on only the ticked piles are searched.
    func goOut(_ lib: Library) {
        request += 1; fetching = nil
        if lib.opened != nil || lib.rootURL != nil { lib.closeDisc() }
        inside = false; link = nil
    }

    /// Single pictures, or whole issues. Whole things are chosen from outside.
    func show(covers on: Bool, _ lib: Library) {
        if on && inside { goOut(lib) }
        if on { lib.similarTo = nil }
        covers = on; place = .find
    }

    /// The app was opened: back inside of what was open yesterday.
    func begin(_ lib: Library) {
        lib.restoreLast()
        guard lib.opened != nil else { return }
        inside = true; link = address(lib)
        returning = spot(lib)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.returning = nil }
    }

    /// Something of your own: chosen, or dropped on the window.
    func bring(_ urls: [URL], lib: Library) {
        guard !urls.isEmpty else { return }
        request += 1; fetching = nil
        if lib.take(urls) { link = nil; goInside(lib) } else { place = .find }
    }

    /// Opens what an archive.org link leads to: a disc, an issue to leaf through, or a collection to make a pile of.
    func lookInside(_ text: String, lib: Library) {
        guard let l = ArchiveOrg.link(text) ?? ArchiveOrg.identifier(from: text).map({ ArchiveOrg.Link(id: $0) }) else {
            lib.errorMessage = "That isn’t a link to something on archive.org. Copy the address of its page, like https://archive.org/details/…"
            return
        }
        NSApp?.keyWindow?.makeFirstResponder(nil)
        place = .find
        if ArchiveOrg.looksLikeLink(text) { link = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        request += 1
        let me = request
        fetching = "Opening it on archive.org"
        Task {
            let got = await Task.detached(priority: .userInitiated) { Result { try ArchiveOrg.kind(l.id) } }.value
            guard me == request else { return }
            fetching = nil
            switch got {
            case .failure(let e): lib.errorMessage = e.localizedDescription
            case .success(.disc): lib.openArchive(l.id); goInside(lib)
            case .success(.collection(let p)): pile = p
            case .success(.scans(let i)):
                let doc = i.docs.first { $0.name == l.doc } ?? i.docs[0]
                large = Big(item: Digger.shared.add(i.ref(doc, l.leaf ?? 0)), issue: l.leaf == nil, new: true)
            }
        }
    }

    /// The disc a picture comes from, if you aren't inside it already.
    func home(of i: ClipItem, _ lib: Library) -> String? {
        guard let h = lib.home(of: i) else { return nil }
        if h.disc == nil || lib.opened == .archive(h.disc!) { return inside || lib.isScanning || (lib.items.count < 2 && lib.remote == nil) ? nil : lib.discTitle }
        return ArchiveOrg.discTitle(h.disc!) ?? i.container
    }
    /// Opens the disc a picture comes from, with the picture still picked.
    func lookInside(_ i: ClipItem, lib: Library) {
        guard let h = lib.home(of: i) else { return }
        request += 1; fetching = nil
        NSApp?.keyWindow?.makeFirstResponder(nil)
        if let d = h.disc, lib.opened != .archive(d) { lib.reopen(.archive(d), search: "", picture: h.picture) }
        else { lib.similarTo = nil; lib.searchText = ""; if lib.itemsByID[h.picture] != nil { lib.selection = h.picture } }
        link = nil; goInside(lib)
    }

    /// Downloads a whole disc from its cover.
    func save(_ id: String, lib: Library) {
        request += 1
        let me = request
        fetching = "Reading what is on the disc"
        Task {
            let got = await Task.detached(priority: .userInitiated) { Result { try ArchiveOrg.loadDisc(id, remember: false) { _ in } } }.value
            guard me == request else { return }
            fetching = nil
            switch got {
            case .failure(let e): lib.errorMessage = e.localizedDescription
            case .success(let d): lib.keepOffline(d)
            }
        }
    }

    /// Opens FIND with these words already searched. Two words are searched together.
    func find(_ words: [String], lib: Library) {
        let w = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !w.isEmpty else { return }
        NSApp?.keyWindow?.makeFirstResponder(nil)
        goOut(lib); covers = false
        lib.selection = nil
        lib.similarTo = nil
        lib.searchText = w.joined(separator: ", ")
        place = .find
    }

    /// Puts words on the page, like a picture.
    func slogan(_ text: String, studio: Studio) {
        NSApp?.keyWindow?.makeFirstResponder(nil)
        studio.addSlogan(text)
        place = .page
    }

    /// Files and links from outside: dropped, or opened from Finder.
    func receive(_ urls: [URL], lib: Library, studio: Studio) {
        var own: [URL] = []
        for u in urls {
            if !u.isFileURL { lookInside(u.absoluteString, lib: lib); return }
            switch u.pathExtension.lowercased() {
            case "pile": if Digger.shared.take(u) == nil { lib.errorMessage = "That pile file can’t be read." }; place = .find
            case "clipcomp": if let c = studio.projects.importFile(u) { studio.open(c); place = .page }
            default: own.append(u)
            }
        }
        bring(own, lib: lib)
    }

    /// Shows a kept picture in FIND's preview: the original when its disc is open, so "looks like" works too.
    func look(_ item: ClipItem, lib: Library) {
        if let e = KeptStore.shared.entry(for: item), e.disc == lib.keptDiscKey, lib.itemsByID[e.itemID] != nil { lib.selection = e.itemID }
        else if let e = KeptStore.shared.entry(for: item), Digger.shared.item(e.itemID) != nil { lib.selection = e.itemID }      // so its page can be turned
        else { lib.selection = item.id }
        place = .find
    }
}

struct ShellView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        GeometryReader { g in
            let k = Ink.scale(g.size)
            VStack(spacing: 0) {
                Group {
                    switch desk.place {
                    case .think: ThinkView()
                    case .find: FindView()
                    case .page: PageView()
                    }
                }
                .padding(.top, 60 * k).padding(.horizontal, 40 * k).padding(.bottom, 22 * k)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rule(width: 4)
                KeptBar().frame(height: 118 * k)
            }
            .overlay(alignment: .topTrailing) { nav(k).padding(.top, 42 * k).padding(.trailing, 40 * k) }
            .environment(\.k, k)
        }
        .foregroundStyle(.black).tint(.black)
        .background(Color.white)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
        .sheet(isPresented: $studio.showExport) { ExportSheet() }
        .onAppear { studio.undoManager = undoManager; follow(desk.place) }
        .onChange(of: undoManager) { _, u in studio.undoManager = u }
        .onChange(of: desk.place) { _, p in follow(p) }
        .onChange(of: desk.spot(lib)) { a, b in desk.moved(from: a, to: b) }
        .onDrop(of: [.fileURL, .url, .image, .item], isTargeted: nil) { providers in
            // On PAGE, whatever is let go beside the sheet still goes on it.
            if desk.place == .page { return PageDrop.files(providers, lib: lib, studio: studio) }
            // A picture from the wall, let go over the wall, is no import.
            let from = providers.filter { !$0.hasItemConformingToTypeIdentifier(UTType.clipAsset.identifier) && PageDrop.hasFile($0) }
            guard !from.isEmpty else { return false }
            Task {
                var urls: [URL] = []
                for p in from {
                    if let u = await PageDrop.url(of: p) { urls.append(u) }
                }
                desk.receive(urls, lib: lib, studio: studio)
            }
            return true
        }
        .alert("Problem", isPresented: Binding(get: { lib.errorMessage != nil }, set: { if !$0 { lib.errorMessage = nil } })) {
            Button("OK") { lib.errorMessage = nil }
        } message: { Text(lib.errorMessage ?? "") }
    }

    /// Menu shortcuts like ⌘C and ⌘+ follow the place you are in.
    private func follow(_ p: Place) { studio.focusArea = p == .page ? .page : .library }

    private func nav(_ k: CGFloat) -> some View {
        HStack(spacing: 34 * k) {
            ForEach(Place.allCases, id: \.self) { p in
                Button {
                    if p == .think && desk.place == .think { desk.sheet = nil }
                    desk.place = p
                } label: {
                    Text(p.rawValue).ink(22, bold: true).padding(.bottom, 7 * k)
                        .overlay(alignment: .bottom) { if desk.place == p { Rectangle().frame(height: 6 * k) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("⌘\(Place.allCases.firstIndex(of: p)! + 1)")
                .modifier(PageTab(on: p == .page))
            }
        }
    }
}

/// PAGE in the corner takes what you drag: let go on it and it is on the page, wait over it and the page opens.
private struct PageTab: ViewModifier {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    let on: Bool
    @State private var over = false
    func body(content: Content) -> some View {
        if on {
            content
                .onDrop(of: PageDrop.kinds, isTargeted: $over) { providers in
                    guard PageDrop.take(providers, lib: lib, studio: studio) else { return false }
                    desk.place = .page
                    return true
                }
                .task(id: over) {
                    guard over, desk.place != .page, (try? await Task.sleep(for: .seconds(0.6))) != nil else { return }
                    desk.place = .page
                }
        } else { content }
    }
}
