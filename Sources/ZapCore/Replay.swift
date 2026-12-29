import Foundation

public enum Replay {
    /// Ce que la grille montre pour une chaîne. Beaucoup de guides oublient les jours passés : on prend alors la liste
    /// du serveur, et à défaut des tranches d'une heure, pour que ce qui est enregistré reste accessible.
    public static func programmes(guide: Guide, archive: [Programme], channel: Channel, from start: Date, to end: Date, now: Date = Date()) -> [Programme] {
        let known = guide.programmes(for: channel, from: start, to: end)
        guard known.isEmpty, start < now, channel.catchup != nil else { return known }
        let kept = archive.filter { $0.end > start && $0.start < end }.sorted { $0.start < $1.start }
        guard kept.isEmpty else { return kept }
        let first = (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        return stride(from: first, to: end.timeIntervalSince1970, by: 3600).compactMap { seconds in
            let from = Date(timeIntervalSince1970: seconds), to = from.addingTimeInterval(3600)
            let slot = Programme(title: "De \(hour(from)) à \(hour(to))", start: from, end: to)
            return to <= now && StreamResolver.canReplay(slot, on: channel, now: now) ? slot : nil
        }
    }

    private static func hour(_ date: Date) -> String { "\(Calendar.current.component(.hour, from: date)) h" }
}
