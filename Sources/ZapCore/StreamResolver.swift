import Foundation

/// Transforme une chaîne ou un film en adresses à essayer, de la meilleure à la solution de repli.
public struct StreamResolver: Sendable {
    public let source: Source
    public let secret: SourceSecret

    public init(source: Source, secret: SourceSecret) {
        self.source = source
        self.secret = secret
    }

    public func urls(for locator: StreamLocator) -> [URL] {
        switch locator {
        case .direct(let url): return [url]
        case .xtreamLive(let id): return [xtream(["live"], "\(id).ts"), xtream(["live"], "\(id).m3u8")].compactMap { $0 }
        case .xtreamMovie(let id, let ext): return [xtream(["movie"], "\(id).\(ext)")].compactMap { $0 }
        case .xtreamEpisode(let id, let ext): return [xtream(["series"], "\(id).\(ext)")].compactMap { $0 }
        }
    }

    /// Le programme peut-il être revu ?
    public static func canReplay(_ programme: Programme, on channel: Channel, now: Date = Date()) -> Bool {
        guard let catchup = channel.catchup, programme.start < now else { return false }
        return programme.start > now.addingTimeInterval(-Double(catchup.days) * 86_400)
    }

    public func replayURL(for channel: Channel, programme: Programme, now: Date = Date()) -> URL? {
        guard let catchup = channel.catchup else { return nil }
        let start = Int(programme.start.timeIntervalSince1970)
        let minutes = Int((programme.duration / 60).rounded(.up))

        switch catchup.mode {
        case .xtream:
            let when = Self.stamp(programme.start, "yyyy-MM-dd:HH-mm", zone: source.serverTimeZone)
            if case .xtreamLive(let id) = channel.locator {
                return xtream(["timeshift"], ["\(minutes)", when, "\(id).ts"])
            }
            // Playlist M3U d'un serveur Xtream : http://serveur/[live/]compte/passe/123.ts
            guard case .direct(let url) = channel.locator else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" && $0 != "live" }
            guard parts.count == 3, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            let id = (parts[2] as NSString).deletingPathExtension
            components.path = "/timeshift/\(parts[0])/\(parts[1])/\(minutes)/\(when)/\(id).ts"
            return components.url

        case .template:
            return catchup.template.flatMap { M3UParser.makeURL(fill($0, programme, now)) }

        case .append:
            guard case .direct(let url) = channel.locator, let template = catchup.template else { return nil }
            return M3UParser.makeURL(url.absoluteString + fill(template, programme, now))

        case .shift:
            guard case .direct(let url) = channel.locator else { return nil }
            let separator = url.query == nil ? "?" : "&"
            return URL(string: url.absoluteString + "\(separator)utc=\(start)&lutc=\(Int(now.timeIntervalSince1970))")

        case .flussonic:
            // .../chaine/index.m3u8 devient .../chaine/index-1700000000-3600.m3u8 ; .../mpegts devient timeshift_abs.
            guard case .direct(let url) = channel.locator,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            let folder = (components.path as NSString).deletingLastPathComponent
            let file = url.lastPathComponent
            if file == "mpegts" {
                components.path = "\(folder)/timeshift_abs-\(start).ts"
            } else {
                let name = (file as NSString).deletingPathExtension
                components.path = "\(folder)/\(name)-\(start)-\(Int(programme.duration)).\(url.pathExtension)"
            }
            return components.url
        }
    }

    /// Précision du départ d'un replay, en secondes : beaucoup de serveurs ne connaissent que la minute.
    public static func replayStep(of catchup: Catchup) -> Double {
        switch catchup.mode {
        case .xtream: return 60
        case .shift, .flussonic: return 1
        case .template, .append:
            let template = catchup.template ?? ""
            return ["{utc}", "{start}", "{offset}", "{S}"].contains { template.contains($0) } ? 1 : 60
        }
    }

    /// Adresse pour reprendre un replay plus loin ou plus près, et l'endroit exact où elle commence. Ces flux n'ont le plus
    /// souvent pas de durée : on ne peut pas s'y déplacer, il faut redemander au serveur un autre départ.
    public func replay(of programme: Programme, on channel: Channel, at target: Double, leaving position: Double = 0, now: Date = Date()) -> (url: URL, start: Double)? {
        guard let catchup = channel.catchup else { return nil }
        let step = Self.replayStep(of: catchup)
        let origin = programme.start.timeIntervalSince1970
        // Rien n'est enregistré au-delà de maintenant.
        let wanted = max(0, min(target, programme.duration - 5, now.timeIntervalSince1970 - origin - 30))
        var start = ((origin + wanted) / step).rounded(.down) * step
        // Avancer doit toujours avancer, même arrondi à la minute.
        if target > position, start - origin <= position, start + step < min(programme.end, now).timeIntervalSince1970 { start += step }
        var rest = programme
        rest.start = Date(timeIntervalSince1970: start)
        return replayURL(for: channel, programme: rest, now: now).map { ($0, max(0, start - origin)) }
    }

    private func xtream(_ prefix: [String], _ last: String) -> URL? { xtream(prefix, [last]) }

    private func xtream(_ prefix: [String], _ rest: [String]) -> URL? {
        guard let username = secret.username, let password = secret.password else { return nil }
        return (prefix + [username, password] + rest).reduce(secret.url) { $0.appendingPathComponent($1) }
    }

    private func fill(_ template: String, _ programme: Programme, _ now: Date) -> String {
        let start = Int(programme.start.timeIntervalSince1970)
        let end = Int(programme.end.timeIntervalSince1970)
        let current = Int(now.timeIntervalSince1970)
        var text = template
        for (name, value) in [("utc", start), ("start", start), ("utcend", end), ("end", end), ("lutc", current),
                              ("now", current), ("timestamp", current), ("duration", end - start), ("offset", current - start)] {
            text = text.replacingOccurrences(of: "${\(name)}", with: "\(value)")
            text = text.replacingOccurrences(of: "{\(name)}", with: "\(value)")
        }
        for (token, format) in [("Y", "yyyy"), ("m", "MM"), ("d", "dd"), ("H", "HH"), ("M", "mm"), ("S", "ss")] {
            text = text.replacingOccurrences(of: "{\(token)}", with: Self.stamp(programme.start, format, zone: "UTC"))
        }
        return text
    }

    static func stamp(_ date: Date, _ format: String, zone: String?) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone.flatMap { TimeZone(identifier: $0) } ?? TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

/// Reconnaît ce que l'utilisateur a collé : lien de playlist, ou lien `get.php` qui cache un compte Xtream.
public enum SourceDetector {
    public static func detect(_ text: String) -> (kind: Source.Kind, secret: SourceSecret)? {
        guard let url = normalize(text) else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func query(_ name: String) -> String? {
            components?.queryItems?.first { $0.name.lowercased() == name }?.value.nonEmpty
        }
        if ["get.php", "player_api.php", "xmltv.php"].contains(url.lastPathComponent),
           let username = query("username"), let password = query("password"),
           let server = server(from: url.absoluteString) {
            return (.xtream, SourceSecret(url: server, username: username, password: password))
        }
        return (.m3u, SourceSecret(url: url))
    }

    /// Garde seulement `http://serveur:port` et un éventuel sous-dossier.
    public static func server(from text: String) -> URL? {
        guard let url = normalize(text), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.query = nil
        components.fragment = nil
        if components.path.hasSuffix(".php") {
            components.path = (components.path as NSString).deletingLastPathComponent
        }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }

    private static func normalize(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard let url = M3UParser.makeURL(text), let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}
