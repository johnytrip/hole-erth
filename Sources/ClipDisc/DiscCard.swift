import SwiftUI
import AppKit

// What you are inside of: a disc, a folder or files. It has a card of its own, like Get Info on the old Mac.

extension Library {
    var isDisc: Bool { placeWord == "this disc" }
    /// Over the card: DISC, FOLDER, FILE.
    var placeName: String { isDisc ? "DISC" : placeWord == "this folder" ? "FOLDER" : placeWord == "this file" ? "FILE" : "FILES" }
    /// Discs are ejected, everything else is closed.
    var wayOut: String { isDisc ? "Eject" : "Close" }
    /// The disc's one clip art folder, when it has other things too.
    var clipArea: String? {
        let clip = areas.filter { ($0.id + " " + ($0.description ?? "")).uppercased().contains("CLIP") }
        return clip.count == 1 && areas.count > 1 ? clip[0].id : nil
    }
    /// "Disc, 1994. Clip art collection for Amiga and IBM PC."
    var facts: String {
        if let r = remote {
            let first = (r.summary ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let s = first.range(of: ". ").map { String(first[..<$0.lowerBound]) + "." } ?? first
            return ["Disc", r.year].compactMap { $0 }.joined(separator: ", ") + "." + (s.isEmpty || s == r.title ? "" : " " + s)
        }
        return (isDisc ? "A disc" : placeWord == "this folder" ? "A folder" : placeWord == "this file" ? "A file" : "Files") + " on this Mac."
    }
    /// What Finder can show of it.
    var ownFile: URL? {
        switch opened {
        case .place(let u)?: u
        case .files(let f)?: f.first
        default: nil
        }
    }
}

/// The top of the card: picture, name, facts.
struct ThingHead<Cover: View>: View {
    @Environment(\.k) private var k
    let title: String, facts: String
    @ViewBuilder let cover: () -> Cover
    var body: some View {
        HStack(spacing: 15 * k) {
            cover().frame(width: 104 * k, height: 104 * k)
            VStack(alignment: .leading, spacing: 5 * k) {
                Text(title).ink(20, bold: true).lineLimit(3).minimumScaleFactor(0.7).textSelection(.enabled)
                Text(facts).ink(15).lineLimit(3).help(facts)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15 * k).padding(.vertical, 13 * k)
        .frame(minHeight: 130 * k)
    }
}

struct DiscCard: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ThingHead(title: lib.discTitle, facts: lib.facts) {
                if let r = lib.remote { NetPicture(file: RemoteFile(url: r.coverURL, size: 0, date: nil)) }
                else if let u = lib.ownFile { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            }
            Rule(width: 3)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11 * k) { onIt }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13 * k)
            }
            .padding(.horizontal, 15 * k)
            VStack(alignment: .leading, spacing: 11 * k) {
                if let r = lib.remote {
                    SolidButton(title: lib.downloading.map { "SAVING IT: \(Int($0 * 100))%" } ?? "SAVE ON THIS MAC") { lib.keepOffline() }.disabled(lib.downloading != nil || lib.isScanning)
                        .help("Downloads the whole disc. It asks first and says how big it is.")
                    WordButton("SEE ON ARCHIVE.ORG") { NSWorkspace.shared.open(r.pageURL) }
                } else if let u = lib.ownFile {
                    WordButton("SHOW IN FINDER") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                }
            }
            .padding(.horizontal, 15 * k).padding(.top, 6 * k).padding(.bottom, 13 * k)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white).inkFrame(3.4)
    }

    /// Every word is a search in here.
    @ViewBuilder private var onIt: some View {
        let words = lib.meaningReady ? lib.wordsOnIt : []
        if lib.isScanning { Text("Reading the list of what is on it.").ink(15) }
        else {
            if !words.isEmpty || !lib.meaningReady && !lib.categoryCounts.isEmpty { Text(lib.isDisc ? "WHAT IS ON IT" : "WHAT IS IN IT").ink(14.5, bold: true) }
            FlowLayout(spacing: 14 * k, line: 7 * k) {
                ForEach(words, id: \.self) { w in
                    let on = lib.similarTo == nil && lib.searchText.lowercased() == w
                    WordButton(w, on: on, size: 17) { lib.similarTo = nil; lib.searchText = on ? "" : w }
                        .padding(.horizontal, on ? -6 * k : 0)      // black around the word, and none of the others move
                }
                if !lib.meaningReady { ForEach(lib.categoryCounts, id: \.0) { c, _ in WordButton(c, on: lib.categories.contains(c), size: 17) { toggle(c, in: &lib.categories) } } }
            }
            if let a = lib.clipArea {
                TickBox(title: "CLIP ART FOLDER ONLY", isOn: Binding(get: { lib.sidebar == .area(a) }, set: { lib.sidebar = $0 ? .area(a) : .all }), size: 14.5).fixedSize().padding(.top, 3 * k)
            }
            if !lib.meaningInstalled { WordButton("TURN ON SEARCH BY MEANING") { lib.offerMeaningInstall() }.disabled(lib.meaningInstall != nil) }
        }
    }
}
