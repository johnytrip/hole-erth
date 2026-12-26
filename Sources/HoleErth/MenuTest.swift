import SwiftUI
import AppKit

/// `HOLEERTH_HOME=<scratch> HoleErth --menu-test <disc>`: the real app, with its window off screen, chooses from the Picture menu.
@MainActor
enum MenuTest {
    static var asked: Bool { CommandLine.arguments.contains("--menu-test") && ProcessInfo.processInfo.environment["HOLEERTH_HOME"] != nil }

    static func run(_ lib: Library, _ studio: Studio, _ desk: Desk) {
        NSApp.setActivationPolicy(.accessory)
        var bad = 0
        func check(_ ok: Bool, _ s: String) { print(ok ? "  ok    " : "  FAIL  ", s); if !ok { bad += 1 } }
        func menu() -> NSMenu? { let m = NSApp.mainMenu?.item(withTitle: "Picture")?.submenu; m?.delegate?.menuNeedsUpdate?(m!); m?.update(); return m }
        func on(_ t: String) -> Bool? { menu()?.item(withTitle: t)?.isEnabled }
        func choose(_ t: String) { if let m = menu(), let i = m.items.firstIndex(where: { $0.title == t }), m.items[i].isEnabled { m.performActionForItem(at: i) } }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        Task {
            NSApp.windows.forEach { $0.setFrameOrigin(NSPoint(x: -30000, y: -30000)) }
            lib.open(URL(fileURLWithPath: CommandLine.arguments.last!)); desk.place = .find
            for _ in 0..<80 { await wait(0.5); if !lib.isScanning, !lib.isAnalyzing, !lib.items.isEmpty { break } }
            lib.selection = nil; await wait(0.6)
            let names = ["Put on Page", "Looks Like This", "Opposite Of", "Keep  K", "Show Info", "Export Picture as PNG…", "Save Original File…"]
            check(names.allSatisfy { on($0) == false }, "nothing picked: every picture item is grey \(names.map { "\(on($0).map(String.init) ?? "missing")" })")
            let pic = lib.filtered[3]
            lib.selection = pic.id; await wait(0.6)
            check(names.allSatisfy { on($0) == true || (!lib.meaningReady && $0 == "Opposite Of") }, "a picture from the disc: they work \(names.map { on($0) ?? false })")
            choose("Opposite Of"); await wait(0.8); check(!lib.meaningReady || lib.similarTo == pic.id && lib.exploreMode == .oppositeOf, "Opposite Of shows opposites")
            choose("Clear the Search"); await wait(0.5); check(lib.similarTo == nil, "Clear the Search clears")
            choose("Keep  K"); await wait(1); check(lib.isKept(pic), "Keep keeps it")
            let r = studio.infoRequest; choose("Show Info"); await wait(0.5); check(studio.infoRequest == r + 1, "Show Info asks for the details")
            choose("Put on Page"); await wait(1.2); check(studio.comp.layers.count == 1, "Put on Page puts it there")
            lib.selection = nil; desk.place = .page; studio.selection = Set(studio.comp.layers.map(\.id)); await wait(0.8)
            check(on("Put on Page") == false && on("Looks Like This") == true && on("Show Info") == true, "on PAGE the menu is about the picture picked on the page")
            choose("Looks Like This"); await wait(0.8); check(desk.place == .find && lib.similarTo == pic.id, "and Looks Like This goes to FIND with it")
            let scan = Digger.shared.add(PageRef(issue: "x", doc: "x", leaf: 1, title: "X", year: nil)); lib.similarTo = nil; lib.selection = scan.id; await wait(0.6)
            check(on("Looks Like This") == false && on("Keep  K") == true, "a zine page: what can't work is grey, the rest works")
            desk.place = .think; await wait(0.6); check(on("Keep  K") == false, "on THINK there is no picture to act on")
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); fflush(stdout); exit(bad == 0 ? 0 : 1)
        }
    }
}
