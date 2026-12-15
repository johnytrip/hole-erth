import SwiftUI
import AppKit

@MainActor
final class ArchiveSearchModel: ObservableObject {
    @Published var text = ""
    @Published var scope: ArchiveScope = .clipart
    @Published var decade: Int?
    @Published var sort: ArchiveSort = .best
    @Published private(set) var hits: [ArchiveHit] = []
    @Published private(set) var total = 0
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published var selection: ArchiveHit.ID?
    private(set) var opened: Set<String> = []
    private var page = 1
    private var generation = 0
    private var pending: Task<Void, Never>?

    /// The disc a pasted link points to, if the field holds a link rather than search words.
    var link: String? { ArchiveOrg.identifier(from: text, strict: true) }
    var selected: ArchiveHit? { hits.first { $0.id == selection } }

    func start() {
        opened = ArchiveOrg.openedIDs()
        if opened.isEmpty, scope == .opened { scope = .clipart }
        run()
    }

    /// New search from page 1. Typing waits a moment so every keystroke isn’t a request.
    func run(debounce: Bool = false) {
        pending?.cancel()
        generation += 1
        let gen = generation
        pending = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
            }
            await fetch(page: 1, generation: gen)
        }
    }

    func loadMore() {
        guard !loading, scope != .opened, hits.count < total else { return }
        let gen = generation
        pending = Task { await fetch(page: page + 1, generation: gen) }
    }

    private func fetch(page p: Int, generation gen: Int) async {
        loading = true
        if p == 1 { error = nil }
        let (words, scope, decade, sort) = (link == nil ? text : "", scope, decade, sort)   // a pasted link still shows the collection below
        let result = await Task.detached(priority: .userInitiated) { () -> Result<([ArchiveHit], Int), Error> in
            if scope == .opened {
                let all = ArchiveOrg.openedDiscs()
                let w = words.trimmingCharacters(in: .whitespaces).lowercased()
                let found = w.isEmpty ? all : all.filter { ($0.title + " " + $0.id).lowercased().contains(w) }
                return .success((found, found.count))
            }
            return Result { try ArchiveOrg.search(words, scope: scope, decade: decade, sort: sort, page: p) }
        }.value
        guard gen == generation else { return }     // a newer search took over
        loading = false
        switch result {
        case .success(let (found, count)):
            if p == 1 {
                hits = found
                if let s = selection, !found.contains(where: { $0.id == s }) { selection = nil }
            } else {
                let have = Set(hits.map(\.id))
                hits += found.filter { !have.contains($0.id) }
            }
            total = count
            page = p
        case .failure(let e):
            if p == 1 { hits = []; total = 0 }
            error = e.localizedDescription
        }
    }
}

/// Find a disc on archive.org (or paste its link) and open it without downloading it.
struct ArchiveSheet: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m = ArchiveSearchModel()
    @AppStorage("archiveScope") private var savedScope = ArchiveScope.clipart.rawValue
    @FocusState private var fieldFocused: Bool
    var initialText = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            if let id = m.link { linkRow(id) }
            Divider()
            results
            Divider()
            footer
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 520, idealHeight: 640)
        .onAppear {
            m.scope = ArchiveScope(rawValue: savedScope) ?? .clipart
            if !initialText.isEmpty { m.text = initialText }
            else if let s = NSPasteboard.general.string(forType: .string), ArchiveOrg.identifier(from: s, strict: true) != nil {
                m.text = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            m.start()
            fieldFocused = true
        }
        .onChange(of: m.text) { m.run(debounce: true) }
        .onChange(of: m.scope) { savedScope = m.scope.rawValue; m.selection = nil; m.run() }
        .onChange(of: m.decade) { m.run() }
        .onChange(of: m.sort) { m.run() }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("archive.org", systemImage: "building.columns").font(.title3.bold())
                Spacer()
                Picker("Collection", selection: $m.scope) {
                    ForEach(ArchiveScope.allCases) { Text($0.title).help($0.help).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 8) {
                TextField("Search discs — or paste an archive.org link", text: $m.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                if m.scope != .opened {
                    Picker("Years", selection: $m.decade) {
                        Text("Any Year").tag(Int?.none)
                        Divider()
                        ForEach(ArchiveOrg.decades, id: \.self) { Text("\(String($0))s").tag(Int?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                    Picker("Sort", selection: $m.sort) {
                        ForEach(ArchiveSort.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
        .padding(16)
    }

    private func linkRow(_ id: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(.secondary)
            Text("Link to “\(id)”").lineLimit(1)
            Spacer()
            Button("Open Link") { open(id) }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1))
    }

    @ViewBuilder private var results: some View {
        ZStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136, maximum: 180), spacing: 14)], spacing: 18) {
                    ForEach(m.hits) { h in
                        DiscTile(hit: h, selected: m.selection == h.id, opened: m.opened.contains(h.id))
                            .onTapGesture(count: 2) { open(h) }
                            .simultaneousGesture(TapGesture().onEnded { m.selection = h.id })
                            .onAppear { if h.id == m.hits.last?.id { m.loadMore() } }
                    }
                }
                .padding(16)
                if m.loading, !m.hits.isEmpty { ProgressView().controlSize(.small).padding(.bottom, 16) }
            }
            if m.hits.isEmpty {
                if m.loading { ProgressView() }
                else { emptyNote.padding(40) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
    }

    @ViewBuilder private var emptyNote: some View {
        VStack(spacing: 8) {
            Image(systemName: m.error == nil ? "opticaldisc" : "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.tertiary)
            if let e = m.error {
                Text("Couldn’t reach archive.org").font(.headline)
                Text(e).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { m.run() }
            } else if m.scope == .opened {
                Text("Discs you open from archive.org show up here.").foregroundStyle(.secondary)
            } else {
                Text("No discs found").font(.headline)
                Text("Try fewer words, another year or another collection.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            if let h = m.selected {
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.title).font(.callout.bold()).lineLimit(1)
                    Text(details(h)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let s = h.summary { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(s) }
                }
            } else {
                Text(countText).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let h = m.selected {
                Button { NSWorkspace.shared.open(h.pageURL) } label: { Image(systemName: "safari") }
                    .buttonStyle(.borderless).help("Open this disc’s page on archive.org")
            }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(m.selected.map { $0.browsable ? "Open Disc" : "View on archive.org" } ?? "Open Disc") { openDefault() }
                .keyboardShortcut(.defaultAction)
                .disabled(m.selected == nil && m.link == nil)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 64)
    }

    private var countText: String {
        if m.scope == .opened { return m.hits.count == 1 ? "1 disc opened before" : "\(m.hits.count) discs opened before" }
        if m.total == 0 { return m.loading ? "Searching…" : "" }
        return "\(m.total.formatted()) discs · double-click one to browse it without downloading"
    }

    private func details(_ h: ArchiveHit) -> String {
        var parts: [String] = []
        if let y = h.year { parts.append(y) }
        if let s = h.sizeText { parts.append(s) }
        if let d = h.downloads, d > 0 { parts.append("\(d.formatted()) downloads") }
        parts.append(h.browsable ? (m.opened.contains(h.id) ? "opened before" : "browse without downloading") : "stored as a CD image to download")
        return parts.joined(separator: " · ")
    }

    // MARK: Opening

    private func openDefault() {
        if let id = m.link, m.selected == nil { open(id) }
        else if let h = m.selected { open(h) }
    }

    private func open(_ h: ArchiveHit) {
        guard h.browsable else { NSWorkspace.shared.open(h.pageURL); return }
        open(h.id)
    }

    private func open(_ id: String) {
        dismiss()
        lib.openArchive(id)
    }
}

struct DiscTile: View {
    let hit: ArchiveHit
    let selected: Bool
    let opened: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            AsyncImage(url: hit.coverURL, transaction: Transaction(animation: .easeOut(duration: 0.15))) { phase in
                switch phase {
                case .success(let img): img.resizable().aspectRatio(contentMode: .fit)
                case .failure: Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(.tertiary)
                default: Color.clear
                }
            }
            .frame(maxWidth: .infinity).frame(height: 120)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                if opened {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.multicolor)
                        .padding(5).help("Opened before — opens instantly")
                }
            }
            Text(hit.title).font(.caption.weight(.medium)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                if let y = hit.year { Text(y) }
                if !hit.browsable { Text(hit.year == nil ? "download only" : "· download only").foregroundStyle(.orange) }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Color.accentColor.opacity(0.18) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .help(hit.summary.map { hit.title + "\n\n" + String($0.prefix(300)) } ?? hit.title)
    }
}
