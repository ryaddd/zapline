import Foundation

/// Adresses et identifiants dans un fichier que seul le compte de l'utilisateur peut lire.
///
/// Sert sur Mac tant que l'app n'est pas signée par Apple : le trousseau y reconnaît une app à sa signature, qui change
/// à chaque version, et redemande donc le mot de passe de session à chaque mise à jour.
public struct SecretFile: Sendable {
    private let url: URL

    public init(folder: URL) {
        url = folder.appendingPathComponent("sources.secret")
    }

    public func load(_ id: UUID) -> SourceSecret? { (try? read())?[id.uuidString] }

    public func save(_ secret: SourceSecret, for id: UUID) throws {
        // Un fichier illisible arrête tout : l'écraser effacerait les autres sources.
        var all = try read()
        all[id.uuidString] = secret
        try write(all)
    }

    public func delete(_ id: UUID) throws {
        var all = try read()
        guard all.removeValue(forKey: id.uuidString) != nil else { return }
        try write(all)
    }

    private func read() throws -> [String: SourceSecret] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: SourceSecret].self, from: Data(contentsOf: url))
    }

    private func write(_ all: [String: SourceSecret]) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Le fichier naît déjà fermé aux autres comptes, puis remplace l'ancien d'un coup.
        let draft = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft) }
        guard FileManager.default.createFile(atPath: draft.path, contents: try JSONEncoder().encode(all),
                                             attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
