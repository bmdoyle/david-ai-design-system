import SwiftUI
import WidgetKit

@main
struct ClutchLiveApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .tint(Board.amber)
        }
    }
}

@MainActor
@Observable
final class ScoreboardModel {
    var games: [Game] = []
    var lastUpdated: Date?
    var errorMessage: String?
    var isLoading = false

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            games = try await ScoreService.fetchGames()
            lastUpdated = .now
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ContentView: View {
    @State private var model = ScoreboardModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let top = model.games.first {
                        Link(destination: top.url) {
                            GameBoard(game: top, scoreSize: 40)
                                .frame(height: 190)
                                .padding(20)
                                .background(Board.well, in: RoundedRectangle(cornerRadius: 22))
                        }
                        .buttonStyle(.plain)

                        LeagueCounts(games: model.games, top: top)

                        if model.games.count > 1 {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(model.games.dropFirst().contains(where: \.isLive) ? "More games" : "Up next")
                                    .font(.headline)
                                    .foregroundStyle(Board.ink)
                                    .padding(.bottom, 8)
                                ForEach(model.games.dropFirst()) { game in
                                    Link(destination: game.url) { GameRow(game: game).padding(.vertical, 12) }
                                        .buttonStyle(.plain)
                                    Divider().overlay(Board.ink.opacity(0.08))
                                }
                            }
                        }
                    } else {
                        EmptyBoard(loaded: model.lastUpdated != nil, error: model.errorMessage)
                    }

                    if let updated = model.lastUpdated {
                        Text("Updated \(updated.formatted(date: .omitted, time: .shortened)) · Scores via ESPN")
                            .font(.caption)
                            .foregroundStyle(Board.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding()
            }
            .background(Board.ground.ignoresSafeArea())
            .navigationTitle("Clutch Live")
            .toolbarBackground(Board.ground, for: .navigationBar)
            .refreshable {
                await model.refresh()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        // Poll every minute while the app is in the foreground.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        // Widget taps arrive here with the game's ESPN link; hand it to Safari.
        .onOpenURL { url in
            if url.scheme == "https" { openURL(url) }
        }
    }
}

private struct LeagueCounts: View {
    let games: [Game]
    let top: Game

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Live by league").font(.subheadline).foregroundStyle(Board.gray)
            HStack(spacing: 8) {
                ForEach(League.all, id: \.code) { league in
                    let n = games.filter { $0.isLive && $0.league == league.code }.count
                    VStack(alignment: .leading, spacing: 2) {
                        Text(league.code).font(.caption).foregroundStyle(Board.gray)
                        Text("\(n)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(top.isLive && top.league == league.code ? Board.amber : (n > 0 ? Board.ink : Board.muted))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Board.well, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}

private struct EmptyBoard: View {
    let loaded: Bool
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 40))
                .foregroundStyle(Board.amber)
            Text(error != nil ? "Scores unavailable" : loaded ? "No games on" : "Checking scores")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Board.ink)
            Text(error ?? (loaded ? "Back when one starts" : "One moment"))
                .font(.subheadline)
                .foregroundStyle(Board.gray)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Board.well, in: RoundedRectangle(cornerRadius: 22))
    }
}

#Preview {
    ContentView()
        .preferredColorScheme(.dark)
}
