import Foundation

/// Le mail préparé par « Signaler un problème ». Il ne contient ni liste, ni adresse de serveur, ni identifiant.
public enum SupportMail {
    public static let address = "zapelio.support@gmail.com"

    public static func url(version: String, system: String, device: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Problème dans Zapelio \(version)"),
            URLQueryItem(name: "body", value: "Décris ce qui ne va pas :\n\n\n\n---\nZapelio \(version)\n\(system)\n\(device)"),
        ]
        return components.url
    }
}
