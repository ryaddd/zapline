import Foundation

/// Texte tapé dans un champ de recherche : tous les mots doivent être présents, sans tenir compte des accents ni des majuscules.
public struct SearchQuery: Equatable, Sendable {
    private let words: [String]
    private let phrase: String

    public init(_ text: String) {
        words = text.searchKey.split(whereSeparator: \.isWhitespace).map(String.init)
        phrase = words.joined(separator: " ")
    }

    public var isEmpty: Bool { words.isEmpty }

    public func matches(_ text: String) -> Bool {
        let key = text.searchKey
        return !isEmpty && words.allSatisfy { key.contains($0) }
    }

    /// Éléments trouvés ; ceux dont le nom commence par le texte cherché passent devant.
    public func filter<Item>(_ items: [Item], by name: (Item) -> String) -> [Item] {
        guard !isEmpty else { return items }
        var starting: [Item] = []
        var others: [Item] = []
        for item in items {
            let key = name(item).searchKey
            guard words.allSatisfy({ key.contains($0) }) else { continue }
            if key.hasPrefix(phrase) { starting.append(item) } else { others.append(item) }
        }
        return starting + others
    }
}
