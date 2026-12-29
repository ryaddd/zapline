#if canImport(SwiftUI)
import StoreKit
import SwiftUI
import ZapCore

/// L'achat unique « Zapelio Premium ». Apple garde la preuve d'achat : rien n'est à enregistrer ici.
@MainActor
final class Premium: ObservableObject {
    static let shared = Premium()
    static let productID = "fr.zapline.app.premium"

    @Published private(set) var isActive = false
    @Published private(set) var product: Product?
    @Published private(set) var isWorking = false
    @Published var message: String?
    private var updates: Task<Void, Never>?

    private init() {}

    /// Lit les achats connus, puis suit ceux qui arrivent d'un autre appareil, d'une validation parentale ou d'un remboursement.
    func start() async {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
        await refresh()
    }

    private func refresh() async {
        #if ZAP_OUVERT
        // Zip personnel pour le Mac, compilé à la demande : jamais dans la version envoyée à Apple.
        NSLog("%@", "Zapelio : version personnelle, Premium ouvert")
        return isActive = true
        #else
        #if DEBUG
        // Pour les captures et les essais automatiques. N'existe pas dans la version envoyée à Apple.
        if ProcessInfo.processInfo.arguments.contains("-demoPremium") { return isActive = true }
        #endif
        var owned = false
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.productID, transaction.revocationDate == nil {
                owned = true
            }
        }
        isActive = owned
        #endif
    }

    func loadProduct() async {
        guard product == nil else { return }
        message = nil
        isWorking = true
        defer { isWorking = false }
        product = try? await Product.products(for: [Self.productID]).first
        if product == nil { message = Self.unavailable }
    }

    func buy() async {
        guard let product else { return }
        message = nil
        isWorking = true
        defer { isWorking = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refresh()
            case .success(.unverified):
                message = "Apple n'a pas pu confirmer cet achat. Touche « Restaurer mon achat » dans un instant."
            case .pending:
                message = "Achat en attente d'accord. Premium s'activera tout seul une fois accepté."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "Achat impossible : \(error.localizedDescription)"
        }
    }

    func restore() async {
        message = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !isActive { message = "Aucun achat trouvé avec ce compte Apple." }
        } catch StoreKitError.userCancelled {
        } catch {
            message = "Vérification impossible : \(error.localizedDescription)"
        }
    }

    private static var unavailable: String {
        #if os(macOS)
        // Le Mac téléchargé hors de l'App Store n'a pas de reçu Apple : l'achat y est impossible.
        if Bundle.main.appStoreReceiptURL.map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
            return "L'achat se fait dans la version Mac de l'App Store, pas dans celle-ci."
        }
        #endif
        return "L'App Store ne répond pas. Vérifie ta connexion, puis réessaie."
    }
}

struct PremiumView: View {
    enum Reason: String, Identifiable {
        case playlists, downloads, replay, window
        var id: String { rawValue }
    }

    @ObservedObject private var premium = Premium.shared
    @Environment(\.dismiss) private var dismiss
    var reason: Reason?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "play.tv.fill").font(.system(size: 52)).foregroundStyle(Theme.accent).accessibilityHidden(true)
                    VStack(spacing: 8) {
                        Text("Zapelio Premium").font(.largeTitle.bold())
                        Text(introduction).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        feature("rectangle.stack.badge.plus", "Plusieurs listes", "Ajoute autant de listes que tu veux et passe de l'une à l'autre.")
                        feature("arrow.down.circle", "Téléchargements", "Garde tes films et tes épisodes pour les regarder sans connexion.")
                        feature("clock.arrow.circlepath", "Replay", "Tu as raté un film ou une émission ? Reviens en arrière dans le guide et regarde-les, sur les chaînes que ton fournisseur enregistre.")
                        feature("pip", "Petite fenêtre", "Sur iPhone et iPad, la vidéo continue dans un coin de l'écran quand tu sors de l'app.")
                        feature("macbook.and.iphone", "Tous tes appareils", "iPhone, iPad et Mac, avec le même compte Apple.")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    purchase
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .frame(minWidth: 320, idealWidth: 520, minHeight: 560)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task { await premium.loadProduct() }
    }

    private var introduction: String {
        switch reason {
        case .playlists: return "La version gratuite permet une seule liste. Premium lève cette limite."
        case .downloads: return "Les téléchargements font partie de Premium."
        case .replay: return "Le replay fait partie de Premium. Le guide reste gratuit."
        case .window: return "La petite fenêtre fait partie de Premium."
        case nil: return "Tout Zapelio, sans limite."
        }
    }

    @ViewBuilder private var purchase: some View {
        if premium.isActive {
            VStack(spacing: 14) {
                Label("Premium est actif", systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(Theme.accent)
                Button("Continuer") { dismiss() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        } else {
            VStack(spacing: 14) {
                if let message = premium.message {
                    Text(message).font(.subheadline).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
                }
                if let product = premium.product {
                    Button { Task { await premium.buy() } } label: {
                        Text("Débloquer pour \(product.displayPrice)").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 48)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text("Accès à vie : un seul paiement, sans abonnement.").font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                } else if !premium.isWorking {
                    Button("Réessayer") { Task { await premium.loadProduct() } }.buttonStyle(.bordered)
                }
                if premium.isWorking { ProgressView() }
                Button("Restaurer mon achat") { Task { await premium.restore() } }.buttonStyle(.plain).foregroundStyle(Theme.secondary)
            }
            .disabled(premium.isWorking)
        }
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent).frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Le formulaire d'ajout, ou l'offre Premium quand la version gratuite a déjà sa liste.
struct AddSourceGate: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var premium = Premium.shared
    /// Décidé à l'ouverture : la liste ajoutée ne doit pas faire surgir l'offre juste avant la fermeture.
    @State private var isAllowed: Bool?

    var body: some View {
        Group {
            if isAllowed ?? model.canAddSource { AddSourceView() } else { PremiumView(reason: .playlists) }
        }
        .onAppear { if isAllowed == nil { isAllowed = model.canAddSource } }
        .onChange(of: premium.isActive) { active in if active { isAllowed = true } }
    }
}
#endif
