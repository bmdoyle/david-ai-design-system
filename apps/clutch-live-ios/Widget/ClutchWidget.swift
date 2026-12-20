import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Timeline

struct ClutchEntry: TimelineEntry {
    let date: Date
    let games: [Game]
    let failed: Bool

    var top: Game? { games.first }

    /// Lets iOS surface the widget in Smart Stacks when a very clutch game is on.
    var relevance: TimelineEntryRelevance? {
        guard let top, top.isLive else { return TimelineEntryRelevance(score: 0) }
        return TimelineEntryRelevance(score: Float(top.clutch), duration: 15 * 60)
    }
}

struct ClutchProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClutchEntry {
        ClutchEntry(date: .now, games: Game.samples, failed: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (ClutchEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(await load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClutchEntry>) -> Void) {
        Task {
            let entry = await load()
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }

    private func load() async -> ClutchEntry {
        do {
            return ClutchEntry(date: .now, games: try await ScoreService.fetchGames(), failed: false)
        } catch {
            return ClutchEntry(date: .now, games: [], failed: true)
        }
    }
}

/// The refresh button on medium and larger widgets. Running it reloads the timeline.
struct RefreshScoresIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh Scores"
    func perform() async throws -> some IntentResult { .result() }
}

// MARK: - Views

struct ClutchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ClutchEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default: home.containerBackground(Board.ground, for: .widget)
        }
    }

    @ViewBuilder private var home: some View {
        if let top = entry.top {
            switch family {
            case .systemSmall:
                GameBoard(game: top, scoreSize: 20).widgetURL(top.url)
            case .systemMedium:
                HStack(alignment: .top, spacing: 16) {
                    Link(destination: top.url) { GameBoard(game: top, scoreSize: 26) }
                        .frame(width: 140)
                    rest(rowLimit: 3, compact: true)
                }
            default:
                VStack(alignment: .leading, spacing: 12) {
                    Link(destination: top.url) { GameBoard(game: top, scoreSize: 28) }
                        .frame(height: 122)
                    rest(rowLimit: 6, compact: false)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: family == .systemSmall ? 28 : 36))
                    .foregroundStyle(Board.amber)
                Spacer()
                Text(entry.failed ? "Scores unavailable" : "No games on")
                    .font(.headline).foregroundStyle(Board.ink)
                Text(entry.failed ? "Will retry soon" : "Back when one starts")
                    .font(.subheadline).foregroundStyle(Board.gray)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func rest(rowLimit: Int, compact: Bool) -> some View {
        let others = Array(entry.games.dropFirst().prefix(rowLimit))
        return VStack(alignment: .leading, spacing: compact ? 6 : 4) {
            HStack {
                Text(entry.games.dropFirst().contains(where: \.isLive)
                     ? "\(entry.games.count - 1) more game\(entry.games.count == 2 ? "" : "s")"
                     : "Up next")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(Board.ink)
                Spacer()
                Button(intent: RefreshScoresIntent()) {
                    Image(systemName: "arrow.clockwise").foregroundStyle(Board.gray)
                }
                .buttonStyle(.plain)
            }
            if others.isEmpty {
                Spacer()
                Text("Only game on").font(.subheadline.weight(.semibold)).foregroundStyle(Board.ink)
                Text("More when they start").font(.caption).foregroundStyle(Board.gray)
            }
            ForEach(others) { game in
                Link(destination: game.url) {
                    if compact {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.matchup)
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Board.ink).lineLimit(1)
                            HStack(spacing: 6) {
                                Text(game.league + " " + game.status()).foregroundStyle(Board.gray)
                                if game.isLive {
                                    Text("\(game.clutch)").fontWeight(.semibold)
                                        .foregroundStyle(game.isHot ? Board.amber : Board.gray)
                                }
                            }
                            .font(.caption).lineLimit(1)
                        }
                    } else {
                        GameRow(game: game).padding(.vertical, 6)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var circular: some View {
        let g = entry.top
        let live = g?.isLive == true
        return Gauge(value: Double(live ? g!.clutch : 0), in: 0...100) {
            Text("Clutch")
        } currentValueLabel: {
            Text(live ? "\(g!.clutch)" : "–")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .containerBackground(.clear, for: .widget)
    }

    private var rectangular: some View {
        let g = entry.top
        return VStack(alignment: .leading, spacing: 0) {
            Text(g.map { $0.isLive ? "Clutch \($0.clutch) · \($0.league)" : "Up next · \($0.league)" } ?? "Clutch")
                .font(.headline)
            Text(g?.matchup ?? "No live games")
            Text(g?.status() ?? "Scores soon").foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(g?.url)
        .containerBackground(.clear, for: .widget)
    }

    private var inline: some View {
        let g = entry.top
        return Text(g.map { $0.isLive ? "Clutch: \($0.matchup)" : "Next: \($0.matchup)" } ?? "Clutch: no live games")
            .containerBackground(.clear, for: .widget)
    }
}

// MARK: - Widget

struct ClutchLiveWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ClutchLiveWidget", provider: ClutchProvider()) { entry in
            ClutchWidgetView(entry: entry)
        }
        .configurationDisplayName("Clutch Live")
        .description("The closest, latest live game right now.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct ClutchWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClutchLiveWidget()
    }
}

#Preview(as: .systemMedium) {
    ClutchLiveWidget()
} timeline: {
    ClutchEntry(date: .now, games: Game.samples, failed: false)
}
