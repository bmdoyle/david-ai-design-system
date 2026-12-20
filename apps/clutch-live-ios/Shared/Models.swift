import Foundation

/// A league Clutch Live watches. `periods` × `periodMinutes` is a full game;
/// `scale` is the score margin at which a game stops being clutch.
struct League: Hashable, Sendable {
    let path: String
    let code: String
    let periods: Int
    let periodMinutes: Int
    let scale: Double
    let mark: String

    static let all: [League] = [
        League(path: "basketball/nba", code: "NBA", periods: 4, periodMinutes: 12, scale: 15, mark: "Q"),
        League(path: "hockey/nhl", code: "NHL", periods: 3, periodMinutes: 20, scale: 3, mark: "P"),
        League(path: "football/nfl", code: "NFL", periods: 4, periodMinutes: 15, scale: 17, mark: "Q"),
        League(path: "football/college-football", code: "CFB", periods: 4, periodMinutes: 15, scale: 17, mark: "Q"),
        League(path: "basketball/mens-college-basketball", code: "CBB", periods: 2, periodMinutes: 20, scale: 15, mark: "H"),
    ]
}

enum GameState: String, Codable, Sendable {
    case pre
    case live = "in"
    case post
}

struct Game: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let league: String
    let away: String
    let home: String
    let awayScore: Int
    let homeScore: Int
    let state: GameState
    let start: Date
    /// 0–100: how close the score is, times how late the game is. Overtime adds a little.
    let clutch: Int
    /// "Q4 2:31", "Half", "End P2", "OT 0:45"…
    let detail: String
    let url: URL

    var isLive: Bool { state == .live }
    var isHot: Bool { clutch >= 50 }

    var matchup: String {
        isLive ? "\(away) \(awayScore)–\(homeScore) \(home)" : "\(away) @ \(home)"
    }

    /// Live detail, or the start time ("7:30 PM", or "Sat 7:30 PM" when not today).
    func status(now: Date = .now) -> String {
        if isLive { return detail }
        let time = start.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(start, inSameDayAs: now) { return time }
        return start.formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }
}

extension Game {
    /// Clutch rating, ported 1:1 from the Clutch Live widget.
    static func clutchRating(league L: League, period: Int, clock: Double, awayScore: Int, homeScore: Int) -> Int {
        let full = Double(L.periods * L.periodMinutes * 60)
        let len = Double(L.periodMinutes * 60)
        let overtime = period > L.periods
        let done = overtime ? full : min(full, max(0, Double(period - 1) * len + (len - clock)))
        let late = 0.2 + 0.8 * pow(done / full, 2)
        let close = max(0, 1 - Double(abs(awayScore - homeScore)) / L.scale)
        return Int((100 * min(1, close * late + (overtime ? 0.1 : 0))).rounded())
    }

    static let samples: [Game] = [
        Game(id: "1", league: "NBA", away: "BOS", home: "LAL", awayScore: 108, homeScore: 110, state: .live,
             start: .now.addingTimeInterval(-7200), clutch: 91, detail: "Q4 1:12", url: URL(string: "https://www.espn.com/")!),
        Game(id: "2", league: "NHL", away: "NYR", home: "TOR", awayScore: 2, homeScore: 2, state: .live,
             start: .now.addingTimeInterval(-5400), clutch: 74, detail: "P3 6:40", url: URL(string: "https://www.espn.com/")!),
        Game(id: "3", league: "NFL", away: "KC", home: "BUF", awayScore: 17, homeScore: 24, state: .live,
             start: .now.addingTimeInterval(-6000), clutch: 48, detail: "Q3 4:02", url: URL(string: "https://www.espn.com/")!),
        Game(id: "4", league: "CBB", away: "DUKE", home: "UNC", awayScore: 0, homeScore: 0, state: .pre,
             start: .now.addingTimeInterval(3600), clutch: 0, detail: "", url: URL(string: "https://www.espn.com/")!),
    ]
}
