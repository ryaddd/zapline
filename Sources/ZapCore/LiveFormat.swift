import Foundation

/// L'iPhone ne garde une petite fenêtre hors de l'app qu'avec son propre lecteur, qui veut du HLS (`.m3u8`).
/// Les serveurs Xtream proposent presque toujours la même chaîne en `.ts` et en `.m3u8`.
public enum LiveFormat {
    /// L'adresse HLS de cette chaîne, si on peut la connaître : `[/live]/compte/passe/123[.ts]`.
    public static func hls(for url: URL) -> URL? {
        let kind = url.pathExtension.lowercased()
        if kind == "m3u8" { return url }
        guard ["", "ts"].contains(kind), url.query == nil, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // Le chemin reste encodé : un mot de passe peut contenir des caractères spéciaux.
        var parts = components.percentEncodedPath.split(separator: "/").map(String.init)
        if parts.count == 4, parts[0] == "live" { parts.removeFirst() }
        guard parts.count == 3 else { return nil }
        let id = kind.isEmpty ? parts[2] : String(parts[2].dropLast(3))
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        components.percentEncodedPath = "/live/\(parts[0])/\(parts[1])/\(id).m3u8"
        return components.url
    }
}

/// Retient où le HLS ne marche pas, pour ne pas ralentir chaque changement de chaîne.
public struct LiveHistory: Sendable {
    private var badChannels: Set<String> = []
    private var goodSources: Set<UUID> = []
    private var failures: [UUID: Int] = [:]

    public init() {}

    public func triesHLS(channel: String, source: UUID) -> Bool {
        !badChannels.contains(channel) && (goodSources.contains(source) || failures[source, default: 0] < 3)
    }

    public mutating func worked(source: UUID) { goodSources.insert(source) }

    /// Le HLS a échoué, alors que la chaîne marche autrement.
    public mutating func failed(channel: String, source: UUID) {
        guard badChannels.insert(channel).inserted else { return }
        failures[source, default: 0] += 1
    }
}
