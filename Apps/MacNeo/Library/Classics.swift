import Foundation

/// MacNeo's Top 25: what to look out on your shelves. It's a guide, not
/// a shop: each lights up when your own copy of it is in the library.
struct Classic: Identifiable, Hashable {
    let rank: Int
    let title: String
    let year: Int
    let developer: String
    let genre: String
    let blurb: String
    /// What else it's been called: elsewhere, or in lists of games.
    var also: [String] = []
    let hue: Double
    var pad = "a controller"
    var id: Int { rank }

    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber } }
    private static let byName: [String: Classic] = Dictionary(all.flatMap { c in ([c.title] + c.also).map { (plain($0), c) } }, uniquingKeysWith: { a, _ in a })

    /// By a file's name, or by what its ROMs are known as.
    static func matching(title: String, header: String?) -> Classic? {
        byName[plain(title)] ?? header.flatMap { byName[plain($0)] }
    }

    static let all: [Classic] = [
        .init(rank: 1, title: "Metal Slug: Super Vehicle-001", year: 1996, developer: "Nazca", genre: "Run and gun", blurb: "A tank the size of a car, hand-drawn to the last rivet, and enemies who panic. Nobody ever drew explosions like these.", also: ["Metal Slug", "Metal Slug - Super Vehicle-001"], hue: 0.09, pad: "two controllers"),
        .init(rank: 2, title: "Garou: Mark of the Wolves", year: 1999, developer: "SNK", genre: "Fighting", blurb: "A new generation and one old wolf, animated so smoothly it’s hard to believe the year of the hardware. The last word in a long story.", also: ["Garou - Mark of the Wolves", "Mark of the Wolves"], hue: 0.62, pad: "two controllers"),
        .init(rank: 3, title: "The King of Fighters ’98", year: 1998, developer: "SNK", genre: "Fighting", blurb: "Three against three, everybody invited and no story to get in the way. Still played for money, and it’s easy to see why.", also: ["The King of Fighters '98", "The King of Fighters '98 - The Slugfest", "King of Fighters '98, The", "The King of Fighters '98 - The Slugfest / King of Fighters '98 - Dream Match Never Ends", "KOF98"], hue: 0.02, pad: "two controllers"),
        .init(rank: 4, title: "The Last Blade 2", year: 1998, developer: "SNK", genre: "Fighting", blurb: "Swords at the end of the samurai’s age, with falling leaves, quiet music and a parry that wants nerve.", also: ["Last Blade 2, The", "The Last Blade 2 / Bakumatsu Roman - Dai Ni Maku Gekka no Kenshi"], hue: 0.92, pad: "two controllers"),
        .init(rank: 5, title: "Samurai Shodown II", year: 1994, developer: "SNK", genre: "Fighting", blurb: "One good cut can end it. The camera pulls right back, and then in close for the blow: the shrinking sprites at their best.", also: ["Samurai Shodown 2", "Samurai Shodown II / Shin Samurai Spirits - Haohmaru Jigokuhen"], hue: 0.98, pad: "two controllers"),
        .init(rank: 6, title: "Metal Slug X", year: 1999, developer: "SNK", genre: "Run and gun", blurb: "The second one again, but faster, fuller and stranger, with mummies and flying saucers. The one to play with a friend.", also: ["Metal Slug X - Super Vehicle-001"], hue: 0.12, pad: "two controllers"),
        .init(rank: 7, title: "Windjammers", year: 1994, developer: "Data East", genre: "Sport", blurb: "Throw a disc at somebody very hard. It’s table tennis on a beach, takes a minute to learn, and may end friendships.", also: ["Windjammers / Flying Power Disc", "Flying Power Disc"], hue: 0.53, pad: "two controllers"),
        .init(rank: 8, title: "Blazing Star", year: 1998, developer: "Yumekobo", genre: "Shooter", blurb: "A shooter that shouts encouragement at you, in spectacular colour. Hold the button for the big shot.", hue: 0.57),
        .init(rank: 9, title: "Shock Troopers", year: 1997, developer: "Saurus", genre: "Run and gun", blurb: "Eight soldiers, three routes up a mountain, and a roll that makes you untouchable. Seen from above, and never still.", hue: 0.3, pad: "two controllers"),
        .init(rank: 10, title: "Metal Slug 3", year: 2000, developer: "SNK", genre: "Run and gun", blurb: "Zombies, giant crabs, a submarine and a last level as long as most games.", hue: 0.04, pad: "two controllers"),
        .init(rank: 11, title: "Twinkle Star Sprites", year: 1996, developer: "ADK", genre: "Shooter", blurb: "Two shooters side by side, and everything you blow up lands on the other one. A race, a puzzle and a fight.", hue: 0.86, pad: "two controllers"),
        .init(rank: 12, title: "Puzzle Bobble", year: 1994, developer: "Taito", genre: "Puzzle", blurb: "Aim, bounce off the wall, and pop the lot. Bust-A-Move in America, and everybody’s played it somewhere.", also: ["Bust-A-Move", "Puzzle Bobble / Bust-A-Move"], hue: 0.37, pad: "two controllers"),
        .init(rank: 13, title: "Pulstar", year: 1995, developer: "Aicom", genre: "Shooter", blurb: "Slow, solemn, beautiful and merciless: ships and creatures modelled on a computer when that was a wonder.", hue: 0.66),
        .init(rank: 14, title: "Neo Turf Masters", year: 1996, developer: "Nazca", genre: "Sport", blurb: "Golf in the time it takes to drink a coffee. Blue skies, easy jazz, and a little wind from the left.", also: ["Neo Turf Masters / Big Tournament Golf", "Big Tournament Golf"], hue: 0.33, pad: "two controllers, taking turns"),
        .init(rank: 15, title: "Fatal Fury Special", year: 1993, developer: "SNK", genre: "Fighting", blurb: "The whole gang on two planes, dodging into the background, with a sunset that goes down as you fight.", also: ["Fatal Fury Special / Garou Densetsu Special"], hue: 0.06, pad: "two controllers"),
        .init(rank: 16, title: "Real Bout Fatal Fury 2", year: 1998, developer: "SNK", genre: "Fighting", blurb: "The Newcomers: the most polished of the old line, and the fastest on its feet.", also: ["Real Bout Fatal Fury 2 - The Newcomers", "Real Bout Fatal Fury 2 - The Newcomers / Real Bout Garou Densetsu 2 - The Newcomers"], hue: 0.6, pad: "two controllers"),
        .init(rank: 17, title: "Baseball Stars 2", year: 1992, developer: "SNK", genre: "Sport", blurb: "Baseball with the dull parts taken out and the sound turned up. You needn’t know the rules.", hue: 0.28, pad: "two controllers"),
        .init(rank: 18, title: "Magician Lord", year: 1990, developer: "Alpha Denshi", genre: "Action", blurb: "There on the first day: a wizard who turns into dragons, ninjas and worse. Huge, garish and very, very hard.", hue: 0.77),
        .init(rank: 19, title: "Sengoku 3", year: 2001, developer: "Noise Factory", genre: "Beat ’em up", blurb: "Ninjas through the cities of the world, juggling whole gangs in the air. The best walk-and-hit on the machine.", also: ["Sengoku 3 / Sengoku Densho 2001", "Sengoku Densho 2001"], hue: 0.0, pad: "two controllers"),
        .init(rank: 20, title: "Magical Drop III", year: 1997, developer: "Data East", genre: "Puzzle", blurb: "Grab, throw, and match three, at a speed that makes no sense until suddenly it does.", also: ["Magical Drop 3"], hue: 0.82, pad: "two controllers"),
        .init(rank: 21, title: "Waku Waku 7", year: 1996, developer: "Sunsoft", genre: "Fighting", blurb: "A fighting game that’s smiling all the way through, with someone who drives a tank and someone riding a large friendly thing.", hue: 0.14, pad: "two controllers"),
        .init(rank: 22, title: "Viewpoint", year: 1992, developer: "Sammy and Aicom", genre: "Shooter", blurb: "Flying on the slant through a world of chrome, to the best club music in the arcade.", hue: 0.5),
        .init(rank: 23, title: "Top Hunter: Roddy & Cathy", year: 1994, developer: "SNK", genre: "Platform", blurb: "Long-armed bounty hunters with a front path and a back path, and enemies to fling between them.", also: ["Top Hunter - Roddy & Cathy", "Top Hunter"], hue: 0.4, pad: "two controllers"),
        .init(rank: 24, title: "Shock Troopers: 2nd Squad", year: 1998, developer: "Saurus", genre: "Run and gun", blurb: "Bigger soldiers, bigger bangs, and tanks to steal. Loud from the first second to the last.", also: ["Shock Troopers - 2nd Squad"], hue: 0.22, pad: "two controllers"),
        .init(rank: 25, title: "Strikers 1945 Plus", year: 1999, developer: "Psikyo", genre: "Shooter", blurb: "Pick a fighter plane and thread it through the bullets. Short, sharp, and always one more go.", hue: 0.11, pad: "two controllers"),
    ]
}

/// A program that comes with MacNeo.
struct Included: Identifiable {
    let file: String, title: String, detail: String, about: String, hue: Double
    var id: String { file }
    var url: URL? { AppSettings.resource("programs/\(file)") }
    static let all: [Included] = [
        .init(file: "Hello.asm", title: "Hello", detail: "Demo · 68000", about: "Great gold letters going round a ring over a city at dusk, each shrinking into the distance, and a tune with drums from the Z80.", hue: 0.12),
        .init(file: "Lanterns.asm", title: "Lanterns", detail: "Demo · 370 sprites", about: "Paper lanterns by the hundred going up over a lake, which ripples line by line with the raster timer.", hue: 0.05),
        .init(file: "Skylark.asm", title: "Skylark", detail: "Game · One or two players", about: "Fly through the rings and round the storms, on your own or with a friend. In an arcade it wants a coin; the best score’s kept there, or on the memory card.", hue: 0.55),
    ]
}
