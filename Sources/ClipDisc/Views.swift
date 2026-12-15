import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Window: library on the left, page on the right

struct ContentView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio

    var body: some View {
        NavigationSplitView(columnVisibility: Binding(get: { studio.showLibrary ? .all : .detailOnly },
                                                      set: { studio.showLibrary = $0 != .detailOnly })) {
            Group {
                if lib.rootURL == nil && !lib.isScanning { WelcomeView() } else { LibraryPanel() }
            }
            .navigationSplitViewColumnWidth(min: 330, ideal: 420, max: 700)
        } detail: {
            StudioView()
        }
        .navigationTitle("")
        .searchable(text: $lib.searchText, placement: .sidebar, prompt: "Search: “playful 90s birds”")
        .sheet(isPresented: $lib.showLinkSheet) { ArchiveSheet() }
        .onDrop(of: [.fileURL, .url], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    if !url.isFileURL { lib.openArchive(url.absoluteString) }   // a link dragged from the browser
                    else if url.pathExtension == "clipcomp" { if let c = studio.projects.importFile(url) { studio.open(c) } }
                    else { lib.open(url) }
                }
            }
            return true
        }
        .alert("Problem", isPresented: Binding(get: { lib.errorMessage != nil }, set: { if !$0 { lib.errorMessage = nil } })) {
            Button("OK") { lib.errorMessage = nil }
        } message: { Text(lib.errorMessage ?? "") }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var lib: Library
    @State private var volumes: [URL] = []

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "opticaldisc").font(.system(size: 52)).foregroundStyle(.secondary)
            Text("ClipDisc").font(.largeTitle.bold())
            Text("Open a 1990s clipart CD-ROM and drag its pictures onto the page.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 300)
            Button { lib.presentOpenPanel() } label: { Label("Open Disc or Folder…", systemImage: "folder").padding(.horizontal, 6) }
                .controlSize(.large).buttonStyle(.borderedProminent)
            Button { lib.showLinkSheet = true } label: { Label("Find on archive.org…", systemImage: "building.columns").padding(.horizontal, 6) }
                .controlSize(.large)
            Text("Or drag or paste a disc’s archive.org link.").font(.caption).foregroundStyle(.secondary)
            ForEach(volumes, id: \.self) { v in
                Button { lib.open(v) } label: { Label(v.lastPathComponent, systemImage: "externaldrive") }.buttonStyle(.link)
            }
            Text("Originals are only read, never changed.").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey]
            volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
                .filter { (try? $0.resourceValues(forKeys: Set(keys)).volumeIsRootFileSystem) != true && $0.path.hasPrefix("/Volumes/") }
        }
    }
}

// MARK: - Drag & drop of library pictures

/// A still picture under the pointer while dragging, so nothing animates during the drag.
struct DragPreview: View {
    let image: CGImage?
    var body: some View {
        if let image {
            let w = Double(image.width), h = Double(image.height), s = min(1, 160 / max(w, h, 1))
            Image(decorative: image, scale: 1).resizable().interpolation(.none).frame(width: w * s, height: h * s).opacity(0.85)
        } else {
            Image(systemName: "photo").font(.largeTitle)
        }
    }
}

enum AssetDrop {
    static func provider(for item: ClipItem) -> NSItemProvider {
        let p = (item.isLocal ? Exporter.temporaryPNG(item).flatMap { NSItemProvider(contentsOf: $0) } : nil) ?? NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: UTType.clipAsset.identifier, visibility: .ownProcess) { done in
            done(Data(item.id.utf8), nil); return nil
        }
        p.suggestedName = item.baseName
        return p
    }
}

// MARK: - Library

struct LibraryPanel: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @State private var largeItem: ClipItem?
    @State private var newCollection = false
    @State private var collectionName = ""
    @FocusState private var gridFocused: Bool
    @State private var gridWidth: CGFloat = 400
    @State private var pinchBase: Double?
    @State private var selectedAt = Date.distantPast
    @AppStorage("showNames") private var showNames = false
    @AppStorage("previewHeight") private var previewHeight = 320.0

    var body: some View {
        VStack(spacing: 0) {
            header
            if let r = lib.remote { RemoteBanner(disc: r) }
            if !lib.query.vibes.isEmpty || !lib.query.categories.isEmpty { QueryLine() }
            if !lib.categoryCounts.isEmpty && lib.similarTo == nil { CategoryBar() }
            if !lib.subjectCounts.isEmpty { SubjectBar() }
            Divider()
            if lib.filtered.isEmpty && !lib.isScanning {
                ContentUnavailableView {
                    Label("No Pictures", systemImage: "photo")
                } description: {
                    Text(lib.sidebar == .recent ? "Pictures you put on a page show up here." : "Nothing matches.")
                } actions: { Button("Show Everything") { lib.resetFilters(); lib.sidebar = .all } }
            } else {
                grid
            }
            if let item = lib.selectedItem {
                PreviewDivider(height: $previewHeight)
                PreviewPanel(item: item, openLarge: { largeItem = item })
                    .frame(height: previewHeight)
            }
            if lib.isScanning || lib.isAnalyzing {
                Divider()
                HStack(spacing: 8) {
                    ProgressView(value: lib.isScanning ? lib.progress : lib.analysisProgress).frame(width: 80)
                    Text(lib.isScanning ? lib.status : "Sorting pictures by subject and mood… \(Int(lib.analysisProgress * 100))%")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
        }
        .sheet(item: $largeItem) { LargeViewer(item: $0) }
        .alert("New Collection", isPresented: $newCollection) {
            TextField("Name", text: $collectionName)
            Button("Create") {
                let id = lib.newCollection(collectionName.isEmpty ? "Collection \(lib.collections.count + 1)" : collectionName,
                                           with: lib.selection.map { [$0] } ?? [])
                lib.sidebar = .collection(id)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var sourceTitle: String {
        if let s = lib.similarTo, let i = lib.itemsByID[s] { return "Like \(i.baseName)" }
        switch lib.sidebar {
        case .all: return "All Pictures"
        case .favorites: return "Favorites"
        case .recent: return "Recently Used"
        case .animations: return "Animations"
        case .duplicates: return "Duplicates"
        case .collection(let id): return lib.collections.first { $0.id == id }?.name ?? "Collection"
        case .area(let a): return a.capitalized
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if lib.similarTo != nil {
                Button { lib.similarTo = nil } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless).help("Back")
            }
            Menu {
                Button("All Pictures") { lib.sidebar = .all }
                Button("Favorites (\(lib.favoriteCount))") { lib.sidebar = .favorites }
                Button("Recently Used") { lib.sidebar = .recent }
                if lib.animationCount > 0 { Button("Animations") { lib.sidebar = .animations } }
                Section("Disc") {
                    ForEach(lib.areas) { a in
                        Button("\(a.id.capitalized) – \(a.count)\(a.description.map { " · \($0)" } ?? "")") { lib.sidebar = .area(a.id) }
                    }
                }
                Section("Collections") {
                    ForEach(lib.collections) { c in Button("\(c.name) (\(c.items.count))") { lib.sidebar = .collection(c.id) } }
                    Button("New Collection…") { collectionName = ""; newCollection = true }
                }
                Divider()
                Button("Open Another Disc…") { lib.presentOpenPanel() }
                Button("Find on archive.org…") { lib.showLinkSheet = true }
                if let r = lib.remote { Button("Show “\(r.title)” on archive.org") { NSWorkspace.shared.open(r.pageURL) } }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(sourceTitle).font(.headline).lineLimit(1)
                    Text("\(lib.filtered.count) pictures").font(.caption).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Spacer()
            HStack(spacing: 3) {
                Image(systemName: "photo").imageScale(.small)
                Slider(value: $lib.thumbnailSize, in: 60...240).controlSize(.mini).frame(width: 64)
                Image(systemName: "photo").imageScale(.large)
            }
            .foregroundStyle(.secondary)
            .help("Picture size (⌘+ / ⌘− or pinch)")
            MoodMenu()
            Button { lib.reshuffle() } label: { Image(systemName: "shuffle") }
                .buttonStyle(.borderless).help("Shuffle the library: discover something unexpected")
            Menu {
                Picker("Sort", selection: $lib.sortOrder) { ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) } }
                Menu("Format") {
                    ForEach(lib.availableFormats) { f in
                        Toggle(f.rawValue, isOn: Binding(get: { lib.formats.contains(f) },
                                                         set: { if $0 { lib.formats.insert(f) } else { lib.formats.remove(f) } }))
                    }
                }
                Picker("Size", selection: $lib.sizeFilter) { ForEach(SizeFilter.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Colors", selection: $lib.colorFilter) { ForEach(ColorFilter.allCases) { Text($0.rawValue).tag($0) } }
                Divider()
                Button("Show Duplicates (\(lib.duplicateGroups.map(\.count).reduce(0, +)))") { lib.sidebar = .duplicates }
                Toggle("Show Names", isOn: $showNames)
                Toggle("Trim Empty Space in Thumbnails", isOn: $lib.trimWhitespace)
                if case .collection(let cid) = lib.sidebar {
                    Divider()
                    Button("Export This Collection…") { lib.exportCollection(cid) }
                    Button("Delete This Collection", role: .destructive) { lib.deleteCollection(cid) }
                }
                Divider()
                Button("Reset Filters") { lib.resetFilters() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Sort and more filters")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// Click opens the preview, clicking the same picture again closes it (the second click of a double-click doesn't).
    private func togglePreview(_ item: ClipItem) {
        if lib.selection == item.id, Date().timeIntervalSince(selectedAt) > NSEvent.doubleClickInterval {
            lib.selection = nil
        } else if lib.selection != item.id {
            lib.selection = item.id
            selectedAt = Date()
        }
    }

    private var grid: some View {
        let size = CGFloat(lib.thumbnailSize)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 8, maximum: size + 30), spacing: 8)], spacing: 10) {
                    ForEach(lib.filtered) { item in
                        ThumbCell(item: item, size: size, selected: lib.selection == item.id,
                                  favorite: lib.isFavorite(item), duplicates: lib.duplicateCount(item), trim: lib.trimWhitespace, showLabel: showNames)
                            .id(item.id)
                            .help(item.baseName)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { StudioActions.add(item, lib: lib, studio: studio) }
                            .simultaneousGesture(TapGesture().onEnded { togglePreview(item); gridFocused = true })
                            .contextMenu { ItemMenu(item: item, openLarge: { largeItem = item }) }
                            .onDrag { AssetDrop.provider(for: item) }
                    }
                }
                .padding(12)
                .background(GeometryReader { g in Color.clear.onAppear { gridWidth = g.size.width }.onChange(of: g.size.width) { _, w in gridWidth = w } })
            }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    if pinchBase == nil { pinchBase = lib.thumbnailSize }
                    lib.thumbnailSize = min(240, max(60, pinchBase! * v.magnification))
                }
                .onEnded { _ in pinchBase = nil })
            .focusable()
            .focused($gridFocused)
            .focusEffectDisabled()
            .onChange(of: gridFocused) { _, f in if f { studio.focusArea = .library } }
            .onKeyPress(.escape) { lib.selection = nil; return .handled }
            .onKeyPress(characters: ["."]) { _ in if let i = lib.selectedItem { lib.toggleFavorite(i) }; return .handled }
            .onKeyPress(.rightArrow) { move(1, proxy) }
            .onKeyPress(.leftArrow) { move(-1, proxy) }
            .onKeyPress(.downArrow) { move(columns(size), proxy) }
            .onKeyPress(.upArrow) { move(-columns(size), proxy) }
            .onKeyPress(.space) { if let i = lib.selectedItem { largeItem = i }; return .handled }
            .onKeyPress(.return) { if let i = lib.selectedItem { StudioActions.add(i, lib: lib, studio: studio) }; return .handled }
        }
    }

    private func columns(_ size: CGFloat) -> Int { max(1, Int((gridWidth - 24 + 8) / (size + 16))) }

    private func move(_ delta: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let list = lib.filtered
        guard !list.isEmpty else { return .ignored }
        let idx = list.firstIndex { $0.id == lib.selection } ?? -delta.signum()
        let n = min(max(0, idx + delta), list.count - 1)
        lib.selection = list[n].id
        withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(list[n].id) }
        return .handled
    }
}

/// Tone / style / era filters in one menu instead of a panel.
struct MoodMenu: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        Menu {
            ForEach(VibeKind.allCases, id: \.self) { kind in
                Section(kind.rawValue) {
                    ForEach(Vibe.all.filter { $0.kind == kind }) { v in
                        Toggle(v.name, isOn: Binding(get: { lib.vibeFilters.contains(v) },
                                                     set: { if $0 { lib.vibeFilters.insert(v) } else { lib.vibeFilters.remove(v) } }))
                    }
                }
            }
            Divider()
            Button("Clear Mood") { lib.vibeFilters = [] }.disabled(lib.vibeFilters.isEmpty)
        } label: {
            Label(lib.vibeFilters.isEmpty ? "Mood" : lib.vibeFilters.sorted().map(\.name).joined(separator: ", "), systemImage: "sparkles")
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Filter by tone, style and era. You can also type moods in the search field.")
    }
}

/// Shows how a typed search was understood.
struct QueryLine: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        let q = lib.query
        let parts = q.vibes.map { $0.options.map(\.name).joined(separator: " or ") } + q.categories.sorted() + q.words.map { "“\($0.lowercased())”" }
        Label("Looking for: " + parts.joined(separator: " · "), systemImage: "text.magnifyingglass")
            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.bottom, 4)
    }
}

struct CategoryBar: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Chip(title: "All", count: lib.scoped.count, on: lib.categories.isEmpty) { lib.categories = [] }
                ForEach(lib.categoryCounts, id: \.0) { c, n in
                    Chip(title: c, icon: ContentCategory.icons[c], count: n, on: lib.categories.contains(c)) { toggle(c, in: &lib.categories) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .help("Click a category to filter. ⌘-click to combine several.")
    }
}

struct SubjectBar: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(lib.subjectCounts, id: \.0) { s, n in
                    Chip(title: s, count: n, on: lib.selectedSubjects.contains(s), small: true) { toggle(s, in: &lib.selectedSubjects) }
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

@MainActor func toggle(_ v: String, in set: inout Set<String>) {
    if NSEvent.modifierFlags.contains(.command) {
        if set.contains(v) { set.remove(v) } else { set.insert(v) }
    } else {
        set = set == [v] ? [] : [v]
    }
}

struct Chip: View {
    let title: String
    var icon: String? = nil
    var count: Int? = nil
    let on: Bool
    var small = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).imageScale(.small) }
                Text(title)
                if let count { Text("\(count)").foregroundStyle(on ? Color.white.opacity(0.8) : Color.secondary).monospacedDigit() }
            }
            .font(small ? .caption : .callout)
            .padding(.horizontal, small ? 8 : 10).padding(.vertical, small ? 3 : 4)
            .background(on ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
            .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 10_000
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); width = max(width, x - spacing)
        }
        return CGSize(width: min(width, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

struct ThumbCell: View {
    let item: ClipItem
    let size: CGFloat
    let selected: Bool
    let favorite: Bool
    var duplicates = 0
    let trim: Bool
    var showLabel = true
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(Color.white)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(max(image.size.width, image.size.height) < size * 0.9 ? .none : .high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: min(size - 10, max(image.size.width, (size - 10) * 0.5)),
                               maxHeight: min(size - 10, max(image.size.height, (size - 10) * 0.5)))
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 3))
            .overlay(alignment: .topTrailing) {
                if item.isAnimated || favorite {
                    HStack(spacing: 3) {
                        if item.isAnimated { Image(systemName: "play.fill") }
                        if favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    }
                    .font(.caption2).padding(.horizontal, 4).padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: Capsule()).foregroundStyle(.white).padding(4)
                }
            }
            if showLabel {
                Text(item.baseName).font(.caption2).lineLimit(1).foregroundStyle(selected ? Color.accentColor : .secondary)
            }
        }
        .frame(width: size + 6)
        .task(id: item.id + (trim ? "t" : "")) {
            image = ThumbnailCache.shared.cached(item.id)
            if image == nil {
                image = await ThumbnailCache.shared.thumbnail(for: item, trim: trim)
                failed = image == nil
            }
        }
    }
}

struct ItemMenu: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let item: ClipItem
    var openLarge: () -> Void

    var body: some View {
        Button("Add to Page") { StudioActions.add(item, lib: lib, studio: studio) }
        if let l = studio.primary { Button("Replace “\(l.asset.name)” on Page") { StudioActions.replace(l.id, with: item, lib: lib, studio: studio) } }
        Button("More Like This") { lib.selection = item.id; lib.similarTo = item.id }
        Button("Large View") { openLarge() }
        Divider()
        Button(lib.isFavorite(item) ? "Remove from Favorites" : "Add to Favorites") { lib.toggleFavorite(item) }
        CollectionMenu(item: item)
        Divider()
        Button("Copy Image") { Exporter.copyToPasteboard(item) }
        Button("Export as PNG…") { Exporter.saveSingle(item, original: false) }
        Button("Save Original File…") { Exporter.saveSingle(item, original: true) }
    }
}

struct CollectionMenu: View {
    @EnvironmentObject var lib: Library
    let item: ClipItem
    var body: some View {
        Menu("Add to Collection") {
            ForEach(lib.collections) { c in
                Button(c.name) { lib.addToCollection(c.id, ids: [item.id]) }.disabled(c.items.contains(item.id))
            }
            if !lib.collections.isEmpty { Divider() }
            Button("New Collection") { lib.newCollection("Collection \(lib.collections.count + 1)", with: [item.id]) }
        }
        if case .collection(let cid) = lib.sidebar {
            Button("Remove from This Collection") { lib.removeFromCollection(cid, id: item.id) }
        }
    }
}

// MARK: - Preview: the step between browsing and the page

/// Drag to change how much room the preview takes.
struct PreviewDivider: View {
    @Binding var height: Double
    @State private var start: Double?
    var body: some View {
        ZStack {
            Divider()
            Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 36, height: 4)
        }
        .frame(height: 10)
        .contentShape(Rectangle())
        .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { v in
                if start == nil { start = height }
                height = min(640, max(200, start! - v.translation.height))
            }
            .onEnded { _ in start = nil })
    }
}

struct PreviewPanel: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let item: ClipItem
    var openLarge: () -> Void
    @StateObject private var model = PreviewModel()
    @State private var newTag = ""
    @State private var showInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PreviewImage(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                .overlay(alignment: .topTrailing) {
                    Button { lib.selection = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                        .buttonStyle(.plain).foregroundStyle(.black.opacity(0.3)).padding(6).help("Close preview (esc)")
                }
                .overlay(alignment: .bottom) { PlaybackControls(model: model).padding(6).background(.regularMaterial, in: Capsule()).padding(6).opacity(model.isAnimation ? 1 : 0) }
                .onTapGesture(count: 2) { openLarge() }
                .onDrag {
                    model.stop()   // a playing GIF redraws many times a second, which freezes the drag
                    return AssetDrop.provider(for: item)
                } preview: { DragPreview(image: model.image) }
                .help("Drag onto the page · double-click for a large view")

            HStack(spacing: 8) {
                Text(item.baseName).font(.headline).lineLimit(1)
                Button { lib.toggleFavorite(item) } label: {
                    Image(systemName: lib.isFavorite(item) ? "star.fill" : "star").foregroundStyle(lib.isFavorite(item) ? .yellow : .secondary)
                }
                .buttonStyle(.borderless).help("Favorite (.)")
                Button { showInfo.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("More info (⌥⌘I)")
                    .popover(isPresented: $showInfo, arrowEdge: .bottom) { PictureInfo(item: item) }
                Spacer()
                Button("More Like This") { lib.similarTo = item.id }.help("⌘L")
                Button { StudioActions.add(item, lib: lib, studio: studio) } label: { Label("Add to Page", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).help("⌘↩ · or drag the picture onto the page")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    Menu {
                        Button("Automatic") { lib.setCategory(nil, for: item) }
                        Divider()
                        ForEach(ContentCategory.order, id: \.self) { c in Button(c) { lib.setCategory(c, for: item) } }
                    } label: { Label(lib.category(item), systemImage: ContentCategory.icons[lib.category(item)] ?? "tag") }
                    .menuStyle(.borderlessButton).fixedSize().font(.caption).help("Wrong category? Pick another.")
                    ForEach(lib.topVibes(item).prefix(4), id: \.0) { v, _ in
                        Chip(title: v.name, on: false, small: true) { lib.vibeFilters = [v] }.help("Show more \(v.name.lowercased()) pictures")
                    }
                    ForEach(lib.tags(item), id: \.self) { t in
                        HStack(spacing: 2) {
                            Text("#" + t)
                            Button { lib.removeTag(t, from: item) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        }
                        .font(.caption).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                    TextField("+ tag", text: $newTag)
                        .textFieldStyle(.roundedBorder).font(.caption).frame(width: 70)
                        .onSubmit { lib.addTag(newTag, to: item); newTag = "" }
                        .help("Your own words: they become searchable. Mood and era words (70s, elegant…) feed the Mood filter.")
                }
            }
        }
        .padding(10)
        .onChange(of: studio.infoRequest) { _, _ in showInfo = true }
        .task(id: item.id) { showInfo = false; await model.load(item) }
        .onDisappear { model.stop() }
    }
}

/// Technical and historical details, only when asked for.
struct PictureInfo: View {
    @EnvironmentObject var lib: Library
    let item: ClipItem
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name).font(.system(.headline, design: .monospaced)).textSelection(.enabled)
            if !item.description.isEmpty {
                Text("“\(item.description)”").font(.callout).italic().fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                row("Saved", item.savedDate ?? "unknown")
                row("Archive", item.container)
                row("Disc area", item.area.capitalized)
                row("Format", item.format.rawValue + (item.format.isVector ? " (vector)" : ""))
                row("Size", item.width > 0 ? "\(item.width) × \(item.height) pixels" : "not downloaded yet")
                if !item.format.isVector { row("Colours", item.colorDescription) }
                if item.frames > 1 { row("Frames", "\(item.frames)") }
                if let s = lib.subject(item) { row("Looks like", s) }
                if let r = lib.remote {
                    row("From", "archive.org · \(r.title)\(r.year.map { " (\($0))" } ?? "")")
                    if let rights = r.rights { row("Rights", rights) }
                }
            }
            .font(.callout)
            Divider()
            HStack {
                if let r = lib.remote { Button("Open on archive.org") { NSWorkspace.shared.open(r.pageURL) } }
                else { Button("Show Archive in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.containerURL]) } }
                Menu("Export") {
                    Button("Copy Image") { Exporter.copyToPasteboard(item) }
                    Button("Export as PNG…") { Exporter.saveSingle(item, original: false) }
                    Button("Save Original File…") { Exporter.saveSingle(item, original: true) }
                    CollectionMenu(item: item)
                }
                .fixedSize()
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }
}

// MARK: - archive.org

/// Shown above the pictures of a disc that lives on archive.org.
struct RemoteBanner: View {
    @EnvironmentObject var lib: Library
    let disc: RemoteDisc
    var body: some View {
        HStack(spacing: 10) {
            AsyncImage(url: disc.coverURL) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.secondary.opacity(0.15) }
                .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(disc.title).font(.callout.bold()).lineLimit(1)
                Text(lib.remoteNote ?? "archive.org\(disc.year.map { " · \($0)" } ?? "") · pictures load as you look")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let p = lib.downloading { ProgressView(value: p).controlSize(.small) }
            }
            Spacer(minLength: 4)
            Button { NSWorkspace.shared.open(disc.pageURL) } label: { Image(systemName: "safari") }
                .buttonStyle(.borderless).help("Open this disc’s page on archive.org")
            Button("Keep Offline") { lib.keepOffline() }
                .controlSize(.small).disabled(lib.downloading != nil)
                .help("Download the whole disc (\(ByteCountFormatter.string(fromByteCount: Int64(disc.downloadSize), countStyle: .file))) to your Downloads folder")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08))
    }
}
