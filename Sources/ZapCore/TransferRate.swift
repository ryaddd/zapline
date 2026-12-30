import Foundation

/// Vitesse d'un téléchargement sur les dernières secondes, pour estimer le temps restant sans qu'il saute sans arrêt.
public struct TransferRate: Sendable {
    private var samples: [(date: Date, received: Int64)] = []
    private let window: TimeInterval

    public init(window: TimeInterval = 20) { self.window = window }

    public mutating func add(_ received: Int64, at date: Date = Date()) {
        samples.append((date, received))
        // On garde un point plus vieux que la fenêtre, pour toujours la couvrir en entier.
        while samples.count > 2, date.timeIntervalSince(samples[1].date) >= window { samples.removeFirst() }
    }

    /// Rien pendant les trois premières secondes : la vitesse n'y veut rien dire.
    public var bytesPerSecond: Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let elapsed = last.date.timeIntervalSince(first.date)
        guard elapsed >= 3, last.received > first.received else { return nil }
        return Double(last.received - first.received) / elapsed
    }

    /// Secondes avant la fin, ou rien si la taille n'est pas connue.
    public func remaining(total: Int64) -> TimeInterval? {
        guard let last = samples.last, total >= last.received, total > 0, let speed = bytesPerSecond else { return nil }
        return Double(total - last.received) / speed
    }

    /// « moins d'une minute », « encore 12 min », « encore 1 h 05 ».
    public static func label(_ remaining: TimeInterval) -> String {
        guard remaining >= 60 else { return "moins d'une minute" }
        let minutes = Int((remaining / 60).rounded(.up))
        if minutes < 60 { return "encore \(minutes) min" }
        let rest = minutes % 60
        return "encore \(minutes / 60) h \(rest < 10 ? "0" : "")\(rest)"
    }
}
