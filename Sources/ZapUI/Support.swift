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

    private var placeholder: some View {
        Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            .foregroundStyle(Theme.secondary).padding(8)
    }

    var body: some View {
        Theme.raised
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        #if DEBUG
                        if ShowcasePoster.isOn { ShowcasePoster(title: title) } else { placeholder }
                        #else
                        placeholder
                        #endif
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

#if DEBUG
/// `-vitrine` : affiches inventées, dessinées par le code, pour les images de la fiche App Store.
private struct ShowcasePoster: View {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-vitrine")
    let title: String

    var body: some View {
        // Stable d'un lancement à l'autre, contrairement à `hashValue`.
        let seed = title.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 9973 }
        let hue = Double(seed % 360) / 360
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.75), Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.22)],
                               startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.35, brightness: 1).opacity(0.85))
                    .frame(width: width * 0.46).position(x: width * (0.3 + Double(seed % 5) * 0.1), y: width * 0.5)
                Ellipse().fill(Color(hue: hue, saturation: 0.8, brightness: 0.12))
                    .frame(width: width * 1.7, height: width * 0.9).position(x: width * (seed % 2 == 0 ? 0.2 : 0.8), y: width * 1.38)
                Text(title).font(.system(size: width * 0.135, weight: .heavy, design: seed % 3 == 0 ? .serif : .rounded))
                    .foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.6).padding(width * 0.09)
                    .padding(.bottom, width * 0.2) // place de la note
            }
        }
    }
}
#endif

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
    var title: String { label ?? name }
}

/// Catégories à gauche, contenu à droite. Sur un iPhone tenu droit, la colonne écraserait le contenu : un bouton l'ouvre.
struct CategoryLayout<Content: View>: View {
    let categories: [CategoryItem]
    @Binding var selection: String
    /// Tri proposé au-dessus du contenu, sur iPhone et iPad.
    var sort: Binding<VODSort>?
    /// Recherche dans toute la rubrique, quelle que soit la catégorie ouverte.
    var search: SearchBox?
    @ViewBuilder let content: () -> Content

    private var isSearching: Bool { search.map { !SearchQuery($0.text.wrappedValue).isEmpty } ?? false }

    /// Pendant une recherche, aucune catégorie n'est mise en avant ; en choisir une referme la recherche.
    private var listSelection: Binding<String> {
        Binding(get: { isSearching ? "" : selection }, set: {
            search?.text.wrappedValue = ""
            #if os(iOS)
            searchOpen = false
            #endif
            selection = $0
        })
    }

    #if os(macOS)
    var body: some View {
        HStack(spacing: 0) {
            CategoryList(categories: categories, selection: listSelection)
                .frame(width: 220).background(Theme.surface.opacity(0.55))
            VStack(spacing: 0) {
                if let search { SearchField(box: search).frame(maxWidth: 420).frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top]) }
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    #else
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.sectionSwitch) private var sections
    @State private var choosing = false
    @State private var searchOpen = false

    /// Le champ reste ouvert tant qu'il contient du texte.
    private var showsSearch: Bool { search != nil && (searchOpen || isSearching) }

    /// Loupe en haut à droite : ouvre le champ, puis l'efface et le referme.
    private var searchButton: some View {
        Button {
            let opens = !showsSearch
            if !opens { search?.text.wrappedValue = "" }
            searchOpen = opens
        } label: {
            Image(systemName: showsSearch ? "xmark" : "magnifyingglass").fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(showsSearch ? "Fermer la recherche" : "Rechercher")
    }

    private var current: CategoryItem? { categories.first { $0.name == selection } }

    var body: some View {
        Group {
            if vertical == .compact || horizontal == .regular { columns } else { stacked }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if search != nil { searchButton }
            }
        }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-demoCategories") { choosing = true } }
        #endif
    }

    private var columns: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                // iPhone couché : les barres du haut et du bas sont masquées, on change de rubrique ici.
                if vertical == .compact, let sections { SectionBar(sections: sections) }
                CategoryList(categories: categories, selection: listSelection)
            }
            .frame(width: 236)
            .background(Theme.surface.opacity(0.55))
            VStack(spacing: 0) {
                if sort != nil || search != nil {
                    HStack(spacing: 10) {
                        if let sort { SortMenu(sort: sort, showsLabel: !showsSearch) }
                        if let search, showsSearch {
                            SearchField(box: search, focusesOnAppear: searchOpen)
                        } else {
                            Spacer(minLength: 0)
                            Text(current?.title ?? "").font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        // iPhone couché : la barre du haut est masquée, la loupe se place donc ici.
                        if search != nil, vertical == .compact { searchButton.foregroundStyle(Theme.accent) }
                    }
                    .padding(.horizontal).padding(.top, 8).padding(.bottom, 4)
                }
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var stacked: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { choosing = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "list.bullet").foregroundStyle(Theme.accent)
                        Text(current?.title ?? "Catégories").fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 0)
                        if let count = current?.count {
                            Text(count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.secondary)
                        }
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Choisir une catégorie")
                if let sort { SortMenu(sort: sort, showsLabel: false) }
            }
            .padding(.horizontal).padding(.vertical, 8)
            if let search, showsSearch { SearchField(box: search, focusesOnAppear: searchOpen).padding(.horizontal).padding(.bottom, 8) }
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $choosing) {
            VStack(spacing: 0) {
                Text("Catégories").font(.headline).padding(.top, 22).padding(.bottom, 8)
                CategoryList(categories: categories, selection: Binding(get: { listSelection.wrappedValue }, set: {
                    listSelection.wrappedValue = $0
                    choosing = false
                }))
                .padding(.horizontal, 8)
            }
            .background(Theme.surface.ignoresSafeArea())
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
    }
    #endif
}

/// Le texte cherché et l'invite du champ.
struct SearchBox {
    let prompt: String
    let text: Binding<String>

    /// `-demoCategories` ouvre les catégories pour les captures automatiques.
    static var opensCategories: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-demoCategories")
        #else
        return false
        #endif
    }

    /// `-demoRecherche=…` remplit le champ pour les captures automatiques.
    static var initialText: String {
        #if DEBUG
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-demoRecherche=") }) {
            return String(argument.dropFirst(15))
        }
        #endif
        return ""
    }
}

struct SearchField: View {
    let box: SearchBox
    var focusesOnAppear = false
    @FocusState private var focused: Bool

    #if os(macOS)
    private let height: CGFloat = 34
    #else
    private let height: CGFloat = 44
    #endif

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(focused ? Theme.accent : Theme.secondary)
            TextField(box.prompt, text: box.text)
                .textFieldStyle(.plain).focused($focused).submitLabel(.search).autocorrectionDisabled()
            if !box.text.wrappedValue.isEmpty {
                Button { box.text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary)
                        .frame(width: 32, height: height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: height)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { if focusesOnAppear { focused = true } }
    }
}

/// Rappelle que la recherche porte sur toute la rubrique.
struct SearchCount: View {
    let count: Int

    var body: some View {
        Text("\(count.formatted()) résultat\(count > 1 ? "s" : "") dans toutes les catégories")
            .font(.subheadline).foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Les catégories, une par ligne, avec le nombre de titres.
struct CategoryList: View {
    let categories: [CategoryItem]
    @Binding var selection: String
    @State private var filter = ""

    #if os(macOS)
    private let rowHeight: CGFloat = 36
    private let nameLines = 2
    #else
    private let rowHeight: CGFloat = 46
    private let nameLines = 1
    #endif

    var body: some View {
        let key = filter.searchKey
        VStack(spacing: 0) {
            // Un abonnement compte souvent plus de cent catégories.
            if categories.count > 15 {
                TextField("Filtrer", text: $filter).textFieldStyle(.plain).font(.subheadline)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                    .padding(8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(categories.filter { key.isEmpty || $0.name.searchKey.contains(key) }) { row($0) }
                    }
                    .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 24)
                }
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func row(_ category: CategoryItem) -> some View {
        let selected = category.name == selection
        return Button { selection = category.name } label: {
            HStack(spacing: 8) {
                Text(category.title).fontWeight(selected ? .semibold : .regular)
                    .lineLimit(nameLines).minimumScaleFactor(nameLines == 1 ? 0.8 : 1).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let count = category.count {
                    Text(count.formatted()).font(.caption.monospacedDigit()).opacity(0.65)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(selected ? Color.black : Color.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#if os(iOS)
struct SortMenu: View {
    @Binding var sort: VODSort
    let showsLabel: Bool

    init(sort: Binding<VODSort>, showsLabel: Bool) {
        _sort = sort
        self.showsLabel = showsLabel
    }

    var body: some View {
        Menu {
            Picker("Trier", selection: $sort) {
                ForEach(VODSort.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.arrow.down")
                if showsLabel { Text(sort.label).font(.subheadline.weight(.medium)).lineLimit(1) }
            }
            .foregroundStyle(sort == .standard ? Color.white : Theme.accent)
            .padding(.horizontal, 12)
            .frame(minWidth: 46, minHeight: showsLabel ? 36 : 46)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: showsLabel ? 10 : 12))
        }
        .accessibilityLabel("Trier : \(sort.label)")
    }
}

/// La rubrique affichée et de quoi en changer.
struct SectionSwitch {
    let current: Section
    let open: (Section) -> Void
}

private struct SectionSwitchKey: EnvironmentKey {
    static let defaultValue: SectionSwitch? = nil
}

extension EnvironmentValues {
    var sectionSwitch: SectionSwitch? {
        get { self[SectionSwitchKey.self] }
        set { self[SectionSwitchKey.self] = newValue }
    }
}

private struct SectionBar: View {
    let sections: SectionSwitch

    var body: some View {
        HStack(spacing: 0) {
            ForEach([Section.home, .live, .movies, .series, .downloads]) { item in
                Button { sections.open(item) } label: {
                    Image(systemName: item.icon).font(.system(size: 18, weight: .medium))
                        .foregroundStyle(item == sections.current ? Theme.accent : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(item == sections.current ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6).padding(.top, 6)
    }
}
#endif
#endif
