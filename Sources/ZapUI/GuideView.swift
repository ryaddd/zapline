#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Grille du guide : les chaînes à gauche, une fenêtre de temps à droite que l'on fait glisser.
struct GuideView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var premium = Premium.shared
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var vertical
    #endif
    @State private var group = AppModel.allGroup
    @State private var start = GuideView.roundedNow()
    @State private var selected: Selection?

    struct Selection: Identifiable {
        let channel: Channel
        let programme: Programme
        var id: String { "\(channel.id)@\(programme.id)" }
    }

    #if os(macOS)
    private let span: TimeInterval = 3 * 3600
    private let columnWidth: CGFloat = 170
    private let evening = 20.0
    #else
    private let span: TimeInterval = 60 * 60
    private let columnWidth: CGFloat = 66
    private let evening = 20.5
    #endif
    private let rowHeight: CGFloat = 62

    static func roundedNow() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }

    private var end: Date { start.addingTimeInterval(span) }

    var body: some View {
        // Un jour passé ne sert qu'à revoir : les chaînes non enregistrées n'y ont pas leur place.
        let list = isPastDay ? model.channels(in: group).filter { $0.catchup != nil } : model.channels(in: group)
        CategoryLayout(categories: model.channelCategories, selection: $group) {
            VStack(spacing: 0) {
                controls
                if model.guide.isEmpty, model.replayDays == 0 {
                    EmptyState(icon: "calendar.badge.exclamationmark", title: "Pas de guide TV",
                               message: "Ta source n'en fournit pas, ou il est en cours de chargement. Tu peux ajouter une adresse XMLTV en ajoutant la source.")
                } else if isPastDay, list.isEmpty {
                    EmptyState(icon: "clock.arrow.circlepath", title: "Rien à revoir ici",
                               message: "Ton fournisseur n'enregistre pas ces chaînes. Essaie une autre catégorie.")
                } else {
                    ruler
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(list) { row($0, list: list, now: context.date) }
                            }
                            .padding(.bottom, 24)
                        }
                        .id(group)
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                        move(drag.translation.width < 0 ? span / 2 : -span / 2)
                    })
                }
            }
        }
        #if DEBUG
        .onAppear {
            // `-demoReplay` ouvre la soirée d'hier, pour les captures automatiques.
            guard ProcessInfo.processInfo.arguments.contains("-demoReplay"), let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())) else { return }
            start = yesterday.addingTimeInterval(evening * 3600)
        }
        #endif
        .sheet(item: $selected) { ProgrammeSheet(channel: $0.channel, programme: $0.programme).environmentObject(model) }
    }

    private func move(_ seconds: TimeInterval) {
        withAnimation(.easeOut(duration: 0.2)) { start = start.addingTimeInterval(seconds) }
    }

    // MARK: - Choix du jour

    private var calendar: Calendar { .current }
    private var day: Date { calendar.startOfDay(for: start) }
    private var isPastDay: Bool { day < calendar.startOfDay(for: Date()) }

    private func show(_ date: Date, at hour: Double) {
        withAnimation(.easeOut(duration: 0.2)) { start = date.addingTimeInterval(hour * 3600) }
    }

    /// Un jour passé s'ouvre sur la soirée : c'est elle qu'on a le plus souvent ratée.
    private func show(_ date: Date) {
        if calendar.isDateInToday(date) { withAnimation { start = Self.roundedNow() } } else { show(date, at: evening) }
    }

    @ViewBuilder private var controls: some View {
        #if os(iOS)
        let isCompact = vertical == .compact
        #else
        let isCompact = false
        #endif
        VStack(spacing: 8) {
            if model.replayDays > 0, !isCompact { hint }
            if isCompact || columnWidth > 100 {
                HStack(spacing: 8) { days; moments.padding(.trailing, 8) }
            } else {
                days
                moments
            }
        }
        .padding(.bottom, 6)
    }

    private var hint: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Tu as raté une émission ?").font(.subheadline.weight(.semibold))
                Text("Choisis un jour, puis touche ce que tu veux revoir.").font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            if !premium.isActive {
                Button { model.offer = .replay } label: {
                    Label("Premium", systemImage: "lock.fill").font(.caption.weight(.semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 28).background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.26), Theme.surface], startPoint: .leading, endPoint: .trailing))
        }
        .padding(.horizontal, 8)
    }

    private var days: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(-model.replayDays...3, id: \.self) { offset in
                        if let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date())) {
                            dayButton(date, isPast: offset < 0).id(date)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .onAppear { reader.scrollTo(day, anchor: .center) }
            .onChange(of: day) { date in withAnimation { reader.scrollTo(date, anchor: .center) } }
        }
    }

    private func dayButton(_ date: Date, isPast: Bool) -> some View {
        let isOn = date == day
        let name = calendar.isDateInToday(date) ? "Aujourd'hui" : calendar.isDateInYesterday(date) ? "Hier"
            : calendar.isDateInTomorrow(date) ? "Demain" : date.formatted(.dateTime.weekday(.abbreviated).day()).capitalized
        return Button { show(date) } label: {
            HStack(spacing: 5) {
                if isPast { Image(systemName: "clock.arrow.circlepath").font(.caption.weight(.bold)).foregroundStyle(isOn ? Color.black : Theme.accent) }
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(isOn ? Color.black : Color.white)
            .padding(.horizontal, 12).frame(height: 38)
            .background(isOn ? Theme.accent : Theme.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var moments: some View {
        let hour = calendar.component(.hour, from: start)
        return HStack(spacing: 2) {
            control("chevron.left", "Plus tôt") { move(-span / 2) }
            moment("Matin", isOn: (5..<12).contains(hour)) { show(day, at: 8) }
            moment("Après-midi", isOn: (12..<18).contains(hour)) { show(day, at: 13) }
            moment("Soirée", isOn: hour >= 18) { show(day, at: evening) }
            control("chevron.right", "Plus tard") { move(span / 2) }
        }
    }

    private func moment(_ title: String, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(isOn ? .bold : .regular)).foregroundStyle(isOn ? Theme.accent : Theme.secondary)
                .fixedSize().padding(.horizontal, 10).frame(height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 40, height: 36).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private var ruler: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: columnWidth, height: 1)
            ForEach(0..<Int(span / 1800), id: \.self) { step in
                Text(start.addingTimeInterval(Double(step) * 1800).clock)
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
    }

    private func row(_ channel: Channel, list: [Channel], now: Date) -> some View {
        HStack(spacing: 6) {
            Button { model.play(channel, in: list) } label: {
                HStack(spacing: 8) {
                    ChannelLogo(channel: channel, size: columnWidth > 100 ? 40 : 34)
                    #if os(macOS)
                    Text(channel.name).font(.subheadline.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 0)
                    #endif
                }
                .frame(width: columnWidth - 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Regarder \(channel.name)")
            GeometryReader { proxy in
                let scale = proxy.size.width / span
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6).fill(Theme.surface.opacity(0.5))
                    ForEach(Replay.programmes(guide: model.guide, archive: model.archives[channel.id] ?? [], channel: channel, from: start, to: end, now: now)) { programme in
                        let from = max(programme.start, start)
                        let width = min(programme.end, end).timeIntervalSince(from) * scale
                        cell(programme, channel: channel, width: width, now: now)
                            .frame(width: max(2, width - 3), height: rowHeight)
                            .offset(x: from.timeIntervalSince(start) * scale)
                    }
                    if now > start, now < end {
                        Rectangle().fill(Theme.accent).frame(width: 2, height: rowHeight)
                            .offset(x: now.timeIntervalSince(start) * scale)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: rowHeight)
            .clipped()
        }
        .padding(.horizontal, 8)
        .task(id: start) {
            guard start < now, channel.catchup != nil, model.guide.programmes(for: channel, from: start, to: end).isEmpty else { return }
            // Laisse passer un défilement rapide avant de solliciter le serveur.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { await model.loadArchive(of: channel) }
        }
    }

    private func cell(_ programme: Programme, channel: Channel, width: CGFloat, now: Date) -> some View {
        let isLive = programme.isLive(at: now)
        let canReplay = StreamResolver.canReplay(programme, on: channel, now: now)
        let isPast = programme.end <= now
        return Button { selected = Selection(channel: channel, programme: programme) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(programme.title).font(.subheadline.weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    if canReplay { Image(systemName: isPast ? "play.circle.fill" : "clock.arrow.circlepath").foregroundStyle(Theme.accent) }
                    Text(programme.start.clock).monospacedDigit().foregroundStyle(Theme.secondary)
                    if canReplay, isPast, width > 120 { Text("Revoir").fontWeight(.semibold).foregroundStyle(Theme.accent) }
                }
                .font(.caption2).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(canReplay && isPast ? Theme.accent.opacity(0.17) : isLive ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .opacity(isPast && !canReplay ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(canReplay && isPast ? "\(programme.title), Revoir, \(programme.start.clock)" : "\(programme.title), \(programme.start.clock)")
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
                    Text("\(dayName)\(programme.start.clock) à \(programme.end.clock)").font(.subheadline.monospacedDigit())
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

    private var dayName: String {
        if Calendar.current.isDateInToday(programme.start) { return "" }
        if Calendar.current.isDateInYesterday(programme.start) { return "Hier, " }
        return programme.start.formatted(.dateTime.weekday(.wide).day()).capitalized + ", "
    }

    private func open(_ action: @escaping () -> Void) {
        dismiss()
        // La feuille doit être partie avant que le lecteur ne se présente.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: action)
    }
}
#endif
