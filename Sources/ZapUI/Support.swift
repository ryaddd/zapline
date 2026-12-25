#if canImport(SwiftUI)
import SwiftUI
import Security
import ZapCore

#if os(macOS)
import AppKit
public typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformView = UIView
#endif

enum Theme {
    static let background = Color(red: 0.055, green: 0.063, blue: 0.086)
    static let surface = Color(red: 0.098, green: 0.110, blue: 0.145)
    static let raised = Color(red: 0.149, green: 0.165, blue: 0.212)
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.24)
    static let secondary = Color(white: 0.66)
}

/// Où sont gardés les identifiants : le trousseau sur iPhone, un fichier privé de l'app sur Mac.
enum Secrets {
    #if os(macOS)
    private static let file = SecretFile(folder: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Zapline"))

    static func save(_ secret: SourceSecret, for id: UUID) throws { try file.save(secret, for: id) }
    static func delete(_ id: UUID) { try? file.delete(id) }

    static func load(_ id: UUID) -> SourceSecret? {
        if let secret = file.load(id) { return secret }
        // Versions 0.3.2 et avant : on sort les identifiants du trousseau, une seule fois.
        guard let secret = Keychain.load(id) else { return nil }
        if (try? file.save(secret, for: id)) != nil { Keychain.delete(id) }
        return secret
    }
    #else
    static func save(_ secret: SourceSecret, for id: UUID) throws { try Keychain.save(secret, for: id) }
    static func delete(_ id: UUID) { Keychain.delete(id) }
    static func load(_ id: UUID) -> SourceSecret? { Keychain.load(id) }
    #endif
}

private enum Keychain {
    private static let service = "fr.zapline.sources"

    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString]
    }

    static func save(_ secret: SourceSecret, for id: UUID) throws {
        let data = try JSONEncoder().encode(secret)
        SecItemDelete(query(id) as CFDictionary)
        var item = query(id)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "Impossible d'enregistrer les identifiants dans le trousseau (\(status))."])
        }
    }

    static func load(_ id: UUID) -> SourceSecret? {
        var item = query(id)
        item[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SourceSecret.self, from: data)
    }

    static func delete(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}

extension Date {
    var clock: String { formatted(date: .omitted, time: .shortened) }
}

extension Double {
    /// Secondes vers « 1:02:03 ».
    var timecode: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(self)
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}

/// Logo de chaîne, ou ses initiales s'il manque.
struct ChannelLogo: View {
    let channel: Channel
    var size: CGFloat = 44

    var body: some View {
        AsyncImage(url: channel.logo) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit().padding(size * 0.1)
            } else {
                Text(channel.name.prefix(3).uppercased())
                    .font(.system(size: size * 0.26, weight: .bold))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: size * 1.35, height: size)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

struct Poster: View {
    let title: String
    let url: URL?

    var body: some View {
        Theme.raised
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                            .foregroundStyle(Theme.secondary).padding(8)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct ThinProgress: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(Theme.accent).frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 38)).foregroundStyle(Theme.accent)
            Text(title).font(.title3.weight(.semibold))
            Text(message).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CategoryItem: Identifiable, Equatable {
    let name: String
    var count: Int?
    /// Texte affiché, s'il diffère du nom.
    var label: String?
    var id: String { name }
}

/// Catégories à gauche, contenu à droite.
struct CategoryLayout<Content: View>: View {
    let categories: [CategoryItem]
    @Binding var selection: String
    @ViewBuilder let content: () -> Content
    @State private var filter = ""

    #if os(macOS)
    private let width: CGFloat = 220
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var width: CGFloat { sizeClass == .regular ? 210 : 112 }
    #endif

    var body: some View {
        HStack(spacing: 0) {
            column.frame(width: width).background(Theme.surface.opacity(0.55))
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var isWide: Bool { width > 150 }

    private var column: some View {
        let key = filter.searchKey
        return VStack(spacing: 0) {
            // Un abonnement compte souvent plus de cent catégories.
            if categories.count > 15 {
                TextField("Filtrer", text: $filter).textFieldStyle(.plain).font(.subheadline)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                    .padding(8)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(categories.filter { key.isEmpty || $0.name.searchKey.contains(key) }) { row($0) }
                }
                .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 24)
            }
        }
    }

    private func row(_ category: CategoryItem) -> some View {
        let selected = category.name == selection
        return Button { selection = category.name } label: {
            HStack(spacing: 6) {
                Text(category.label ?? category.name).font(isWide ? .body : .footnote).fontWeight(selected ? .semibold : .regular)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isWide, let count = category.count {
                    Text(count.formatted()).font(.caption.monospacedDigit()).opacity(0.65)
                }
            }
            .padding(.horizontal, isWide ? 12 : 8)
            .frame(maxWidth: .infinity, minHeight: isWide ? 36 : 44, alignment: .leading)
            .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(selected ? Color.black : Color.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
