import Foundation
import CZlib
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Programmes par chaîne, triés, avec recherche rapide.
public struct Guide: Sendable {
    private var programmes: [String: [Programme]] = [:]
    /// Nom affiché dans le guide vers identifiant, quand la playlist n'a pas de `tvg-id`.
    private var idsByName: [String: String] = [:]

    public init() {}

    public var isEmpty: Bool { programmes.isEmpty }
    public var programmeCount: Int { programmes.values.reduce(0) { $0 + $1.count } }

    init(programmes: [String: [Programme]], idsByName: [String: String]) {
        self.programmes = programmes.mapValues { $0.sorted { $0.start < $1.start } }
        self.idsByName = idsByName
    }

    public mutating func merge(_ other: Guide) {
        programmes.merge(other.programmes) { mine, _ in mine }
        idsByName.merge(other.idsByName) { mine, _ in mine }
    }

    public func programmes(for channel: Channel) -> [Programme] {
        if let id = channel.epgID?.lowercased(), let found = programmes[id] { return found }
        if let id = idsByName[channel.name.channelKey], let found = programmes[id] { return found }
        return []
    }

    public func programmes(for channel: Channel, from start: Date, to end: Date) -> [Programme] {
        let all = programmes(for: channel)
        return Array(all[Self.firstIndex(in: all, endingAfter: start)...].prefix { $0.start < end })
    }

    public func nowAndNext(for channel: Channel, at date: Date = Date()) -> (now: Programme?, next: Programme?) {
        let all = programmes(for: channel)
        let index = Self.firstIndex(in: all, endingAfter: date)
        guard index < all.count else { return (nil, nil) }
        if all[index].isLive(at: date) {
            return (all[index], index + 1 < all.count ? all[index + 1] : nil)
        }
        return (nil, all[index])
    }

    private static func firstIndex(in list: [Programme], endingAfter date: Date) -> Int {
        var low = 0
        var high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].end <= date { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

public enum GuideError: LocalizedError {
    case unreadable
    public var errorDescription: String? { "Le guide TV reçu est illisible." }
}

public enum GuideLoader {
    /// Lit un fichier XMLTV, compressé ou non, en ne gardant que les chaînes connues et la période utile.
    public static func load(file: URL, channels: [Channel], from start: Date, to end: Date) throws -> Guide {
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xml")
        defer { try? FileManager.default.removeItem(at: plain) }
        try gunzip(file, to: plain)
        guard let stream = InputStream(fileAtPath: plain.path) else { throw GuideError.unreadable }

        let reader = XMLTVReader(channels: channels, start: start, end: end)
        let parser = XMLParser(stream: stream)
        parser.delegate = reader
        let finished = parser.parse()
        // Beaucoup de guides sont tronqués ou mal fermés : on garde ce qui a été lu.
        if !finished && reader.programmes.isEmpty { throw GuideError.unreadable }
        return Guide(programmes: reader.programmes, idsByName: reader.idsByName)
    }

    /// `gzread` rend les fichiers non compressés tels quels, un seul chemin suffit donc.
    static func gunzip(_ input: URL, to output: URL) throws {
        guard let source = gzopen(input.path, "rb") else { throw GuideError.unreadable }
        defer { gzclose(source) }
        _ = FileManager.default.createFile(atPath: output.path, contents: nil)
        let destination = try FileHandle(forWritingTo: output)
        defer { try? destination.close() }
        var buffer = [UInt8](repeating: 0, count: 1 << 18)
        while true {
            let count = gzread(source, &buffer, UInt32(buffer.count))
            guard count >= 0 else { throw GuideError.unreadable }
            if count == 0 { return }
            try destination.write(contentsOf: Data(buffer[0..<Int(count)]))
        }
    }

    /// `20261225203000 +0100`. Écrit à la main : DateFormatter est bien trop lent pour un million de dates.
    static func parseDate(_ text: String) -> Date? {
        let bytes = Array(text.utf8)
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= bytes.count else { return nil }
            var value = 0
            for byte in bytes[from..<(from + count)] {
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard let year = number(0, 4), let month = number(4, 2), let day = number(6, 2),
              let hour = number(8, 2), let minute = number(10, 2), (1...12).contains(month) else { return nil }
        let second = number(12, 2) ?? 0

        // Nombre de jours depuis 1970 (calendrier grégorien).
        let y = month <= 2 ? year - 1 : year
        let era = y / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468

        var offset = 0
        if let sign = bytes.lastIndex(where: { $0 == 43 || $0 == 45 }), sign >= 12,
           let hours = number(sign + 1, 2), let minutes = number(sign + 3, 2) {
            offset = (hours * 3600 + minutes * 60) * (bytes[sign] == 45 ? -1 : 1)
        }
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60 + second - offset))
    }
}

private final class XMLTVReader: NSObject, XMLParserDelegate {
    var programmes: [String: [Programme]] = [:]
    var idsByName: [String: String] = [:]

    private let start: Date
    private let end: Date
    private let wantedIDs: Set<String>
    private let wantedNames: Set<String>
    private var matchedByName = Set<String>()

    private var channelID: String?
    private var current: Programme?
    private var currentKey = ""
    private var text = ""
    private var collecting = false

    init(channels: [Channel], start: Date, end: Date) {
        self.start = start
        self.end = end
        wantedIDs = Set(channels.compactMap { $0.epgID?.lowercased() })
        wantedNames = Set(channels.map(\.name.channelKey))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "channel":
            channelID = attributes["id"]?.lowercased()
        case "programme":
            guard let id = attributes["channel"]?.lowercased(), wantedIDs.contains(id) || matchedByName.contains(id),
                  let from = attributes["start"].flatMap(GuideLoader.parseDate),
                  let to = attributes["stop"].flatMap(GuideLoader.parseDate),
                  to > start, from < end, to > from else { return }
            currentKey = id
            current = Programme(title: "", start: from, end: to)
        case "display-name":
            collecting = channelID != nil
            text = ""
        case "title", "sub-title", "desc", "category":
            collecting = current != nil
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = collecting ? text.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty : nil
        switch name {
        case "display-name":
            if let id = channelID, let key = value?.channelKey, !key.isEmpty, wantedNames.contains(key), idsByName[key] == nil {
                idsByName[key] = id
                matchedByName.insert(id)
            }
            collecting = false
        case "channel":
            channelID = nil
        case "title":
            if current?.title.isEmpty == true { current?.title = value ?? "" }
            collecting = false
        case "sub-title":
            if current?.subtitle == nil { current?.subtitle = value }
            collecting = false
        case "desc":
            if current?.summary == nil { current?.summary = value.map { String($0.prefix(600)) } }
            collecting = false
        case "category":
            if current?.category == nil { current?.category = value }
            collecting = false
        case "programme":
            if var programme = current {
                if programme.title.isEmpty { programme.title = "Programme sans titre" }
                programmes[currentKey, default: []].append(programme)
            }
            current = nil
        default:
            break
        }
    }
}
