import Foundation

public enum M3UParser {
    public enum ParseError: LocalizedError {
        case notAPlaylist
        public var errorDescription: String? {
            "Ce lien ne renvoie pas une playlist M3U. Vérifie l'adresse, ou que ton abonnement est toujours actif."
        }
    }

    private struct Entry {
        var name = ""
        var attributes: [String: String] = [:]
        var group: String?
        var userAgent: String?
        var referrer: String?
    }

    public static func parse(_ text: String, sourceID: UUID) throws -> Catalog {
        var catalog = Catalog()
        var header: [String: String] = [:]
        var pending: Entry?
        var usedIDs: [String: Int] = [:]
        var seriesIndex: [String: Int] = [:]
        var sawMarker = false

        func uniqueID(_ base: String) -> String {
            let count = (usedIDs[base] ?? 0) + 1
            usedIDs[base] = count
            return "\(sourceID.uuidString)/\(base)" + (count > 1 ? "#\(count)" : "")
        }

        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            guard !line.isEmpty else { return }

            if line.hasPrefix("#EXTM3U") {
                sawMarker = true
                header = parseInfo(String(line.dropFirst(7))).attributes
            } else if line.hasPrefix("#EXTINF:") {
                sawMarker = true
                let info = parseInfo(String(line.dropFirst(8)))
                pending = Entry(name: info.title, attributes: info.attributes)
            } else if line.hasPrefix("#EXTGRP:") {
                pending?.group = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("#EXTVLCOPT:") {
                let option = line.dropFirst(11)
                if option.hasPrefix("http-user-agent=") {
                    pending?.userAgent = String(option.dropFirst(16))
                } else if option.hasPrefix("http-referrer=") {
                    pending?.referrer = String(option.dropFirst(14))
                }
            } else if !line.hasPrefix("#"), let entry = pending {
                pending = nil
                guard let url = makeURL(line) else { return }
                add(entry, url: url)
            }
        }

        func add(_ entry: Entry, url: URL) {
            let attributes = entry.attributes
            let tvgName = attributes["tvg-name"].nonEmpty
            let name = entry.name.nonEmpty ?? tvgName ?? url.lastPathComponent
            let group = attributes["group-title"].nonEmpty ?? entry.group.nonEmpty ?? "Sans catégorie"
            let logo = attributes["tvg-logo"].nonEmpty.flatMap(makeURL)

            switch classify(url) {
            case .live:
                let epgID = attributes["tvg-id"].nonEmpty
                catalog.channels.append(Channel(
                    id: uniqueID("live/\(epgID ?? "")/\(name)"),
                    sourceID: sourceID,
                    number: attributes["tvg-chno"].flatMap { Int($0) } ?? catalog.channels.count + 1,
                    name: name, logo: logo, group: group, epgID: epgID,
                    locator: .direct(url),
                    catchup: catchup(from: attributes, header: header),
                    userAgent: entry.userAgent ?? attributes["user-agent"].nonEmpty,
                    referrer: entry.referrer))
            case .movie, .episode:
                if let parsed = splitEpisode(name) {
                    let key = "\(group)/\(parsed.series)".searchKey
                    let episode = Episode(id: uniqueID("episode/\(name)"), season: parsed.season,
                                          number: parsed.episode, title: parsed.title, locator: .direct(url))
                    if let index = seriesIndex[key] {
                        catalog.series[index].episodes.append(episode)
                    } else {
                        seriesIndex[key] = catalog.series.count
                        catalog.series.append(Series(id: uniqueID("series/\(key)"), sourceID: sourceID,
                                                     title: parsed.series, poster: logo, group: group,
                                                     episodes: [episode]))
                    }
                } else {
                    catalog.movies.append(Movie(id: uniqueID("movie/\(name)"), sourceID: sourceID, title: name,
                                                poster: logo, group: group, locator: .direct(url)))
                }
            }
        }

        guard sawMarker else { throw ParseError.notAPlaylist }
        let guide = header["url-tvg"].nonEmpty ?? header["x-tvg-url"].nonEmpty ?? ""
        catalog.epgURLs = guide.split(separator: ",").compactMap { makeURL($0.trimmingCharacters(in: .whitespaces)) }
        return catalog
    }

    // MARK: - Détails

    enum MediaKind { case live, movie, episode }

    static func classify(_ url: URL) -> MediaKind {
        let path = url.path.lowercased()
        if path.contains("/series/") { return .episode }
        if path.contains("/movie/") { return .movie }
        return ["mp4", "mkv", "avi", "mov", "m4v", "wmv"].contains(url.pathExtension.lowercased()) ? .movie : .live
    }

    /// Sépare `-1 tvg-id="x" group-title="A, B",Nom` en attributs et titre. Une virgule entre guillemets ne coupe pas.
    static func parseInfo(_ text: String) -> (attributes: [String: String], title: String) {
        var attributes: [String: String] = [:]
        let characters = Array(text)
        var index = 0
        var token = ""

        while index < characters.count {
            let character = characters[index]
            if character == "," {
                return (attributes, String(characters[(index + 1)...]).trimmingCharacters(in: .whitespaces))
            } else if character == "=", index + 1 < characters.count, characters[index + 1] == "\"" {
                var value = ""
                index += 2
                while index < characters.count, characters[index] != "\"" {
                    value.append(characters[index])
                    index += 1
                }
                attributes[token.lowercased()] = value.trimmingCharacters(in: .whitespaces)
                token = ""
            } else if character == " " || character == "\t" {
                token = ""
            } else {
                token.append(character)
            }
            index += 1
        }
        return (attributes, "")
    }

    static func catchup(from attributes: [String: String], header: [String: String]) -> Catchup? {
        guard let kind = (attributes["catchup"].nonEmpty ?? attributes["catchup-type"].nonEmpty
                          ?? header["catchup"].nonEmpty)?.lowercased() else {
            // Ancienne notation : tvg-rec="7" ou timeshift="7".
            if let days = (attributes["tvg-rec"] ?? attributes["timeshift"]).flatMap({ Int($0) }), days > 0 {
                return Catchup(mode: .shift, days: days)
            }
            return nil
        }
        let days = (attributes["catchup-days"].nonEmpty ?? attributes["tvg-rec"].nonEmpty
                    ?? header["catchup-days"].nonEmpty).flatMap { Int($0) } ?? 7
        let template = attributes["catchup-source"].nonEmpty ?? header["catchup-source"].nonEmpty
        guard days > 0 else { return nil }
        switch kind {
        case "default": return template.map { Catchup(mode: .template, template: $0, days: days) }
        case "append": return template.map { Catchup(mode: .append, template: $0, days: days) }
        case "shift", "timeshift": return Catchup(mode: .shift, days: days)
        case "flussonic", "flussonic-hls", "flussonic-ts", "fs": return Catchup(mode: .flussonic, days: days)
        case "xc", "xtream": return Catchup(mode: .xtream, days: days)
        default: return nil
        }
    }

    private static let episodePattern = try! NSRegularExpression(
        pattern: #"^(.*?)[\s\-._]*[Ss](\d{1,2})[\s._]*[Ee](\d{1,4})[\s\-._:]*(.*)$"#)

    static func splitEpisode(_ name: String) -> (series: String, season: Int, episode: Int, title: String)? {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = episodePattern.firstMatch(in: name, range: range) else { return nil }
        func group(_ index: Int) -> String {
            Range(match.range(at: index), in: name).map { String(name[$0]) } ?? ""
        }
        guard let season = Int(group(2)), let episode = Int(group(3)), !group(1).isEmpty else { return nil }
        return (group(1), season, episode, group(4).isEmpty ? "Épisode \(episode)" : group(4))
    }

    /// Les adresses de playlist contiennent souvent des espaces ou des accents non encodés.
    static func makeURL(_ text: String) -> URL? {
        let url = URL(string: text)
            ?? text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "%#")))
                .flatMap { URL(string: $0) }
        guard let url, url.scheme != nil else { return nil }
        return url
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let value = self, !value.isEmpty else { return nil }
        return value
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
