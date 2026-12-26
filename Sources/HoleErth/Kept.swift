import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One picture you kept: its original file is copied here, so it stays even when you switch discs or go offline.
struct KeptEntry: Codable, Hashable, Identifiable {
    var id: String { file }
    let file: String            // file name inside the Kept folder
    let name: String            // original name, e.g. CAT18.GIF
    let disc: String            // disc key it came from
    let discTitle: String
    let itemID: String          // id on that disc
    let added: Date
    var link: String?           // its page on archive.org, when it came from there
}

/// A word or a line you kept, from a sheet or a search.
struct KeptWord: Codable, Hashable, Identifiable {
    var id: String { text.lowercased() }
    var text: String
    var from: String            // the sheet it came from, e.g. "NOUNS"
    var added = Date()
}

/// Kept words and pictures, across all discs. Newest first.
@MainActor
final class KeptStore: ObservableObject {
    static let shared = KeptStore()
    @Published private(set) var entries: [KeptEntry] = []
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var words: [KeptWord] = []
    @Published private(set) var busy: Set<String> = []        // "<disc>|<item>" being copied

    var directory: URL { AssetStore.baseDirectory.appendingPathComponent("Kept", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("kept.json") }
    private var wordsURL: URL { directory.appendingPathComponent("words.json") }

    init() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: indexURL), let e = try? JSONDecoder().decode([KeptEntry].self, from: d) {
            entries = e.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.file).path) }
        }
        if let d = try? Data(contentsOf: wordsURL), let w = try? JSONDecoder().decode([KeptWord].self, from: d) { words = w }
        rebuildItems()
    }

    // Words

    func isKept(word: String) -> Bool { words.contains { $0.id == Self.clean(word).lowercased() } }

    func keep(word: String, from: String) {
        let t = Self.clean(word)
        guard !t.isEmpty, !isKept(word: t) else { return }
        words.insert(KeptWord(text: t, from: from), at: 0)
        saveWords()
    }

    func remove(word: String) {
        words.removeAll { $0.id == Self.clean(word).lowercased() }
        saveWords()
    }

    /// A circled word was corrected on its sheet: it keeps its place here.
    func rename(word old: String, to new: String) {
        let t = Self.clean(new)
        guard let i = words.firstIndex(where: { $0.id == Self.clean(old).lowercased() }) else { return }
        if t.isEmpty || words.indices.contains(where: { $0 != i && words[$0].id == t.lowercased() }) { words.remove(at: i) } else { words[i].text = t }
        saveWords()
    }

    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func saveWords() {
        if let d = try? JSONEncoder().encode(words) { try? d.write(to: wordsURL, options: .atomic) }
    }

    // Pictures

    func isKept(disc: String, itemID: String) -> Bool { entries.contains { $0.disc == disc && $0.itemID == itemID } }
    func entry(for item: ClipItem) -> KeptEntry? { entries.first { "kept::" + $0.file == item.id } }
    func item(_ id: String) -> ClipItem? { items.first { $0.id == id } }

    /// Copies the original file (downloading it first if it's online) and puts it at the front of the tray.
    func keep(_ item: ClipItem, disc: String, discTitle: String, link: String? = nil) {
        let key = disc + "|" + item.id
        guard !isKept(disc: disc, itemID: item.id), !busy.contains(key) else { return }
        busy.insert(key)
        let dir = directory
        Task.detached(priority: .userInitiated) {
            let data = try? item.loadData()
            var fileName: String?
            if let data {
                let base = item.baseName.replacingOccurrences(of: "/", with: "-")
                let ext = (item.name as NSString).pathExtension
                var name = base + (ext.isEmpty ? "" : ".\(ext)")
                var n = 2
                while FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) {
                    name = "\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"); n += 1
                }
                if (try? data.write(to: dir.appendingPathComponent(name), options: .atomic)) != nil { fileName = name }
            }
            let saved = fileName
            await MainActor.run {
                self.busy.remove(key)
                guard let fileName = saved else { NSSound.beep(); return }
                self.entries.insert(KeptEntry(file: fileName, name: item.name, disc: disc, discTitle: discTitle, itemID: item.id, added: Date(), link: link), at: 0)
                self.save()
                self.rebuildItems()
            }
        }
    }

    func remove(disc: String, itemID: String) {
        for e in entries where e.disc == disc && e.itemID == itemID { remove(e) }
    }

    func remove(_ e: KeptEntry) {
        try? FileManager.default.trashItem(at: directory.appendingPathComponent(e.file), resultingItemURL: nil)
        entries.removeAll { $0 == e }
        save()
        rebuildItems()
    }

    func revealInFinder(_ e: KeptEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([directory.appendingPathComponent(e.file)])
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: indexURL, options: .atomic) }
    }

    private func rebuildItems() {
        let dir = directory
        let list = entries
        Task.detached(priority: .userInitiated) {
            let built = list.compactMap { e -> ClipItem? in
                let url = dir.appendingPathComponent(e.file)
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let c = DiscScanner.Candidate(id: "kept::" + e.file, area: "Kept", name: e.name, container: e.discTitle, description: "",
                                              ext: (e.file as NSString).pathExtension.lowercased(), source: .file(url), size: size)
                return DiscScanner.probe(c)
            }
            await MainActor.run { if self.entries == list { self.items = built } }
        }
    }
}

extension Library {
    /// The disc a picture belongs to, as the Kept tray names it.
    var keptDiscKey: String { store?.discKey ?? "disc" }

    /// Pictures from the piles belong to no disc.
    func keptKey(_ item: ClipItem) -> String { item.link != nil ? "archive.org" : keptDiscKey }

    func isKept(_ item: ClipItem) -> Bool {
        item.id.hasPrefix("kept::") || KeptStore.shared.isKept(disc: keptKey(item), itemID: item.id)
    }

    func toggleKeep(_ item: ClipItem) {
        let kept = KeptStore.shared
        if item.id.hasPrefix("kept::") { if let e = kept.entry(for: item) { kept.remove(e) }; return }
        let key = keptKey(item)
        if kept.isKept(disc: key, itemID: item.id) { kept.remove(disc: key, itemID: item.id) }
        else { kept.keep(item, disc: key, discTitle: item.link != nil ? item.container : discTitle, link: item.link?.absoluteString) }
    }

    /// Any picture by id: from the open disc, or from the Kept tray.
    func anyItem(_ id: String) -> ClipItem? { itemsByID[id] ?? KeptStore.shared.item(id) ?? Digger.shared.item(id) }
}

// MARK: - The bar under every place

/// Words and pictures you kept. What a click does depends on where you are: find it, look at it, or use it on the page.
struct KeptBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var kept = KeptStore.shared

    var body: some View {
        HStack(spacing: 0) {
            FrameButton(title: "GO BACK", size: 15, height: 76, fill: false) { desk.goBack(lib) }
                .disabled(desk.trail.isEmpty).help("To where you were (⌥⌘←)")
                .fixedSize().padding(.trailing, 24 * k)
            VStack(alignment: .leading, spacing: 5 * k) {
                Text("KEPT").ink(14, bold: true)
                Text(hint).ink(13).fixedSize()
            }
            .frame(width: 160 * k, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12 * k) {
                    ForEach(kept.words) { w in
                        KeptBox(remove: { throwOut(w.text) }) {
                            Text(w.text).ink(20, bold: true).lineLimit(1).padding(.horizontal, 18 * k)
                        } action: {
                            if desk.place == .page { desk.slogan(w.text, studio: studio) } else { desk.find([w.text], lib: lib) }
                        }
                        .help(desk.place == .page ? "Put “\(w.text)” on the page. Or drag it there." : "Find “\(w.text)”")
                        .contextMenu {
                            Button("Find It") { desk.find([w.text], lib: lib) }
                            Button("Put on Page") { desk.slogan(w.text, studio: studio) }
                            Divider()
                            Button("Remove from Kept") { throwOut(w.text) }
                        }
                        .onDrag { AssetDrop.provider(forWord: w.text) }
                    }
                    ForEach(kept.items) { item in
                        KeptBox(remove: { if let e = kept.entry(for: item) { kept.remove(e) } }) {
                            Thumb(item: item, trim: true).padding(6 * k).frame(width: 96 * k)
                        } action: {
                            if desk.place == .page { StudioActions.add(item, lib: lib, studio: studio) } else { desk.look(item, lib: lib) }
                        }
                        .onDrag { AssetDrop.provider(for: item) }
                        .help(desk.place == .page ? "Put \(item.baseName) on the page. Or drag it there." : "Look at \(item.baseName), from \(item.container)")
                        .contextMenu {
                            Button("Put on Page") { StudioActions.add(item, lib: lib, studio: studio) }
                            Button("Send to Pixelmator") { Pixelmator.send(item) { _ in } }
                            if let e = kept.entry(for: item) {
                                Button("Show in Finder") { kept.revealInFinder(e) }
                                Divider()
                                Button("Remove from Kept") { kept.remove(e) }
                            }
                        }
                    }
                }
                .padding(.trailing, 40 * k)
            }
        }
        .padding(.leading, 40 * k)
        .frame(maxHeight: .infinity)
    }

    /// Its circle on the sheet goes too, so the two always agree.
    private func throwOut(_ word: String) { kept.remove(word: word); SheetStore.shared.uncircle(word) }

    private var hint: String {
        if kept.words.isEmpty && kept.items.isEmpty { return "Circle a word or\nkeep a picture." }
        return desk.place == .page ? "Click one, and it\ngoes on the page." : "Words and pictures.\nAlways here."
    }
}

/// One kept thing in its box, with a cross to throw it out when you point at it.
private struct KeptBox<Content: View>: View {
    @Environment(\.k) private var k
    @State private var over = false
    let remove: () -> Void
    @ViewBuilder let content: () -> Content
    let action: () -> Void
    var body: some View {
        content()
            .frame(height: 76 * k)
            .background(Color.white)
            .inkFrame(over ? 5 : 2.6)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .overlay(alignment: .topTrailing) {
                if over {
                    Button(action: remove) {
                        Text("×").ink(17, bold: true).foregroundStyle(.white).frame(width: 20 * k, height: 20 * k).background(.black).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Take it out of Kept")
                }
            }
            .onHover { over = $0 }
    }
}
