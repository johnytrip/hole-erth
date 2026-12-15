import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpen: ((URL) -> Void)?
    var pending: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        if let onOpen { onOpen(u) } else { pending = u }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct ClipDiscApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var library = Library()
    @StateObject private var projects: ProjectStore
    @StateObject private var studio: Studio

    init() {
        SelfTest.runIfRequested()
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)   // keeps archive.org disc covers
        let p = ProjectStore()
        _projects = StateObject(wrappedValue: p)
        _studio = StateObject(wrappedValue: Studio(projects: p))
    }

    private var editingText: Bool { NSApp.keyWindow?.firstResponder is NSText }

    private func open(_ url: URL) {
        if url.pathExtension.lowercased() == "clipcomp" {
            if let c = projects.importFile(url) { studio.open(c) }
        } else {
            library.open(url)
        }
    }

    var body: some Scene {
        WindowGroup("ClipDisc") {
            ContentView()
                .environmentObject(library)
                .environmentObject(studio)
                .environmentObject(projects)
                .frame(minWidth: 1100, minHeight: 640)
                .onAppear {
                    delegate.onOpen = { open($0) }
                    if let p = delegate.pending { open(p) } else if CommandLine.arguments.count > 1,
                        !CommandLine.arguments[1].hasPrefix("-") {
                        open(URL(fileURLWithPath: CommandLine.arguments[1]))
                    } else { library.restoreLast() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    studio.saveNow()
                    library.detachImage()
                }
        }
        .defaultSize(width: 1500, height: 900)
        .commands {
            // Shortcuts follow Pixelmator Pro where the two apps overlap.
            CommandGroup(replacing: .newItem) {
                Button("New Moodboard") { studio.newComposition() }.keyboardShortcut("n")
                Button("Open Disc…") { library.presentOpenPanel() }.keyboardShortcut("o")
                Button("Find on archive.org…") { library.showLinkSheet = true }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Import Moodboard…") { ProjectExporter.importProject(studio: studio) }
                Divider()
                Button("Close Disc") { library.closeDisc() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(library.rootURL == nil)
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
                    else if let s = NSPasteboard.general.string(forType: .string), ArchiveOrg.identifier(from: s, strict: true) != nil { library.openArchive(s) }
                    else { studio.paste() }
                }.keyboardShortcut("v")
                Button("Select All") {
                    if editingText { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                    else { studio.selection = Set(studio.comp.layers.map(\.id)); studio.inspecting = .layer }
                }.keyboardShortcut("a")
                Button("Delete") {
                    if editingText { NSApp.sendAction(#selector(NSText.deleteBackward(_:)), to: nil, from: nil) }
                    else { studio.deleteSelected() }
                }.keyboardShortcut(.delete, modifiers: []).disabled(studio.selection.isEmpty)
                Divider()
                Button("Duplicate") { studio.duplicateSelected() }
                    .keyboardShortcut("d", modifiers: [.command, .shift]).disabled(studio.selection.isEmpty)
                Button("Deselect") { studio.selection = []; studio.inspecting = .page }
                    .keyboardShortcut("d").disabled(studio.selection.isEmpty)
                Button("Remove Background  ⇧⌫") { let on = !(studio.selectedLayers.first?.knockout ?? true); studio.editSelected("Remove Background") { $0.knockout = on } }
                    .disabled(studio.selection.isEmpty)
            }
            CommandMenu("Picture") {
                Button("Add to Page") { if let i = library.selectedItem { StudioActions.add(i, lib: library, studio: studio) } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(library.selectedItem == nil)
                Button("More Like This") { if let i = library.selectedItem { library.similarTo = i.id } }
                    .keyboardShortcut("l").disabled(library.selectedItem == nil)
                Button("Favorite  .") { if let i = library.selectedItem { library.toggleFavorite(i) } }
                    .disabled(library.selectedItem == nil)
                Button("Show Info") { studio.infoRequest += 1 }
                    .keyboardShortcut("i", modifiers: [.command, .option]).disabled(library.selectedItem == nil)
                Divider()
                Button("Export Picture as PNG…") { if let i = library.selectedItem { Exporter.saveSingle(i, original: false) } }
                    .disabled(library.selectedItem == nil)
                Button("Save Original File…") { if let i = library.selectedItem { Exporter.saveSingle(i, original: true) } }
                    .disabled(library.selectedItem == nil)
                Button("Export All Shown as PNG…") { library.exportShown(asPNG: true) }.disabled(library.filtered.isEmpty)
                Divider()
                Button("Reset Filters") { library.resetFilters() }.keyboardShortcut("r", modifiers: [.command, .option])
            }
            CommandMenu("Arrange") {
                Button("Bring Forward") { studio.bringForward() }.keyboardShortcut("]").disabled(studio.selection.isEmpty)
                Button("Bring to Front") { studio.bringToFront() }.keyboardShortcut("]", modifiers: [.command, .option]).disabled(studio.selection.isEmpty)
                Button("Send Backward") { studio.sendBackward() }.keyboardShortcut("[").disabled(studio.selection.isEmpty)
                Button("Send to Back") { studio.sendToBack() }.keyboardShortcut("[", modifiers: [.command, .option]).disabled(studio.selection.isEmpty)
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
                .disabled(studio.selection.isEmpty)
                Menu("Layout") { ForEach(LayoutPreset.allCases) { p in Button(p.rawValue) { studio.arrange(p) } } }
                Button("Fill Empty Cells with Random Pictures") { StudioActions.shuffle(lib: library, studio: studio) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("Lock / Unlock") { studio.editSelected("Lock") { $0.locked.toggle() } }.disabled(studio.selection.isEmpty)
                Button("Duplicate Moodboard") { studio.saveNow(); studio.open(projects.duplicate(studio.comp)) }
            }
            CommandGroup(before: .toolbar) {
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
                Divider()
                Button(studio.showLibrary ? "Hide Library" : "Show Library") { studio.showLibrary.toggle() }.keyboardShortcut("l", modifiers: .option)
                Button(studio.showInspector ? "Hide Inspector" : "Show Inspector") { studio.showInspector.toggle() }.keyboardShortcut("t", modifiers: .option)
                Divider()
            }
        }
    }
}
