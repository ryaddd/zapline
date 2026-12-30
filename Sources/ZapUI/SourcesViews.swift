#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers
import ZapCore

struct WelcomeView: View {
    @State private var adding = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.tv.fill").font(.system(size: 60)).foregroundStyle(Theme.accent)
            Text("Zapelio").font(.largeTitle.bold())
            Text("Ajoute ta playlist ou ton abonnement pour commencer. L'app ne fournit aucune chaîne.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.secondary).frame(maxWidth: 340)
            Button("Ajouter une source") { adding = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding()
        .sheet(isPresented: $adding) { AddSourceGate() }
    }
}

struct AddSourceView: View {
    private enum Mode: String, CaseIterable { case link = "Lien M3U", xtream = "Compte Xtream", file = "Fichier" }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.link
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var guideAddress = ""
    @State private var failure: String?
    @State private var working = false
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if mode == .file {
                    Button("Choisir un fichier M3U…") { picking = true }
                } else {
                    TextField("Nom (facultatif)", text: $name)
                    TextField(mode == .link ? "Lien de la playlist" : "Serveur, par exemple http://serveur:8080", text: $address)
                        .plainInput()
                    if mode == .xtream {
                        TextField("Identifiant", text: $username).plainInput()
                        SecureField("Mot de passe", text: $password)
                    }
                    TextField("Guide TV XMLTV (facultatif)", text: $guideAddress).plainInput()
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Text("Tes identifiants restent sur cet appareil.").font(.footnote).foregroundStyle(Theme.secondary)
            }
            .formStyle(.grouped)
            .navigationTitle("Ajouter une source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView().controlSize(.small) } else {
                        Button("Ajouter") { submit() }.disabled(!isComplete)
                    }
                }
            }
        }
        .frame(minWidth: 320, idealWidth: 480, minHeight: 380)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.m3uPlaylist, .plainText, .data]) { result in
            switch result {
            case .success(let url): run { try await model.addFile(url) }
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }

    private var isComplete: Bool {
        switch mode {
        case .link: return !address.isEmpty
        case .xtream: return !address.isEmpty && !username.isEmpty && !password.isEmpty
        case .file: return false
        }
    }

    private func submit() {
        var guide: URL?
        if !guideAddress.isEmpty {
            guard let found = SourceDetector.detect(guideAddress), found.kind == .m3u else {
                failure = "L'adresse du guide TV n'est pas valide."
                return
            }
            guide = found.secret.url
        }
        let kind: Source.Kind
        let secret: SourceSecret
        if mode == .xtream {
            guard let server = SourceDetector.server(from: address) else { failure = SourceError.badAddress.localizedDescription; return }
            (kind, secret) = (.xtream, SourceSecret(url: server, username: username, password: password))
        } else {
            guard let found = SourceDetector.detect(address) else { failure = SourceError.badAddress.localizedDescription; return }
            (kind, secret) = found
        }
        let title = name.isEmpty ? secret.url.host ?? "Ma source" : name
        run { try await model.add(name: title, kind: kind, secret: secret, epgURL: guide) }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        failure = nil
        working = true
        Task {
            defer { working = false }
            do {
                try await action()
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private extension View {
    /// Adresses et identifiants : ni correction ni majuscule automatique.
    func plainInput() -> some View {
        #if os(iOS)
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var adding = false
    @State private var removing: Source?
    @ObservedObject private var premium = Premium.shared
    @State private var showsPremium = false
    @State private var reason: PremiumView.Reason?
    #if os(iOS)
    @AppStorage(PlayerController.windowKey) private var opensWindow = true
    #endif

    var body: some View {
        Form {
            SwiftUI.Section("Zapelio Premium") {
                if premium.isActive {
                    Label("Premium est actif", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                } else {
                    Text("Plusieurs listes, téléchargements, replay et petite fenêtre : un seul paiement, accès à vie.").foregroundStyle(Theme.secondary)
                    Button("Découvrir Premium") {
                        reason = nil
                        showsPremium = true
                    }
                }
            }
            SwiftUI.Section("Sources") {
                ForEach(model.sources) { source in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.name).font(.headline)
                            Text(caption(source)).font(.caption).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { removing = source } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Supprimer \(source.name)")
                    }
                }
                Button("Ajouter une source") { adding = true }
                Button("Tout mettre à jour") { Task { await model.refreshAll() } }.disabled(model.busy != nil)
            }
            SwiftUI.Section("Guide TV") {
                Text("\(model.guide.programmeCount) programmes chargés").foregroundStyle(Theme.secondary)
            }
            #if os(iOS)
            SwiftUI.Section("Lecture") {
                if premium.isActive {
                    Toggle("Continuer en petite fenêtre", isOn: $opensWindow)
                } else {
                    Button {
                        reason = .window
                        showsPremium = true
                    } label: {
                        LabeledContent("Continuer en petite fenêtre") { Label("Premium", systemImage: "lock.fill") }
                    }
                }
                Text("Quand tu sors de l'app, la vidéo continue dans un coin de l'écran.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            #endif
            SwiftUI.Section("Aide") {
                SupportButton()
                Text("Tes listes et tes mots de passe ne sont jamais joints au message.").font(.footnote).foregroundStyle(Theme.secondary)
                Link("Confidentialité", destination: URL(string: "https://github.com/ryaddd/zapline/blob/main/CONFIDENTIALITE.md")!)
            }
            SwiftUI.Section("Catégories de chaînes affichées") {
                ForEach(model.channelGroups, id: \.self) { group in
                    Toggle(group, isOn: Binding(get: { !model.library.hiddenGroups.contains(group) },
                                                set: { model.setGroup(group, hidden: !$0) }))
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .sheet(isPresented: $adding) { AddSourceGate() }
        .sheet(isPresented: $showsPremium) { [reason] in PremiumView(reason: reason) }
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-demoOffre") { showsPremium = true } }
        #endif
        .confirmationDialog("Supprimer cette source ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { source in
            Button("Supprimer \(source.name)", role: .destructive) { model.remove(source) }
        } message: { _ in
            Text("Ses favoris et sa progression seront effacés de cet appareil.")
        }
    }

    private func caption(_ source: Source) -> String {
        var parts = [source.kind == .xtream ? "Xtream" : source.kind == .file ? "Fichier" : "M3U"]
        if let date = source.expiresAt { parts.append("expire le \(date.formatted(date: .abbreviated, time: .omitted))") }
        if let count = source.maxConnections { parts.append("\(count) écran\(count > 1 ? "s" : "")") }
        return parts.joined(separator: " · ")
    }
}
#endif
