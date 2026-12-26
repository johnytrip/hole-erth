import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpen: (([URL]) -> Void)?
    var pending: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if let onOpen { onOpen(urls) } else { pending = urls }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct HoleErthApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var library = Library()
    @StateObject private var projects: ProjectStore
    @StateObject private var studio: Studio
    @StateObject private var desk = Desk()
    @AppStorage("showNames") private var showNames = false

    init() {
        SelfTest.runIfRequested()
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)   // keeps archive.org disc covers
        let p = ProjectStore()
        _projects = StateObject(wrappedValue: p)
        _studio = StateObject(wrappedValue: Studio(projects: p))
    }

    private var onPage: Bool { desk.place == .page }
    private var picture: ClipItem? {
        switch desk.place {
        case .think: return nil
        case .find: return library.selectedItem
        case .page: return studio.primary?.asset.itemID.flatMap { library.anyItem($0) }
        }
    }
    private var editingText: Bool { NSApp.keyWindow?.firstResponder is NSText }

    private func open(_ urls: [URL]) { desk.receive(urls, lib: library, studio: studio) }

    var body: some Scene {
        WindowGroup("HOLE ERTH") {
            ShellView()
                .environmentObject(library)
                .environmentObject(studio)
                .environmentObject(projects)
                .environmentObject(desk)
                .frame(minWidth: 1080, minHeight: 680)
                .onAppear {
                    delegate.onOpen = { open($0) }
                    if MenuTest.asked { MenuTest.run(library, studio, desk); return }
                    if !delegate.pending.isEmpty { open(delegate.pending) } else if CommandLine.arguments.count > 1,
                        !CommandLine.arguments[1].hasPrefix("-") {
                        open([URL(fileURLWithPath: CommandLine.arguments[1])])
                    } else { desk.begin(library) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    studio.saveNow()
                    SheetStore.shared.saveNow()
                    library.detachImage()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            // Shortcuts follow Pixelmator Pro where the two apps overlap.
            CommandGroup(replacing: .newItem) {
                Button("New Page") { studio.newComposition(); desk.place = .page }.keyboardShortcut("n")
                Button("Import Your Own…") { desk.place = .find; desk.bring(library.choose(), lib: library) }.keyboardShortcut("o")
                Divider()
                Button("Import Page…") { ProjectExporter.importProject(studio: studio); desk.place = .page }
            }
            CommandGroup(after: .saveItem) {
                Button("Export…") { studio.showExport = true }
                    .keyboardShortcut("e").disabled(studio.comp.isEmpty)
                Button("Export for Web…") { ProjectExporter.save(studio.comp, kind: .png(150)) }
                    .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(studio.comp.isEmpty)
            }
            CommandGroup(replacing: .pasteboard) {
                // Text fields keep normal editing; elsewhere these act on pictures.
                Button("Cut") {
                    if editingText || studio.focusArea != .page { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) } else { studio.cutSelected() }
                }.keyboardShortcut("x")
                Button("Copy") {
                    if editingText { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                    else if studio.focusArea == .page { studio.copySelected() }
                    else if let i = library.selectedItem { Exporter.copyToPasteboard(i) }
                }.keyboardShortcut("c")
                Button("Paste") {
                    if editingText { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                    else if let s = NSPasteboard.general.string(forType: .string), ArchiveOrg.link(s) != nil { desk.link = s.trimmingCharacters(in: .whitespacesAndNewlines); desk.place = .find }
                    else { studio.paste(); desk.place = .page }
                }.keyboardShortcut("v")
                Button("Select All") {
                    if editingText { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                    else if onPage { studio.selection = Set(studio.comp.layers.map(\.id)); studio.inspecting = .layer }
                }.keyboardShortcut("a")
                Button("Delete") {
                    if editingText { NSApp.sendAction(#selector(NSText.deleteBackward(_:)), to: nil, from: nil) }
                    else if onPage { studio.deleteSelected() }
                }.keyboardShortcut(.delete, modifiers: []).disabled(studio.selection.isEmpty || !onPage)
                Divider()
                Button("Duplicate") { studio.duplicateSelected() }
                    .keyboardShortcut("d", modifiers: [.command, .shift]).disabled(studio.selection.isEmpty || !onPage)
                Button("Deselect") { studio.selection = []; studio.inspecting = .page }
                    .keyboardShortcut("d").disabled(studio.selection.isEmpty || !onPage)
                Button("Remove Background  ⇧⌫") { let on = !(studio.selectedLayers.first?.knockout ?? true); studio.editSelected("Remove Background") { $0.knockout = on } }
                    .disabled(studio.selection.isEmpty || !onPage)
            }
            CommandMenu("Picture") {
                // The picture you can see: the one picked on the page, or the one in FIND's close look.
                let pic = picture
                Button("Put on Page") { if let i = pic { StudioActions.add(i, lib: library, studio: studio) } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(pic == nil || onPage)
                ForEach(Explore.allCases) { mode in
                    let b = Button(mode == .looksLike ? "Looks Like This" : mode.title) { if let i = pic { desk.place = .find; library.explore(from: i, mode) } }
                        .disabled(pic.map { !library.canExplore($0, mode) } ?? true)
                    if mode == .looksLike { b.keyboardShortcut("l") } else { b }
                }
                Button("Look Inside Its Disc") { if let i = pic { desk.lookInside(i, lib: library) } }.disabled(pic.flatMap { desk.home(of: $0, library) } == nil)
                Button("Keep  K") { if let i = pic { library.toggleKeep(i) } }.disabled(pic == nil)
                Button("Show Info") {
                    guard let i = pic else { return }
                    let wait = desk.place != .find
                    if wait { desk.look(i, lib: library) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + (wait ? 0.4 : 0)) { studio.infoRequest += 1 }
                }
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(pic == nil)
                Divider()
                Button("Export Picture as PNG…") { if let i = pic { Exporter.saveSingle(i, original: false) } }.disabled(pic == nil)
                Button("Save Original File…") { if let i = pic { Exporter.saveSingle(i, original: true) } }.disabled(pic == nil)
                Button("Export All Shown as PNG…") { library.exportShown(asPNG: true) }.disabled(library.filtered.isEmpty || desk.place != .find || !Digger.shared.usesDisc)
                Divider()
                Button("Clear the Search") { library.resetFilters() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(desk.place != .find)
            }
            CommandMenu("Disc") {
                // The disc, folder or files you are inside of. The same buttons are on its card.
                Button("About What Is Open") { desk.place = .find; desk.about = true }.disabled(!desk.inside)
                Button("Save on This Mac…") { library.keepOffline() }.disabled(!desk.inside || library.remote == nil || library.downloading != nil)
                Button("See on archive.org") { if let r = library.remote { NSWorkspace.shared.open(r.pageURL) } }.disabled(!desk.inside || library.remote == nil)
                Divider()
                Button(library.wayOut) { desk.goOut(library) }
                    .keyboardShortcut("w", modifiers: [.command, .shift]).disabled(library.rootURL == nil)
            }
            CommandMenu("Arrange") {
                Button("Bring Forward") { studio.bringForward() }.keyboardShortcut("]").disabled(studio.selection.isEmpty || !onPage)
                Button("Bring to Front") { studio.bringToFront() }.keyboardShortcut("]", modifiers: [.command, .option]).disabled(studio.selection.isEmpty || !onPage)
                Button("Send Backward") { studio.sendBackward() }.keyboardShortcut("[").disabled(studio.selection.isEmpty || !onPage)
                Button("Send to Back") { studio.sendToBack() }.keyboardShortcut("[", modifiers: [.command, .option]).disabled(studio.selection.isEmpty || !onPage)
                Divider()
                Menu("Align") {
                    Button("Left Edges") { studio.align(.left) }.keyboardShortcut(.leftArrow, modifiers: [.command, .control])
                    Button("Horizontal Centers") { studio.align(.hCenter) }.keyboardShortcut("h", modifiers: [.command, .control])
                    Button("Right Edges") { studio.align(.right) }.keyboardShortcut(.rightArrow, modifiers: [.command, .control])
                    Divider()
                    Button("Top Edges") { studio.align(.top) }.keyboardShortcut(.upArrow, modifiers: [.command, .control])
                    Button("Vertical Centers") { studio.align(.vCenter) }.keyboardShortcut("v", modifiers: [.command, .control])
                    Button("Bottom Edges") { studio.align(.bottom) }.keyboardShortcut(.downArrow, modifiers: [.command, .control])
                }
                .disabled(studio.selection.isEmpty || !onPage)
                Menu("Layout") { ForEach(LayoutPreset.allCases) { p in Button(p.rawValue) { studio.arrange(p) } } }
                Button("Fill Empty Cells with Random Pictures") { StudioActions.shuffle(lib: library, studio: studio) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("Lock / Unlock") { studio.editSelected("Lock") { $0.locked.toggle() } }.disabled(studio.selection.isEmpty || !onPage)
                Button("Duplicate Page") { studio.saveNow(); studio.open(projects.duplicate(studio.comp)) }
            }
            CommandGroup(before: .toolbar) {
                Button("Think") { if desk.place == .think { desk.sheet = nil }; desk.place = .think }.keyboardShortcut("1")
                Button("Find") { desk.place = .find }.keyboardShortcut("2")
                Button("Page") { desk.place = .page }.keyboardShortcut("3")
                Button("Pictures") { desk.show(covers: false, library) }.keyboardShortcut("4").disabled(desk.place == .find && !desk.covers)
                Button("Whole Issues") { desk.show(covers: true, library) }.keyboardShortcut("5").disabled(desk.place == .find && desk.covers)
                Button("Go Back") { desk.goBack(library) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(desk.trail.isEmpty)
                Button("Search") {
                    desk.place = .find
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NotificationCenter.default.post(name: .focusSearch, object: nil) }
                }.keyboardShortcut("f")
                Divider()
                // ⌘+ / ⌘− zoom whichever side has the keyboard: thumbnails or page.
                Button("Zoom In") { studio.focusArea == .library ? library.zoomThumbnails(1.2) : studio.zoomIn() }.keyboardShortcut("+")
                Button("Zoom Out") { studio.focusArea == .library ? library.zoomThumbnails(1 / 1.2) : studio.zoomOut() }.keyboardShortcut("-")
                Button("Zoom to Fit") { studio.zoomToFit() }.keyboardShortcut("0")
                Button("Actual Size") { studio.actualSize() }.keyboardShortcut("0", modifiers: [.command, .option])
                Divider()
                Toggle("Grid", isOn: Binding(get: { studio.comp.showGrid }, set: { v in studio.edit("Grid") { $0.showGrid = v } }))
                    .keyboardShortcut("'", modifiers: [.command, .option])
                Toggle("Snap to Guides", isOn: Binding(get: { studio.comp.snap }, set: { v in studio.edit("Snap") { $0.snap = v } }))
                    .keyboardShortcut(";", modifiers: [.command, .option])
                Toggle("Square Pixels", isOn: Binding(get: { studio.comp.crisp }, set: { v in studio.edit("Square Pixels") { $0.crisp = v } }))
                Menu("Margin") { ForEach([0.0, 6, 12, 20], id: \.self) { m in Button("\(Int(m)) mm") { studio.edit("Margin") { $0.margin = m } } } }
                Divider()
                Toggle("Names on the Wall", isOn: $showNames)
                Toggle("Trim Empty Space on the Wall", isOn: $library.trimWhitespace)
                if library.meaningInstalled { Button("Remove Search by Meaning…") { library.removeMeaningModel() } }
                Divider()
            }
        }
    }
}
