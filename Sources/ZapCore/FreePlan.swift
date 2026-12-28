import Foundation

/// Ce que permet la version gratuite.
public enum FreePlan {
    public static let sourceLimit = 1

    public static func canAddSource(existing count: Int, isPremium: Bool) -> Bool {
        isPremium || count < sourceLimit
    }
}

public enum PremiumError: LocalizedError {
    case sourceLimit

    public var errorDescription: String? { "La version gratuite permet une seule liste. Passe à Zapelio Premium pour en ajouter d'autres." }
}
