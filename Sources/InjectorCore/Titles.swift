import Foundation

/// Readable HOME Menu titles from No-Intro names.
public enum Titles {
    /// "Legend of Zelda, The - The Minish Cap (Europe) (En,Fr)" becomes
    /// long "The Legend of Zelda: The Minish Cap", short "The Legend of Zelda";
    /// "Pokemon - Emerald Version (USA, Europe)" becomes "Pokémon Emerald Version" (both).
    public static func fromNoIntro(_ name: String) -> (short: String, long: String) {
        var base = name.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        base = base.trimmingCharacters(in: .whitespaces)
        let parts = base.components(separatedBy: " - ").map { part -> String in
            var text = part.trimmingCharacters(in: .whitespaces)
            for article in ["The", "A", "An"] where text.hasSuffix(", \(article)") {
                text = article + " " + text.dropLast(article.count + 2)
            }
            return text.replacingOccurrences(of: #"\bPokemon\b"#, with: "Pokémon", options: .regularExpression)
        }.filter { !$0.isEmpty }
        guard let first = parts.first else { return (name, name) }
        // Franchise names written as a prefix read better without a colon.
        let joinWithSpace = ["Pokémon", "Mega Man", "Kirby", "Mario"].contains(first)
        let long = parts.joined(separator: joinWithSpace ? " " : ": ")
        let short = long.count <= 32 || parts.count == 1 ? long : first
        return (short.precomposedStringWithCanonicalMapping, long.precomposedStringWithCanonicalMapping)
    }
}
