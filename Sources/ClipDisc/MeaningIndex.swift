import Foundation
import CryptoKit
import Accelerate
import NaturalLanguage

// MARK: - Words the app can read off a picture

enum MeaningVocabulary {
    /// Things a picture can show.
    static let shows: [String] = """
    cat, kitten, dog, puppy, horse, pony, cow, bull, pig, sheep, goat, chicken, rooster, chick, duck, goose, turkey, rabbit, mouse, rat, \
    squirrel, fox, wolf, bear, teddy bear, panda, koala, lion, tiger, leopard, elephant, giraffe, zebra, hippo, rhino, camel, kangaroo, \
    monkey, gorilla, deer, moose, raccoon, skunk, hedgehog, bat, owl, eagle, parrot, penguin, flamingo, swan, peacock, crow, pigeon, \
    songbird, hummingbird, seagull, ostrich, stork, fish, goldfish, shark, whale, dolphin, octopus, crab, lobster, jellyfish, starfish, \
    seahorse, turtle, frog, snake, lizard, crocodile, dinosaur, dragon, unicorn, butterfly, bee, ant, spider, spider web, ladybug, beetle, \
    fly, mosquito, snail, worm, dragonfly, grasshopper, scorpion, \
    man, woman, boy, girl, baby, children, old man, old woman, couple, family, crowd, face, eye, eyes, hand, hands, foot, legs, \
    skeleton, skull, brain, lips, nose, ear, beard, mustache, hair, \
    bride, groom, king, queen, prince, princess, knight, pirate, cowboy, soldier, policeman, firefighter, doctor, nurse, chef, waiter, \
    farmer, teacher, student, scientist, astronaut, businessman, secretary, clown, magician, witch, wizard, ghost, vampire, mummy, \
    zombie, monster, alien, robot, angel, devil, santa claus, elf, snowman, mermaid, fairy, superhero, ninja, viking, caveman, \
    dancer, ballerina, musician, singer, rock star, athlete, runner, swimmer, golfer, skier, surfer, boxer, football player, \
    baseball player, basketball player, tennis player, cyclist, nun, priest, judge, mailman, artist, painter, photographer, mechanic, \
    construction worker, sailor, pilot, detective, spy, thief, prisoner, hippie, nerd, cheerleader, cartoon character, \
    house, castle, church, skyscraper, city, bridge, tower, lighthouse, barn, windmill, tent, igloo, pyramid, temple, factory, school, \
    hospital, shop, restaurant, door, window, fence, chair, table, bed, sofa, lamp, candle, clock, alarm clock, watch, hourglass, \
    calendar, telephone, mobile phone, computer, monitor, keyboard, floppy disk, television, radio, camera, film reel, microphone, \
    headphones, record player, guitar, piano, violin, trumpet, drum, saxophone, music notes, book, newspaper, letter, envelope, \
    postage stamp, pen, pencil, paintbrush, palette, scissors, ruler, paper clip, glasses, sunglasses, umbrella, hat, top hat, crown, \
    shoe, boot, high heels, dress, shirt, necktie, suit, glove, bag, suitcase, briefcase, wallet, money, coins, banknotes, dollar sign, \
    credit card, piggy bank, safe, treasure chest, key, lock, padlock, chain, rope, ladder, hammer, saw, wrench, screwdriver, axe, \
    shovel, bucket, broom, light bulb, battery, magnet, gears, machine, rocket, satellite, telescope, microscope, test tube, globe, map, \
    compass, flag, trophy, medal, ribbon, gift, balloons, party hat, cake, birthday cake, fireworks, confetti, candy, lollipop, \
    ice cream, cupcake, cookie, chocolate, donut, pizza, hamburger, hot dog, sandwich, french fries, bread, cheese, egg, sausage, \
    steak, soup, salad, spaghetti, sushi, apple, banana, orange, lemon, grapes, strawberry, cherries, pear, pineapple, watermelon, \
    carrot, tomato, potato, corn, chili pepper, mushroom, onion, pumpkin, coffee, tea, cup, mug, bottle, wine, beer, cocktail, milk, \
    teapot, plate, fork, knife, spoon, cooking pot, frying pan, stove, refrigerator, bathtub, toilet, toothbrush, soap, mirror, comb, \
    perfume, lipstick, jewelry, ring, diamond, necklace, toy, doll, ball, kite, dice, playing cards, chess, puzzle, joystick, \
    car, sports car, vintage car, truck, bus, taxi, police car, fire truck, ambulance, tractor, motorcycle, bicycle, scooter, train, \
    steam locomotive, airplane, jet, helicopter, hot air balloon, zeppelin, ship, sailboat, boat, submarine, canoe, anchor, spaceship, \
    flying saucer, skateboard, roller skates, wheelchair, traffic light, road sign, stop sign, \
    sword, gun, cannon, bomb, dynamite, bow and arrow, shield, tank, missile, \
    tree, palm tree, christmas tree, flower, rose, tulip, sunflower, daisy, leaf, leaves, grass, cactus, forest, mountain, volcano, \
    island, beach, desert, ocean, waves, river, lake, waterfall, sun, moon, star, stars, planet, earth, cloud, rain, snow, snowflake, \
    lightning, storm, tornado, rainbow, fire, flames, water, ice, rock, sky, sunset, garden, field, farm, \
    heart, arrow, check mark, cross, question mark, exclamation mark, peace sign, yin yang, skull and crossbones, smiley face, \
    thumbs up, handshake, fist, pointing finger, cupid, wedding rings, horseshoe, four leaf clover, crystal ball, magic wand, cauldron, \
    jack-o-lantern, easter egg, christmas ornament, bell, menorah, praying hands, dove, olive branch, sign, banner, frame, border, \
    ornament, pattern, logo, badge, label, letters, alphabet, numbers, text, \
    classroom, office, party, wedding, christmas, halloween, easter, thanksgiving, valentine's day, birthday, vacation, soccer, \
    american football, baseball, basketball, golf, tennis, hockey, boxing, skiing, fishing, camping, cooking, shopping, dancing, \
    reading, writing, sleeping, eating, drinking, working, fighting, running, flying, swimming, driving, travel, concert
    """.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

    /// Ideas a picture can stand for — where double meanings and slogans come from.
    static let ideas: [String] = """
    love, romance, friendship, family, loneliness, sadness, happiness, joy, fun, humor, absurdity, anger, fear, danger, warning, \
    surprise, confusion, stress, calm, peace, boredom, curiosity, excitement, celebration, success, victory, failure, defeat, \
    competition, ambition, power, strength, weakness, leadership, authority, control, freedom, escape, trap, rebellion, protest, \
    revolution, war, violence, conflict, justice, crime, guilt, innocence, honesty, lies, deception, secret, mystery, privacy, \
    security, safety, protection, risk, luck, chance, gambling, fate, time, deadline, waiting, speed, hurry, patience, progress, \
    growth, change, decay, death, life, birth, youth, old age, memory, nostalgia, the past, the future, tradition, technology, \
    science, knowledge, wisdom, education, idea, creativity, inspiration, imagination, dream, fantasy, magic, illusion, truth, \
    faith, hope, despair, temptation, desire, greed, wealth, poverty, money, business, work, career, laziness, rest, health, \
    sickness, medicine, beauty, vanity, fame, advertising, consumerism, luxury, comfort, home, travel, adventure, exploration, \
    discovery, journey, communication, gossip, news, politics, nature, environment, pollution, energy, hunger, abundance, \
    holiday, childhood, play, teamwork, independence, balance, harmony, chaos, order, routine, choice, decision, opportunity, \
    obstacle, problem, solution, help, kindness, generosity, gratitude, heroism, evil, goodness, law, bureaucracy, status, pride, \
    shame, jealousy, revenge, forgiveness, mischief, silliness, cuteness, horror, elegance, simplicity, noise, silence, music, \
    light, darkness, night, summer, winter, spring, autumn, heat, cold, weather, party, addiction, fitness, speed of life, \
    dreams, wishes, goals, attention, listening, watching, hiding, searching, growing up, going home, falling, flying high
    """.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

    /// Subjects close enough to count as "the same thing" when looking for other things.
    static let kin: [String: [String]] = {
        let groups: [[String]] = [["cat", "kitten"], ["dog", "puppy"], ["horse", "pony"], ["cow", "bull"], ["chicken", "rooster", "chick"],
                                  ["bear", "teddy bear"], ["fish", "goldfish"], ["man", "old man", "boy", "businessman"],
                                  ["woman", "old woman", "girl"], ["baby", "children"], ["star", "stars"], ["leaf", "leaves"],
                                  ["eye", "eyes"], ["hand", "hands"], ["car", "sports car", "vintage car", "taxi", "police car"],
                                  ["airplane", "jet"], ["boat", "ship", "sailboat"], ["money", "coins", "banknotes", "dollar sign"],
                                  ["computer", "monitor", "keyboard"], ["clock", "alarm clock", "watch"], ["flower", "rose", "tulip", "daisy", "sunflower"]]
        var m: [String: [String]] = [:]
        for g in groups { for w in g { m[w] = g } }
        return m
    }()

    /// What stands against what. Read both ways; the first that fits counts. Every word is from the two lists above.
    static let opposites: [String: [String]] = {
        let pairs = """
        cat-dog, kitten-puppy, mouse-elephant, rat-cat, rabbit-turtle, rabbit-wolf, fox-chicken, wolf-sheep, bear-bee, lion-mouse, tiger-rabbit, elephant-ant, giraffe-hippo, \
        horse-snail, pony-truck, cow-lion, bull-butterfly, pig-swan, goat-wolf, chicken-eagle, rooster-owl, chick-eagle, duck-shark, goose-fox, turkey-peacock, squirrel-elephant, \
        teddy bear-monster, panda-tiger, koala-kangaroo, leopard-turtle, zebra-lion, hippo-ballerina, rhino-butterfly, camel-penguin, monkey-professor, monkey-scientist, gorilla-ballerina, \
        deer-tiger, moose-mouse, raccoon-policeman, skunk-perfume, hedgehog-balloons, bat-songbird, owl-rooster, eagle-worm, parrot-fish, penguin-camel, flamingo-crow, swan-pig, \
        peacock-pigeon, crow-dove, pigeon-eagle, songbird-cat, hummingbird-elephant, seagull-camel, ostrich-eagle, stork-skeleton, fish-songbird, goldfish-shark, shark-goldfish, \
        whale-ant, dolphin-shark, octopus-snake, crab-songbird, lobster-chick, jellyfish-rock, starfish-star, seahorse-horse, turtle-rabbit, frog-prince, snake-dove, lizard-dragon, \
        crocodile-duck, dinosaur-robot, dragon-knight, unicorn-pig, butterfly-tank, bee-bear, ant-elephant, spider-butterfly, spider web-broom, ladybug-spider, beetle-butterfly, \
        fly-swan, mosquito-elephant, snail-horse, worm-eagle, dragonfly-helicopter, grasshopper-ant, scorpion-dove, \
        man-woman, boy-girl, baby-old man, children-old woman, old man-baby, old woman-baby, couple-skeleton, family-prisoner, crowd-desert, face-skull, eye-lips, eyes-lips, hand-foot, hands-foot, \
        legs-hands, skeleton-baby, skull-baby, brain-heart, lips-ear, nose-ear, ear-lips, beard-baby, mustache-baby, hair-skull, \
        bride-nun, groom-prisoner, king-clown, queen-witch, prince-frog, princess-witch, knight-dragon, pirate-sailor, cowboy-astronaut, soldier-dove, policeman-thief, firefighter-flames, \
        doctor-skeleton, nurse-soldier, chef-frying pan, waiter-king, farmer-businessman, teacher-student, student-teacher, scientist-wizard, astronaut-caveman, businessman-hippie, secretary-pirate, \
        clown-judge, magician-scientist, witch-fairy, wizard-scientist, ghost-baby, vampire-sun, mummy-baby, zombie-doctor, monster-teddy bear, alien-farmer, robot-heart, angel-devil, \
        santa claus-beach, elf-superhero, snowman-sun, mermaid-desert, fairy-monster, superhero-nerd, ninja-clown, viking-angel, caveman-robot, dancer-skeleton, ballerina-gorilla, \
        musician-ear, singer-fish, rock star-nun, athlete-sofa, runner-snail, swimmer-desert, golfer-boxer, skier-surfer, surfer-skier, boxer-ballerina, cyclist-truck, nun-dancer, \
        priest-devil, judge-thief, mailman-dog, artist-businessman, painter-photographer, photographer-painter, mechanic-ballerina, sailor-camel, pilot-submarine, detective-thief, spy-clown, \
        thief-policeman, prisoner-songbird, hippie-soldier, nerd-football player, cheerleader-judge, \
        house-tent, castle-tent, church-devil, skyscraper-igloo, city-forest, bridge-river, tower-worm, lighthouse-submarine, barn-skyscraper, windmill-factory, tent-castle, igloo-volcano, \
        pyramid-skyscraper, temple-factory, factory-garden, school-vacation, hospital-party, shop-forest, restaurant-camping, door-fence, window-fence, fence-door, chair-running, table-forest, \
        bed-alarm clock, sofa-runner, lamp-moon, candle-light bulb, clock-beach, alarm clock-bed, watch-beach, hourglass-baby, calendar-beach, telephone-letter, mobile phone-letter, computer-typewriter, \
        computer-pencil, monitor-book, keyboard-pen, floppy disk-book, television-book, radio-book, camera-paintbrush, film reel-book, microphone-ear, headphones-megaphone, headphones-crowd, record player-computer, \
        guitar-violin, piano-drum, violin-drum, trumpet-sleeping, drum-violin, saxophone-sleeping, music notes-sleeping, book-television, newspaper-television, letter-telephone, envelope-computer, \
        pen-computer, pencil-computer, paintbrush-camera, scissors-ribbon, glasses-bat, sunglasses-moon, umbrella-sun, top hat-shovel, crown-chain, shoe-foot, boot-high heels, high heels-boot, \
        dress-suit, suit-dress, necktie-beach, suitcase-house, briefcase-surfer, wallet-flower, money-heart, coins-flower, banknotes-flower, dollar sign-heart, credit card-piggy bank, piggy bank-credit card, \
        safe-window, treasure chest-bucket, key-lock, lock-key, padlock-key, chain-songbird, rope-scissors, ladder-worm, hammer-flower, saw-tree, axe-tree, shovel-ladder, broom-spider web, \
        light bulb-candle, battery-candle, gears-flower, machine-flower, rocket-submarine, satellite-worm, telescope-microscope, microscope-telescope, globe-moon, trophy-skull, gift-bomb, balloons-anchor, \
        cake-carrot, birthday cake-skull, candy-lemon, lollipop-toothbrush, ice cream-flames, chocolate-salad, donut-apple, pizza-salad, hamburger-salad, hot dog-salad, french fries-carrot, steak-salad, \
        salad-hamburger, apple-donut, lemon-candy, chili pepper-ice, onion-smiley face, coffee-bed, tea-beer, wine-water, beer-milk, cocktail-milk, milk-wine, fork-knife, knife-spoon, stove-refrigerator, \
        refrigerator-stove, bathtub-desert, toilet-crown, soap-pig, mirror-ghost, perfume-skunk, lipstick-mustache, jewelry-rock, ring-chain, diamond-rock, doll-soldier, ball-dice, chess-boxing, \
        car-bicycle, sports car-snail, vintage car-spaceship, truck-bicycle, bus-bicycle, taxi-horse, police car-thief, ambulance-skeleton, tractor-sports car, motorcycle-wheelchair, bicycle-car, scooter-truck, \
        train-airplane, steam locomotive-rocket, airplane-submarine, jet-snail, helicopter-submarine, hot air balloon-anchor, ship-camel, sailboat-desert, boat-car, submarine-airplane, canoe-ship, anchor-balloons, \
        spaceship-horse, skateboard-wheelchair, wheelchair-runner, stop sign-arrow, sword-flower, gun-flower, cannon-dove, bomb-gift, dynamite-flower, bow and arrow-shield, shield-sword, tank-butterfly, missile-dove, \
        tree-skyscraper, palm tree-snow, christmas tree-palm tree, flower-gun, rose-cactus, leaf-snowflake, leaves-snow, grass-desert, cactus-water, forest-city, mountain-beach, volcano-ice, island-city, beach-mountain, \
        desert-ocean, ocean-desert, waves-mountain, river-desert, lake-desert, waterfall-desert, sun-moon, moon-sun, star-sun, stars-sun, cloud-sun, rain-sun, snow-beach, snowflake-flames, lightning-rainbow, \
        storm-rainbow, tornado-flower, rainbow-storm, fire-water, flames-ice, water-fire, ice-fire, rock-feather, rock-balloons, sunset-rooster, garden-factory, field-city, farm-city, \
        heart-skull, check mark-cross, cross-check mark, question mark-exclamation mark, exclamation mark-question mark, peace sign-bomb, skull and crossbones-smiley face, smiley face-skull, thumbs up-fist, \
        handshake-fist, fist-handshake, cupid-devil, wedding rings-scissors, horseshoe-bat, four leaf clover-skull, crystal ball-computer, magic wand-hammer, cauldron-cake, jack-o-lantern-easter egg, \
        easter egg-jack-o-lantern, christmas ornament-jack-o-lantern, bell-sleeping, praying hands-fist, dove-tank, olive branch-sword, letters-numbers, numbers-letters, \
        classroom-vacation, office-beach, party-office, wedding-fighting, christmas-halloween, halloween-christmas, valentine's day-halloween, birthday-skeleton, vacation-office, boxing-handshake, \
        skiing-swimming, fishing-hunting, fishing-shopping, camping-office, cooking-restaurant, shopping-fishing, dancing-sleeping, reading-television, writing-computer, sleeping-running, eating-skeleton, \
        working-sleeping, fighting-handshake, running-sleeping, flying-falling, swimming-desert, driving-bicycle, concert-sleeping, \
        love-loneliness, romance-loneliness, friendship-conflict, loneliness-friendship, sadness-happiness, happiness-sadness, joy-sadness, fun-boredom, humor-sadness, absurdity-order, anger-calm, fear-heroism, \
        danger-safety, warning-calm, surprise-routine, confusion-order, stress-calm, calm-chaos, peace-war, boredom-excitement, curiosity-boredom, excitement-boredom, celebration-sadness, success-failure, victory-defeat, \
        failure-success, defeat-victory, competition-teamwork, ambition-laziness, power-weakness, strength-weakness, weakness-strength, leadership-chaos, authority-rebellion, control-chaos, freedom-trap, escape-trap, \
        trap-freedom, rebellion-authority, protest-silence, revolution-tradition, war-peace, violence-kindness, conflict-harmony, justice-crime, crime-justice, guilt-innocence, innocence-guilt, honesty-lies, lies-truth, \
        deception-honesty, secret-news, mystery-knowledge, privacy-fame, security-danger, safety-danger, protection-danger, risk-safety, luck-despair, chance-control, fate-choice, time-beach, deadline-patience, \
        waiting-hurry, speed-patience, hurry-patience, patience-hurry, progress-tradition, growth-decay, change-routine, decay-growth, death-life, life-death, birth-death, youth-old age, old age-youth, memory-the future, \
        nostalgia-the future, the past-the future, the future-the past, tradition-revolution, technology-nature, science-magic, knowledge-confusion, wisdom-silliness, education-silliness, idea-confusion, creativity-routine, \
        inspiration-boredom, imagination-bureaucracy, dream-work, fantasy-science, magic-science, illusion-truth, truth-lies, faith-despair, hope-despair, despair-hope, temptation-patience, greed-generosity, wealth-poverty, \
        poverty-wealth, money-love, business-play, work-holiday, career-holiday, laziness-work, rest-work, health-sickness, sickness-health, medicine-sickness, beauty-horror, vanity-simplicity, fame-privacy, \
        advertising-silence, consumerism-nature, luxury-poverty, comfort-danger, home-travel, travel-home, adventure-routine, exploration-home, journey-home, communication-silence, gossip-silence, news-secret, \
        politics-play, nature-technology, environment-pollution, pollution-nature, energy-rest, hunger-abundance, abundance-hunger, holiday-work, childhood-old age, play-work, teamwork-loneliness, independence-teamwork, \
        balance-chaos, harmony-conflict, chaos-order, order-chaos, routine-adventure, opportunity-obstacle, obstacle-opportunity, problem-solution, solution-problem, help-violence, kindness-violence, generosity-greed, \
        heroism-fear, evil-goodness, goodness-evil, law-crime, bureaucracy-freedom, pride-shame, shame-pride, jealousy-friendship, revenge-forgiveness, forgiveness-revenge, mischief-goodness, silliness-wisdom, \
        cuteness-horror, horror-cuteness, elegance-silliness, simplicity-chaos, noise-silence, silence-noise, music-silence, light-darkness, darkness-light, night-summer, summer-winter, winter-summer, spring-autumn, \
        autumn-spring, heat-cold, cold-heat, addiction-freedom, fitness-laziness, dreams-work, attention-hiding, listening-noise, watching-hiding, hiding-attention, searching-discovery, growing up-childhood, \
        falling-flying high, flying high-falling
        """
        let all = Set(shows + ideas)
        var m: [String: [String]] = [:]
        for p in pairs.split(separator: ",") {
            // Some words have a dash of their own: the split that gives two known words is the right one.
            let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
            for i in t.indices where t[i] == "-" {
                let a = String(t[..<i]), b = String(t[t.index(after: i)...])
                if all.contains(a), all.contains(b) { m[a, default: []].append(b); break }
            }
        }
        for (a, l) in m { for b in l.prefix(1) where m[b] == nil { m[b] = [a] } }
        return m
    }()

    static var fingerprint: String {
        let raw = (shows + ["|"] + ideas).joined(separator: ",")
        return Insecure.SHA1.hash(data: Data(raw.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Vectors for the vocabulary (computed once, cached)

final class WordSpace: @unchecked Sendable {
    static let shared = WordSpace()
    let shows = MeaningVocabulary.shows
    let ideas = MeaningVocabulary.ideas
    private(set) var showMatrix: [Float] = []      // shows.count × dim
    private(set) var ideaMatrix: [Float] = []      // ideas.count × dim
    private(set) var dim = 0
    private let lock = NSLock()
    private var preparing = false

    var isReady: Bool { lock.lock(); defer { lock.unlock() }; return !showMatrix.isEmpty }

    private var cacheURL: URL { MeaningSetup.directory.appendingPathComponent("words-\(MeaningVocabulary.fingerprint).bin") }

    /// Loads the cached vectors or computes them (about half a minute, once). Call off the main thread.
    func prepare() {
        lock.lock()
        if !showMatrix.isEmpty || preparing { lock.unlock(); return }
        preparing = true
        lock.unlock()
        defer { lock.lock(); preparing = false; lock.unlock() }
        guard let model = MeaningModel.shared else { return }
        let n = shows.count + ideas.count
        if let d = try? Data(contentsOf: cacheURL), d.count == n * model.dim * 4 {
            var all = [Float](repeating: 0, count: n * model.dim)
            all.withUnsafeMutableBytes { _ = d.copyBytes(to: $0) }
            install(all, dim: model.dim)
            return
        }
        guard let vs = model.embed(concepts: shows + ideas), vs.count == n else { return }
        let all = vs.flatMap { $0 }
        all.withUnsafeBufferPointer { try? Data(buffer: $0).write(to: cacheURL, options: .atomic) }
        install(all, dim: model.dim)
    }

    private func install(_ all: [Float], dim: Int) {
        lock.lock()
        self.dim = dim
        showMatrix = Array(all[0..<(shows.count * dim)])
        ideaMatrix = Array(all[(shows.count * dim)...])
        lock.unlock()
    }

    /// Words for a picture: what it shows, and what it could stand for. Probabilities come from a softmax over
    /// each list, the way CLIP classifies. `ideaPrior` (log of how common each idea is on this disc) keeps
    /// ideas that fit almost anything ("illusion") from crowding out the telling ones.
    func readings(_ v: [Float], ideaPrior: [Float]? = nil, shows nShows: Int = 3, ideas nIdeas: Int = 3) -> (shows: [(String, Float)], ideas: [(String, Float)]) {
        guard isReady, v.count == dim else { return ([], []) }
        func probs(_ m: [Float], _ count: Int) -> [Float] {
            var s = [Float](repeating: 0, count: count)
            cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(count), Int32(dim), 1, m, Int32(dim), v, 1, 0, &s, 1)
            return Self.softmax(s, scale: 100)
        }
        let ps = probs(showMatrix, shows.count)
        var shown: [(String, Float)] = []
        for i in ps.indices.sorted(by: { ps[$0] > ps[$1] }).prefix(nShows) where shown.isEmpty || ps[i] >= 0.06 { shown.append((shows[i], ps[i])) }
        var pi = probs(ideaMatrix, ideas.count)
        if let prior = ideaPrior, prior.count == pi.count {
            // Pointwise-mutual-information style: how much more this picture suggests the idea than pictures here usually do.
            let adjusted = pi.indices.map { logf(max(pi[$0], 1e-9)) - Self.priorWeight * prior[$0] }
            let mx = adjusted.max() ?? 0
            let e = adjusted.map { expf($0 - mx) }
            let sum = e.reduce(0, +)
            pi = e.map { $0 / max(sum, 1e-9) }
        }
        var meant: [(String, Float)] = []
        for i in pi.indices.sorted(by: { pi[$0] > pi[$1] }).prefix(nIdeas) where pi[i] >= 0.1 { meant.append((ideas[i], pi[i])) }
        return (shown, meant)
    }
    static let priorWeight: Float = 0.7

    /// Log of the average probability of each idea over these pictures (n × dim rows).
    func ideaPrior(_ m: [Float], count n: Int) -> [Float]? {
        guard isReady, n >= 30 else { return nil }
        let k = ideas.count
        var s = [Float](repeating: 0, count: n * k)
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(k), Int32(dim), 1, m, Int32(dim), ideaMatrix, Int32(dim), 0, &s, Int32(k))
        var mean = [Float](repeating: 0, count: k)
        for r in 0..<n {
            let p = Self.softmax(Array(s[(r * k)..<((r + 1) * k)]), scale: 100)
            for c in 0..<k { mean[c] += p[c] / Float(n) }
        }
        return mean.map { logf(max($0, 1e-9)) }
    }

    /// Index of the most likely subject word for each of many pictures (rows of `m`, n × dim).
    func topShows(_ m: [Float], count n: Int) -> [Int] {
        guard isReady, n > 0 else { return [] }
        let k = shows.count
        var s = [Float](repeating: 0, count: n * k)
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(k), Int32(dim), 1, m, Int32(dim), showMatrix, Int32(dim), 0, &s, Int32(k))
        return (0..<n).map { r in
            var best = 0; var bv = -Float.infinity
            for c in 0..<k where s[r * k + c] > bv { bv = s[r * k + c]; best = c }
            return best
        }
    }

    /// Any word of the two lists.
    func vector(_ word: String) -> [Float]? {
        if let i = shows.firstIndex(of: word), !showMatrix.isEmpty { return Array(showMatrix[(i * dim)..<((i + 1) * dim)]) }
        return ideaVector(word)
    }
    func ideaVector(_ word: String) -> [Float]? {
        guard let i = ideas.firstIndex(of: word) else { return nil }
        return Array(ideaMatrix[(i * dim)..<((i + 1) * dim)])
    }

    static func softmax(_ s: [Float], scale: Float) -> [Float] {
        let m = s.max() ?? 0
        let e = s.map { expf(($0 - m) * scale) }
        let sum = e.reduce(0, +)
        return e.map { $0 / max(sum, 1e-9) }
    }
}

// MARK: - Index of pictures by meaning

/// All picture vectors of a disc in one matrix, for fast scoring.
struct MeaningIndex {
    let ids: [String]
    let index: [String: Int]
    let dim: Int
    let matrix: [Float]                // n × dim, unit rows

    init(vectors: [String: [Float]], ids wanted: [String]) {
        let ok = wanted.filter { vectors[$0] != nil }
        // Pictures that couldn't be decoded have an empty vector: take the length from the first real one.
        let dim = ok.lazy.compactMap { vectors[$0]?.count }.first { $0 > 0 } ?? 0
        let ids = ok.filter { vectors[$0]!.count == dim }
        self.ids = ids; self.dim = dim
        index = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var m = [Float](); m.reserveCapacity(ids.count * dim)
        for id in ids { m.append(contentsOf: vectors[id]!) }
        matrix = m
    }

    var count: Int { ids.count }
    var isEmpty: Bool { ids.isEmpty }

    func vector(_ id: String) -> [Float]? {
        guard let i = index[id] else { return nil }
        return Array(matrix[(i * dim)..<((i + 1) * dim)])
    }

    /// Cosine similarity of every picture with `q`.
    func scores(_ q: [Float]) -> [Float] {
        guard !isEmpty, q.count == dim else { return [] }
        var s = [Float](repeating: 0, count: ids.count)
        cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(ids.count), Int32(dim), 1, matrix, Int32(dim), q, 1, 0, &s, 1)
        return s
    }

    /// Scores turned into "how unusual is this match here": (s − mean) / spread over the whole disc.
    static func zScores(_ s: [Float]) -> [Float] {
        guard s.count > 1 else { return s.map { _ in 0 } }
        var mean: Float = 0, sd: Float = 0
        vDSP_normalize(s, 1, nil, 1, &mean, &sd, vDSP_Length(s.count))
        guard sd > 1e-6 else { return s.map { _ in 0 } }
        return s.map { ($0 - mean) / sd }
    }
}

// MARK: - Understanding what was typed

/// A search split into concepts: the whole phrase, plus its separate things when it names several
/// ("time is money" → time, money), plus comma-separated parts.
struct MeaningQuery: Equatable {
    struct Concept: Equatable { let label: String; let vector: [Float] }
    let text: String
    let concepts: [Concept]          // first one is the whole phrase when there is one
    let words: [String]              // plain words, for matching names, catalog notes and tags

    static func concepts(in text: String) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        let parts = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out: [String] = []
        func add(_ s: String) { let k = s.lowercased(); if !out.contains(where: { $0.lowercased() == k }) { out.append(s) } }
        if parts.count > 1 {
            for p in parts { add(p) }
        } else {
            add(t)
            let nouns = Self.nouns(t)
            if nouns.count >= 2 { for n in nouns.prefix(4) { add(n) } }
        }
        return out
    }

    /// The things a phrase names: "time is money" → time, money; "playful birds" → birds.
    static func nouns(_ text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var out: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, r in
            if tag == .noun { out.append(String(text[r]).lowercased()) }
            return true
        }
        return out
    }

    static let stopWords: Set<String> = ["a", "an", "the", "of", "and", "or", "is", "are", "was", "in", "on", "at", "to", "for", "with",
                                         "by", "from", "it", "its", "this", "that", "be", "as", "vs", "versus"]
}
