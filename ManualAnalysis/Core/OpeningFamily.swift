import Foundation

/// The opening family a game belongs to, the same whichever site named it:
/// "Sicilian Defense: Najdorf Variation" → "Sicilian Defense";
/// "Sicilian Defense Open 2 Nf3 d6" (chess.com) → "Sicilian Defense";
/// "Kings Pawn Game", "King's Pawn Game" and "Kings Pawn" → "King's Pawn";
/// "Caro Kann Defense" and "Caro-Kann Defense" → "Caro-Kann";
/// "Van 't Kruijs Opening" → "Van 't Kruijs".
func openingFamily(_ name: String?) -> String {
    guard var name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return "Unknown opening" }
    if let colon = name.firstIndex(of: ":") { name = String(name[..<colon]).trimmingCharacters(in: .whitespaces) }
    // Normalise site spellings before cutting.
    name = name.replacingOccurrences(of: "’", with: "'")
    let generic: Set<String> = ["defense", "defence", "opening", "game", "gambit", "attack", "system", "variation", "declined", "accepted"]
    var words = name.split(separator: " ").map(String.init)
    // Drop the generic noun that follows the name ("Sicilian Defense Open…" → keep up to it).
    if let i = words.firstIndex(where: { generic.contains($0.lowercased()) }), i > 0 {
        words = Array(words[..<i])
    } else {
        words = Array(words.prefix(2))
    }
    var family = words.joined(separator: " ")
    // Known spellings that differ between sites.
    let canon: [String: String] = [
        "kings pawn": "King's Pawn", "king's pawn": "King's Pawn",
        "queens pawn": "Queen's Pawn", "queen's pawn": "Queen's Pawn",
        "kings indian": "King's Indian", "king's indian": "King's Indian",
        "queens indian": "Queen's Indian", "queen's indian": "Queen's Indian",
        "kings gambit": "King's Gambit", "king's gambit": "King's Gambit",
        "queens gambit": "Queen's Gambit", "queen's gambit": "Queen's Gambit",
        "kings fianchetto": "King's Fianchetto", "king's fianchetto": "King's Fianchetto",
        "caro kann": "Caro-Kann", "caro-kann": "Caro-Kann",
        "alekhines": "Alekhine's", "alekhine's": "Alekhine's",
        "owens": "Owen's", "owen's": "Owen's",
        "bishops": "Bishop's", "bishop's": "Bishop's",
        "van 't": "Van 't Kruijs", "van t": "Van 't Kruijs",
        "petrovs": "Petrov's", "petrov's": "Petrov's", "petroffs": "Petrov's",
    ]
    if let c = canon[family.lowercased()] { family = c }
    return family
}
