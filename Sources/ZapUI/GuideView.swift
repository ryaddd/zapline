#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Grille du guide : les chaînes à gauche, une fenêtre de temps à droite que l'on fait glisser.
struct GuideView: View {
    @EnvironmentObject private var model: AppModel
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
    #else
    private let span: TimeInterval = 60 * 60
    private let columnWidth: CGFloat = 66
    #endif
    private let rowHeight: CGFloat = 62

    static func roundedNow() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 1800).rounded(.down) * 1800)
    }

    private var end: Date { start.addingTimeInterval(span) }

    var body: some View {
        let list = model.channels(in: group)
        CategoryLayout(categories: model.channelCategories, selection: $group) {
            VStack(spacing: 0) {
                controls
                if model.guide.isEmpty {
                    EmptyState(icon: "calendar.badge.exclamationmark", title: "Pas de guide TV",
                               message: "Ta source n'en fournit pas, ou il est en cours de chargement. Tu peux ajouter une adresse XMLTV en ajoutant la source.")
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
        .sheet(item: $selected) { ProgrammeSheet(channel: $0.channel, programme: $0.programme).environmentObject(model) }
    }

    private func move(_ seconds: TimeInterval) {
        withAnimation(.easeOut(duration: 0.2)) { start = start.addingTimeInterval(seconds) }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            control("chevron.left.2", "Jour précédent") { move(-86_400) }
            control("chevron.left", "Plus tôt") { move(-span / 2) }
            Button { withAnimation { start = Self.roundedNow() } } label: {
                Text(start.formatted(.dateTime.weekday(columnWidth > 100 ? .wide : .abbreviated).day().month())).font(.subheadline.weight(.semibold))
                    .frame(minWidth: columnWidth > 100 ? 150 : 88, minHeight: 40)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Revenir à maintenant")
            control("chevron.right", "Plus tard") { move(span / 2) }
            control("chevron.right.2", "Jour suivant") { move(86_400) }
        }
        .padding(.bottom, 4)
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: columnWidth > 100 ? 40 : 34, height: 40).contentShape(Rectangle()) }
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
                    ForEach(model.guide.programmes(for: channel, from: start, to: end)) { programme in
                        let from = max(programme.start, start)
                        let width = min(programme.end, end).timeIntervalSince(from) * scale
                        cell(programme, channel: channel, now: now)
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
    }

    private func cell(_ programme: Programme, channel: Channel, now: Date) -> some View {
        Button { selected = Selection(channel: channel, programme: programme) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(programme.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(programme.start.clock).font(.caption2.monospacedDigit()).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(programme.isLive(at: now) ? Theme.raised : Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .opacity(programme.end < now && !StreamResolver.canReplay(programme, on: channel, now: now) ? 0.45 : 1)
        }
        .buttonStyle(.plain)
    }
}

struct ProgrammeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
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
                    Text("\(programme.start.clock) à \(programme.end.clock)").font(.subheadline.monospacedDigit())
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
                    Button { open { model.replay(programme, on: channel) } } label: {
                        Label(programme.isLive(at: now) ? "Depuis le début" : "Voir le replay", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.bordered)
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
