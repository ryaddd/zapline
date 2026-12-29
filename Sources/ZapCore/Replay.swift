import Foundation

public enum Replay {
    /// Ce qu'on montre pour une chaîne. Beaucoup de guides oublient les jours passés : on complète alors avec la liste
    /// du serveur, et à défaut avec des tranches d'une heure, pour que ce qui est enregistré reste accessible.
    public static func programmes(guide: Guide, archive: [Programme], channel: Channel, from start: Date, to end: Date, now: Date = Date()) -> [Programme] {
        let known = guide.programmes(for: channel, from: start, to: end)
        guard start < now, channel.catchup != nil else { return known }
        let limit = known.first?.start ?? end
        let kept = archive.filter { $0.end > start && $0.start < end && (known.isEmpty || $0.end <= limit) }.sorted { $0.start < $1.start }
        guard known.isEmpty, kept.isEmpty else { return kept + known }
        let first = (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        return stride(from: first, to: end.timeIntervalSince1970, by: 3600).compactMap { seconds in
            let from = Date(timeIntervalSince1970: seconds), to = from.addingTimeInterval(3600)
            let slot = Programme(title: "De \(hour(from)) à \(hour(to))", start: from, end: to)
            return to <= now && StreamResolver.canReplay(slot, on: channel, now: now) ? slot : nil
        }
    }

    private static func hour(_ date: Date) -> String { "\(Calendar.current.component(.hour, from: date)) h" }
}

/// Émissions trouvées dans tout le guide.
public struct GuideSearch: Sendable {
    public struct Hit: Identifiable, Equatable, Sendable {
        public let channel: Channel
        public let programme: Programme
        public var id: String { "\(channel.id)@\(programme.id)" }

        public init(channel: Channel, programme: Programme) {
            self.channel = channel
            self.programme = programme
        }
    }

    public private(set) var live: [Hit] = []
    public private(set) var upcoming: [Hit] = []
    /// Du plus récent au plus ancien.
    public private(set) var past: [Hit] = []
    public var isEmpty: Bool { live.isEmpty && upcoming.isEmpty && past.isEmpty }

    /// Une émission passée n'est utile que si on peut la revoir. La même chaîne existe souvent en HD et en 4K : une seule ligne.
    public init(_ query: SearchQuery, guide: Guide, channels: [Channel], now: Date = Date(), limit: Int = 60) {
        var hits: [String: Hit] = [:]
        for channel in channels {
            for programme in guide.programmes(for: channel) {
                let canReplay = StreamResolver.canReplay(programme, on: channel, now: now)
                guard programme.end > now || canReplay, query.matches(programme.title) else { continue }
                if let known = hits[programme.id], known.channel.catchup != nil || channel.catchup == nil { continue }
                hits[programme.id] = Hit(channel: channel, programme: programme)
            }
        }
        let sorted = hits.values.sorted { ($0.programme.start, $0.channel.number) < ($1.programme.start, $1.channel.number) }
        live = Array(sorted.filter { $0.programme.isLive(at: now) }.prefix(limit))
        upcoming = Array(sorted.filter { $0.programme.start > now }.prefix(limit))
        past = Array(sorted.reversed().filter { $0.programme.end <= now }.prefix(limit))
    }
}
