#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// La politique de confidentialité, écrite dans l'app : lisible sans connexion et sans quitter Zapelio.
struct PrivacyButton: View {
    @State private var isOpen = false

    var body: some View {
        Button("Confidentialité") { isOpen = true }
            .sheet(isPresented: $isOpen) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Zapelio ne collecte aucune donnée. L'app ne contient ni publicité, ni outil de suivi, et ne demande pas de créer un compte.")
                            ForEach(Self.points, id: \.title) { point in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(point.title).font(.headline)
                                    Text(point.text).foregroundStyle(Theme.secondary)
                                }
                            }
                            Text("Pour effacer tes données, supprime tes listes dans les réglages, ou supprime l'app. Contact : \(SupportMail.address)")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                    }
                    .background(Theme.background)
                    .navigationTitle("Confidentialité")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { isOpen = false } } }
                }
                #if os(macOS)
                .frame(width: 520, height: 560)
                #endif
            }
    }

    private static let points: [(title: String, text: String)] = [
        ("Tes listes et identifiants", "Ils sont gardés sur ton appareil et servent seulement à te connecter au serveur que tu as choisi."),
        ("Tes favoris, ta progression et tes téléchargements", "Ils restent aussi sur ton appareil."),
        ("Les serveurs que tu ajoutes", "Ils reçoivent les informations normales d'une connexion, comme ton adresse IP. Leurs propres règles s'appliquent."),
        ("L'achat Premium", "Il est géré par Apple. Zapelio ne voit pas tes informations de paiement."),
        ("Si tu nous écris", "Ton message contient la version de l'app, celle du système et le modèle de l'appareil. Nous l'utilisons seulement pour te répondre."),
    ]
}
#endif
