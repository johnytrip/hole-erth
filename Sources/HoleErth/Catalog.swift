import Foundation

/// Reads the plain-text catalogs that BBS-era shareware discs ship with.
enum Catalog {
    /// Parses a FILES.BBS / FILES.ALL style listing: `NAME.ZIP  description`, with indented
    /// continuation lines. Keys are upper-cased file names.
    static func parseFileList(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var last: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "\u{1A}", with: "")
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if let first = line.first, first == " " || first == "\t" {
                if let key = last {
                    let extra = line.trimmingCharacters(in: .whitespaces)
                    result[key, default: ""] += (result[key]!.isEmpty ? "" : " ") + extra
                }
                continue
            }
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard let name = parts.first, name.contains(".") else { last = nil; continue }
            var desc = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            // FILES.ALL adds "size date" columns before the description.
            let cols = desc.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if cols.count == 3, Int(cols[0]) != nil, cols[1].filter({ $0 == "-" }).count == 2 {
                desc = String(cols[2])
            }
            let key = name.uppercased()
            result[key] = desc
            last = key
        }
        return result
    }

    /// Parses an area table such as INFO.TXT ("BUSINESS  Accounting Software ...  24.5  90").
    static func parseAreaTable(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        let re = try! NSRegularExpression(pattern: #"^\s+([A-Z0-9_\-]+)\s{2,}(.+?)\s{2,}[\d.]+\s+\d+\s*$"#)
        for line in text.components(separatedBy: .newlines) {
            let ns = line as NSString
            if let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                result[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
            }
        }
        return result
    }

    static func readText(_ url: URL) -> String? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return decodeDOSText(d)
    }

    /// First meaningful line of a disc ID file, e.g. DR_CDROM.ID.
    static func discTitle(in root: URL) -> String? {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return nil }
        for n in names where n.uppercased().hasSuffix(".ID") {
            if let t = readText(root.appendingPathComponent(n)) {
                let line = t.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
                if let line { return line.components(separatedBy: "  -  ").first ?? line }
            }
        }
        return nil
    }
}

/// Guesses a subject from 8.3 file names like DOGS12.GIF or ELEPHNT3.GIF.
enum SubjectClassifier {
    static let order = ["Dogs", "Cats", "Birds", "Fish & Sea Life", "Horses", "Farm Animals", "Bears",
                        "Primates", "Wild Mammals", "Insects & Bugs", "Reptiles & Amphibians",
                        "Dinosaurs & Fantasy", "Assorted Animals", "Art & Misc."]

    private static let overrides: [String: String] = [
        "PRAIRDOG": "Wild Mammals", "BULLDOG": "Dogs", "CATTLE": "Farm Animals", "HORSECOW": "Farm Animals",
        "DOGFLEA": "Dogs", "BIRDFISH": "Birds", "GIRLAPE": "Primates", "BABYRNDR": "Wild Mammals",
        "BEARCOON": "Bears", "CAMELEPH": "Wild Mammals", "FARMANIM": "Farm Animals", "FARMHOUS": "Farm Animals",
        "GOATDONK": "Farm Animals", "JUDYBIRD": "Insects & Bugs", "SEALION": "Fish & Sea Life",
        "WILDLIFE": "Assorted Animals", "MONKFISH": "Fish & Sea Life", "BAG_CAT": "Cats",
    ]

    /// (subject, prefixes, substrings). Rules are tried in order.
    private static let rules: [(String, [String], [String])] = [
        ("Dinosaurs & Fantasy", ["DINO", "TYRANN", "GODZILLA", "GRIFF", "UNICOR", "BASILISK", "JACKOLPE", "DRAGON"], []),
        ("Insects & Bugs", ["BEE", "WASP", "ANTS", "BUG", "BFLY", "BUT", "B_FLIES", "MOTH", "SPIDER", "SNAIL",
                            "G_HOPPER", "SCARAB", "WHFLY", "WHTGRUB", "BEETLE"], ["BUTRFLY", "BUTTERF"]),
        ("Dogs", ["DOG", "CANIS", "PUPP", "BEAGLE", "BASSET", "BERNARD", "BLOODHND", "BORZOI", "BOXER", "COLLIE",
                  "CHOWCHOW", "GREYHOUN", "AIREDALE", "NORWICH", "POINTER", "POMERAN", "TERRIER", "WOLF",
                  "WOLVES", "CUBWOLF", "FOX"], ["DOG"]),
        ("Cats", ["CAT", "KITT", "TOMCAT", "CHESHIRE", "SIAM", "LION", "TIGER", "CHEETA", "JAGUAR", "LEOPARD",
                  "PANTHER", "BOBCAT", "COOLCAT", "BLACKCAT", "BLAKCAT", "BLKCAT", "SADCAT"], []),
        ("Horses", ["HORSE", "PONY", "STALLION", "DRAYHORS", "BLHORSE", "WARHORSE", "JUMPERS"], ["HORSE"]),
        ("Farm Animals", ["COW", "BULL", "CALF", "PIG", "BABY_PIG", "PORKY", "SHEEP", "LAMB", "RAM", "BILLGOAT",
                          "GOAT", "DONKEY", "CHICK", "PEEPCH", "ROOSTER", "HEN", "DAIRY", "STEER"], []),
        ("Bears", ["BEAR", "BABYBEAR", "BLKBEAR", "BR_CUB", "PANDA", "KOALA", "HAPYBEAR", "SADBEAR", "SKI_BEAR"], ["BEAR"]),
        ("Primates", ["APE", "MONKEY", "CHIMP", "GORILLA", "CMONK"], ["MONKEY"]),
        ("Fish & Sea Life", ["FISH", "SHARK", "WHALE", "DOLPH", "OCTOPUS", "CRAB", "BLUECRAB", "SEAH", "SEAL",
                             "WALRUS", "EEL", "MARLIN", "SHELL", "WHAL"], ["FISH", "SHARK"]),
        ("Birds", ["BIRD", "EAGLE", "EAGL", "USEAGLE", "UNEAGLE", "OWL", "BARNOWL", "FLYNG", "DUCK", "DUX",
                   "A_GOOSE", "GOOSE", "SWAN", "PARROT", "PARAKEET", "PARKEET", "COCKATOO", "PEACOCK", "PELICAN",
                   "PENGUIN", "PUFFIN", "HAWK", "HERON", "EGRET", "CRANE", "STORK", "DOVE", "LOON", "WREN",
                   "BLUEJAY", "WOODPECK", "SEAGULL", "TERNS", "QUAIL", "PHEASANT", "PARTRIDG", "OSTRICH", "EMU",
                   "WATRFOW", "CYGNUS", "TURKEY", "BIGTURKY", "WILDTURK", "SHRBIRDS", "OLDBIRD", "SITNGBRD"], ["BIRD"]),
        ("Reptiles & Amphibians", ["FROG", "TOAD", "HORNTOAD", "SNAKE", "COBRA", "TURTLE", "ALIGATOR", "CROC",
                                   "LEAPFROG", "ANFROG", "BIGFROG", "CHAMEL", "LIZARD"], ["FROG"]),
        ("Assorted Animals", ["ANIMAL", "ANIML", "ANML"], []),
        ("Wild Mammals", ["ELEPH", "ELPHNT", "GIRAFFE", "ZEBRA", "RHINO", "AFRHINO", "HIPPO", "CAMEL", "KANG", "BISON",
                          "BUFFALO", "BUFALLO", "WATERBUF", "DEER", "ELK", "MOOSE", "GAZELLE", "RABBIT", "RABITFUN",
                          "BUNNY", "HOBOBUNN", "HARE", "SQUIR", "SQUARAL", "CHIPM", "RAC", "BEAV", "SKUNK", "MOUSE",
                          "RAT", "GERBIL", "PORCUPIN", "POSSUM", "OTTER", "MINK", "WEASEL", "ARMAD", "ARMD",
                          "AARDVARK", "PLATYPUS", "GRNDHOG", "BAT", "COATI", "WILDBOAR", "ELSTINKO"], []),
        ("Art & Misc.", ["ART", "MISC", "STE", "TAM", "TED", "BOOK", "PAGE", "PROFIL", "ASST", "CGA"], []),
    ]

    static func subject(for name: String) -> String? {
        let base = (name as NSString).deletingPathExtension.uppercased()
        if let o = overrides[base] { return o }
        for (subject, prefixes, subs) in rules {
            if prefixes.contains(where: { base.hasPrefix($0) }) || subs.contains(where: { base.contains($0) }) {
                return subject
            }
        }
        return nil
    }
}
