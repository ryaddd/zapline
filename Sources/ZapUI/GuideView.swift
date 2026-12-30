#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Le guide : un jour, un moment, et ce que passe chaque chaîne. Une chaîne choisie montre toute sa journée en grand,
/// et les émissions passées que le fournisseur a gardées se revoient d'un geste.
struct GuideView: View {
    @EnvironmentObject private var model: AppModel
    @State private var group = AppModel.allGroup
    @State private var query = SearchBox.initialText
    @State private var found: Found?
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var moment = Moment.now
    @State private var channelID: String?
    @State private var selected: GuideSearch.Hit?

    private struct Found {
        let channels: [Channel]
        let programmes: GuideSearch
    }

    var body: some View {
        #if DEBUG
        // `-demoChaine` ouvre la soirée d'hier d'une chaîne, pour les captures automatiques.
        if ProcessInfo.processInfo.arguments.contains("-demoChaine"), let channel = model.channels.first(where: { $0.name == "Ciné Nuit" }) {
            GuideChannelPage(channel: channel, day: day.adding(days: -1), moment: .evening)
        } else {
            guide
        }
        #else
        guide
        #endif
    }

    private var isPastDay: Bool { day < Calendar.current.startOfDay(for: Date()) }

    private var guide: some View {
        let search = SearchQuery(query)
        return CategoryLayout(categories: model.channelCategories, selection: $group) {
            if model.guide.isEmpty, model.replayDays == 0 {
                EmptyState(icon: "calendar.badge.exclamationmark", title: "Pas de guide TV",
                           message: "Ta source n'en fournit pas, ou il est en cours de chargement. Tu peux ajouter une adresse XMLTV en ajoutant la source.")
            } else {
                VStack(spacing: 10) {
                    SearchField(box: SearchBox(prompt: "Chercher une émission, un film, une chaîne", text: $query)).padding(.horizontal, 12)
                    if search.isEmpty { browser } else { results }
                }
                .padding(.top, 8)
            }
        }
        .task(id: "\(query)/\(model.guide.programmeCount)") {
            guard !search.isEmpty else { return found = nil }
            // Laisse finir la frappe avant de parcourir tout le guide.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let (guide, channels) = (model.guide, model.channels)
            let result = await Task.detached {
                Found(channels: Array(search.filter(channels) { $0.name }.prefix(12)), programmes: GuideSearch(search, guide: guide, channels: channels))
            }.value
            if !Task.isCancelled { found = result }
        }
        .onChange(of: day) { date in
            // « En ce moment » n'a de sens qu'aujourd'hui ; ailleurs, c'est la soirée qu'on cherche le plus souvent.
            if !Calendar.current.isDateInToday(date), moment == .now { moment = .evening }
        }
        #if DEBUG
        .onAppear {
            // `-demoReplay` ouvre la soirée d'hier.
            if ProcessInfo.processInfo.arguments.contains("-demoReplay") { (day, moment) = (Calendar.current.startOfDay(for: Date()).adding(days: -1), .evening) }
        }
        #endif
        .sheet(item: $selected) { ProgrammeSheet(channel: $0.channel, programme: $0.programme).environmentObject(model) }
    }

    // MARK: - Parcourir

    private var browser: some View {
        // Un jour passé ne sert qu'à revoir : les chaînes non enregistrées n'y ont pas leur place.
        let list = isPastDay ? model.channels(in: group).filter { $0.catchup != nil } : model.channels(in: group)
        return VStack(spacing: 8) {
            DayStrip(day: $day)
            MomentStrip(day: day, moment: $moment)
            if list.isEmpty {
                EmptyState(icon: isPastDay ? "clock.arrow.circlepath" : "tv.slash", title: isPastDay ? "Rien à revoir ici" : "Aucune chaîne ici",
                           message: isPastDay ? "Ton fournisseur n'enregistre pas ces chaînes. Essaie une autre catégorie." : "Essaie une autre catégorie.")
            } else {
                GeometryReader { proxy in
                    if proxy.size.width >= 620 {
                        let current = list.first { $0.id == channelID } ?? list[0]
                        HStack(spacing: 0) {
                            channels(list, current: current).frame(width: min(400, proxy.size.width * 0.45))
                            Rectangle().fill(Theme.raised).frame(width: 1)
                            ChannelDay(channel: current, day: day, moment: moment, showsChannel: true)
                        }
                    } else {
                        channels(list, current: nil)
                    }
                }
            }
        }
    }

    private func channels(_ list: [Channel], current: Channel?) -> some View {
        TimelineView(.everyMinute) { context in
            ScrollView {
                LazyVStack(spacing: 6) {
                    if model.replayDays > 0, !isPastDay { ReplayHint { day = day.adding(days: -1) } }
                    ForEach(list) { channel in
                        if let current {
                            Button { channelID = channel.id } label: { GuideChannelRow(channel: channel, at: moment.date(on: day, now: context.date), now: context.date, isOn: channel == current) }
                                .buttonStyle(.plain)
                        } else {
                            NavigationLink { GuideChannelPage(channel: channel, day: day, moment: moment) } label: {
                                GuideChannelRow(channel: channel, at: moment.date(on: day, now: context.date), now: context.date, isOn: false, showsArrow: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 24)
            }
            .id("\(group)/\(isPastDay)")
        }
    }

    // MARK: - Chercher

    @ViewBuilder private var results: some View {
        if let found {
            if found.channels.isEmpty, found.programmes.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "Aucun résultat", message: "Essaie avec un autre mot, ou une partie du titre.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if !found.channels.isEmpty {
                            title("Chaînes")
                            ForEach(found.channels) { channel in
                                NavigationLink { GuideChannelPage(channel: channel, day: day, moment: moment) } label: {
                                    GuideChannelRow(channel: channel, at: Date(), now: Date(), isOn: false, showsArrow: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        hits("En ce moment", found.programmes.live)
                        hits("À revoir", found.programmes.past)
                        hits("À venir", found.programmes.upcoming)
                    }
                    .padding(.horizontal, 12).padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func title(_ text: String) -> some View { Text(text).font(.title3.bold()).padding(.top, 10) }

    @ViewBuilder private func hits(_ name: String, _ list: [GuideSearch.Hit]) -> some View {
        if !list.isEmpty {
            title(name)
            ForEach(list) { hit in ProgrammeRow(channel: hit.channel, programme: hit.programme, now: Date(), showsChannel: true) { selected = hit } }
        }
    }
}

extension Date {
    func adding(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }

    /// « Aujourd'hui », « Hier », « Lun. 28 »…
    var dayName: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Aujourd'hui" }
        if calendar.isDateInYesterday(self) { return "Hier" }
        if calendar.isDateInTomorrow(self) { return "Demain" }
        return formatted(.dateTime.weekday(.abbreviated).day()).capitalized
    }
}

extension Programme {
    var length: String {
        let minutes = Int((duration / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
}

/// Moment de la journée, ramené à l'heure où passe le programme principal.
enum Moment: String, CaseIterable, Identifiable {
    case now = "En ce moment", morning = "Matin", afternoon = "Après-midi", evening = "Soirée"
    var id: String { rawValue }

    func date(on day: Date, now: Date) -> Date {
        switch self {
        case .now: return now
        case .morning: return day.addingTimeInterval(9 * 3600)
        case .afternoon: return day.addingTimeInterval(14.5 * 3600)
        case .evening: return day.addingTimeInterval(21.25 * 3600)
        }
    }
}

/// Les jours, du plus ancien qu'on peut revoir jusqu'aux prochains.
private struct DayStrip: View {
    @EnvironmentObject private var model: AppModel
    @Binding var day: Date

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(-model.replayDays...3, id: \.self) { offset in
                        let date = today.adding(days: offset)
                        button(date, isPast: offset < 0).id(date)
                    }
                }
                .padding(.horizontal, 12)
            }
            .onAppear { reader.scrollTo(day, anchor: .center) }
            .onChange(of: day) { date in withAnimation { reader.scrollTo(date, anchor: .center) } }
        }
    }

    private func button(_ date: Date, isPast: Bool) -> some View {
        let isOn = date == day
        return Button { day = date } label: {
            HStack(spacing: 6) {
                if isPast { Image(systemName: "clock.arrow.circlepath").font(.footnote.weight(.bold)).foregroundStyle(isOn ? Color.black : Theme.accent) }
                Text(date.dayName).font(.headline).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(isOn ? Color.black : Color.white)
            .padding(.horizontal, 14).frame(height: 42)
            .background(isOn ? Theme.accent : Theme.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.dayName)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct MomentStrip: View {
    let day: Date
    @Binding var moment: Moment

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        HStack(spacing: 0) {
            ForEach(Moment.allCases.filter { $0 != .now || isToday }) { item in
                let isOn = item == moment
                Button { moment = item } label: {
                    Text(item.rawValue).font(.subheadline.weight(isOn ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(isOn ? Theme.accent : Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .overlay(alignment: .bottom) { Capsule().fill(isOn ? Theme.accent : .clear).frame(height: 3).padding(.horizontal, 14) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 12)
    }
}

/// Dit d'emblée qu'on peut remonter le temps.
private struct ReplayHint: View {
    @ObservedObject private var premium = Premium.shared
    let goBack: () -> Void

    var body: some View {
        Button(action: goBack) {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath").font(.title2.weight(.semibold)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tu as raté une émission ?").font(.headline)
                    Text(premium.isActive ? "Reviens à hier et revois-la." : "Reviens à hier et revois-la, avec Premium.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.28), Theme.surface], startPoint: .leading, endPoint: .trailing))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Une chaîne et ce qu'elle passe au moment choisi.
private struct GuideChannelRow: View {
    @EnvironmentObject private var model: AppModel
    let channel: Channel
    let at: Date
    let now: Date
    let isOn: Bool
    var showsArrow = false

    var body: some View {
        let programme = Replay.programmes(guide: model.guide, archive: model.archives[channel.id] ?? [], channel: channel,
                                          from: at, to: at.addingTimeInterval(1), now: now).first
        let canReplay = programme.map { $0.end <= now && StreamResolver.canReplay($0, on: channel, now: now) } ?? false
        HStack(spacing: 14) {
            ChannelLogo(channel: channel, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(channel.name).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                Text(programme?.title ?? "Programme inconnu").font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    .foregroundStyle(programme == nil ? Theme.secondary : Color.white)
                if let programme {
                    HStack(spacing: 5) {
                        if canReplay { Image(systemName: "play.circle.fill") }
                        Text(canReplay ? "À revoir · \(programme.start.clock)" : "\(programme.start.clock) à \(programme.end.clock)").monospacedDigit()
                    }
                    .font(.subheadline.weight(canReplay ? .semibold : .regular)).foregroundStyle(canReplay ? Theme.accent : Theme.secondary)
                    if programme.isLive(at: now) { ThinProgress(value: programme.progress(at: now)).frame(maxWidth: 220) }
                }
            }
            Spacer(minLength: 0)
            if showsArrow { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary) }
        }
        .padding(12)
        .background(isOn ? Theme.accent.opacity(0.22) : Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { if isOn { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent, lineWidth: 1.5) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .task(id: at < now.addingTimeInterval(-60)) {
            guard at < now, channel.catchup != nil, model.guide.programmes(for: channel, from: at, to: at.addingTimeInterval(1)).isEmpty else { return }
            // Laisse passer un défilement rapide avant de solliciter le serveur.
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { await model.loadArchive(of: channel) }
        }
    }
}

/// Une chaîne seule, sur iPhone : ses jours, puis sa journée.
struct GuideChannelPage: View {
    let channel: Channel
    @State private var day: Date
    @State private var moment: Moment

    init(channel: Channel, day: Date, moment: Moment) {
        self.channel = channel
        _day = State(initialValue: day)
        _moment = State(initialValue: moment)
    }

    var body: some View {
        VStack(spacing: 8) {
            DayStrip(day: $day)
            MomentStrip(day: day, moment: $moment)
            ChannelDay(channel: channel, day: day, moment: moment, showsChannel: true)
        }
        .padding(.top, 8)
        .onChange(of: day) { date in if !Calendar.current.isDateInToday(date), moment == .now { moment = .evening } }
        .background(Theme.background)
        .navigationTitle(channel.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Toute la journée d'une chaîne, en grand, placée sur le moment choisi.
private struct ChannelDay: View {
    @EnvironmentObject private var model: AppModel
    let channel: Channel
    let day: Date
    let moment: Moment
    let showsChannel: Bool
    @State private var selected: GuideSearch.Hit?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let list = Replay.programmes(guide: model.guide, archive: model.archives[channel.id] ?? [], channel: channel, from: day, to: day.adding(days: 1), now: now)
                .filter { $0.start >= day }
            VStack(spacing: 8) {
                if showsChannel { header }
                if list.isEmpty {
                    EmptyState(icon: "calendar", title: "Pas de programme", message: "Le guide ne dit rien pour cette chaîne ce jour-là.")
                } else {
                    let time = moment.date(on: day, now: now)
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(list) { programme in
                                    ProgrammeRow(channel: channel, programme: programme, now: now, isTarget: programme.isLive(at: time)) {
                                        selected = GuideSearch.Hit(channel: channel, programme: programme)
                                    }
                                    .id(programme.id)
                                }
                            }
                            .padding(.horizontal, 12).padding(.bottom, 24)
                        }
                        .task(id: "\(channel.id)/\(day)/\(moment.rawValue)/\(list.count)") {
                            guard let target = list.last(where: { $0.start <= time }) else { return }
                            // La liste doit être posée avant qu'on la déplace ; sur Mac, il lui faut parfois un peu plus longtemps.
                            for delay in [60, 300] as [UInt64] {
                                try? await Task.sleep(nanoseconds: delay * 1_000_000)
                                guard !Task.isCancelled else { return }
                                reader.scrollTo(target.id, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .task(id: channel.id) { if channel.catchup != nil { await model.loadArchive(of: channel) } }
        .sheet(item: $selected) { ProgrammeSheet(channel: $0.channel, programme: $0.programme).environmentObject(model) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ChannelLogo(channel: channel, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).font(.title3.bold()).lineLimit(1)
                if let days = channel.catchup?.days {
                    Label(days > 1 ? "\(days) jours à revoir" : "24 heures à revoir", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline).foregroundStyle(Theme.accent)
                } else {
                    Text("Pas de replay sur cette chaîne").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Button { model.play(channel, in: model.channels(in: channel.group)) } label: { Label("Direct", systemImage: "play.fill") }
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12).padding(.top, 4)
    }
}

/// Une émission : la toucher ouvre sa fiche, le bouton de droite la lance.
private struct ProgrammeRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var premium = Premium.shared
    let channel: Channel
    let programme: Programme
    let now: Date
    var showsChannel = false
    var isTarget = false
    let open: () -> Void

    var body: some View {
        let isLive = programme.isLive(at: now)
        let canReplay = programme.end <= now && StreamResolver.canReplay(programme, on: channel, now: now)
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 14) {
                    if showsChannel { ChannelLogo(channel: channel, size: 44) } else {
                        VStack(spacing: 2) {
                            Text(programme.start.clock).font(.title3.weight(.semibold).monospacedDigit())
                            Text(programme.length).font(.caption).foregroundStyle(Theme.secondary)
                        }
                        .fixedSize().frame(width: 66)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(programme.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                        if showsChannel {
                            Text("\(programme.start.dayName), \(programme.start.clock)").font(.subheadline).lineLimit(1)
                            Text(channel.name).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                        } else if let detail = programme.subtitle ?? programme.summary ?? programme.category {
                            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(isTarget ? 2 : 1).multilineTextAlignment(.leading)
                        }
                        if isLive { ThinProgress(value: programme.progress(at: now)).frame(maxWidth: 220) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if canReplay {
                action("Revoir", premium.isActive ? "play.fill" : "lock.fill", filled: true) { model.replay(programme, on: channel) }
            } else if isLive {
                action("Regarder", "play.fill", filled: false) { model.play(channel, in: model.channels(in: channel.group)) }
            }
        }
        .padding(12)
        .background(isTarget ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .opacity(programme.end <= now && !canReplay ? 0.5 : 1)
    }

    private func action(_ title: String, _ icon: String, filled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(filled ? Color.black : Theme.accent)
                .padding(.horizontal, 12).frame(height: 38)
                .background(filled ? Theme.accent : Theme.accent.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(programme.title)")
    }
}

struct ProgrammeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var premium = Premium.shared
    @State private var reminded = false
    let channel: Channel
    let programme: Programme

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ChannelLogo(channel: channel)
                VStack(alignment: .leading) {
                    Text(channel.name).font(.subheadline).foregroundStyle(Theme.secondary)
                    Text("\(programme.start.dayName), \(programme.start.clock) à \(programme.end.clock)").font(.subheadline.monospacedDigit())
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Fermer")
            }
            Text(programme.title).font(.title2.bold())
            if let subtitle = programme.subtitle { Text(subtitle).font(.headline).foregroundStyle(Theme.secondary) }
            ScrollView {
                Text(programme.summary ?? "Pas de résumé pour ce programme.").foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if programme.isLive(at: now) {
                    Button { open { model.play(channel, in: model.channels(in: channel.group)) } } label: { Label("Regarder", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                }
                if StreamResolver.canReplay(programme, on: channel, now: now) {
                    let button = Button { open { model.replay(programme, on: channel) } } label: {
                        Label(programme.isLive(at: now) ? "Depuis le début" : "Voir le replay", systemImage: premium.isActive ? "clock.arrow.circlepath" : "lock.fill")
                    }
                    if programme.isLive(at: now) { button.buttonStyle(.bordered) } else { button.buttonStyle(.borderedProminent) }
                }
                if programme.start > now {
                    Button {
                        reminded = true
                        Task { await model.remind(programme, on: channel) }
                    } label: { Label(reminded ? "Rappel demandé" : "Me le rappeler", systemImage: "bell") }
                        .buttonStyle(.bordered).disabled(reminded)
                }
            }
            .controlSize(.large)
            if programme.end <= now, !StreamResolver.canReplay(programme, on: channel, now: now) {
                Text("Ton fournisseur n'a pas gardé cette émission.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .padding(22)
        .frame(minWidth: 320, idealWidth: 480, minHeight: 320)
        .background(Theme.surface)
        .presentationDetents([.medium, .large])
    }

    private func open(_ action: @escaping () -> Void) {
        dismiss()
        // La feuille doit être partie avant que le lecteur ne se présente.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: action)
    }
}
#endif
