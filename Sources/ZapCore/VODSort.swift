import Foundation

/// Un film ou une série, vu par les grilles d'affiches.
public protocol VODItem: Identifiable, Sendable where ID == String {
    var title: String { get }
    var rating: Double? { get }
    var date: Date? { get }
}

extension Movie: VODItem {
    public var date: Date? { addedAt }
}

extension Series: VODItem {
    public var date: Date? { updatedAt }
}

public enum VODSort: String, CaseIterable, Sendable {
    case standard, title, recent, rating

    public var label: String {
        switch self {
        case .standard: return "Ordre de la liste"
        case .title: return "De A à Z"
        case .recent: return "Plus récents"
        case .rating: return "Mieux notés"
        }
    }

    /// Ce qui n'a ni date ni note passe à la fin.
    public func sorted<Item: VODItem>(_ items: [Item]) -> [Item] {
        switch self {
        case .standard: return items
        case .title: return items.map { ($0, $0.title.searchKey) }.sorted { $0.1 < $1.1 }.map(\.0)
        case .recent: return items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        case .rating: return items.sorted { ($0.rating ?? -1) > ($1.rating ?? -1) }
        }
    }
}
