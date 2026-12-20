import Foundation

/// Fetches public scoreboards and ranks games: live games by clutch rating, then upcoming games by start time.
enum ScoreService {
    static let base = URL(string: "https://site.api.espn.com/apis/site/v2/sports/")!

    enum ServiceError: LocalizedError {
        case allLeaguesFailed
        var errorDescription: String? { "Couldn't reach the scoreboard. Check your connection and try again." }
    }

    static func fetchGames(now: Date = .now, session: URLSession = .shared) async throws -> [Game] {
        // ESPN's day runs on Eastern time; late West Coast games still belong to the evening before.
        let today = now.addingTimeInterval(-6 * 3600)
        var games = try await slates(on: today, session: session)
        if !games.contains(where: { $0.state != .post }) {
            games = try await slates(on: today.addingTimeInterval(24 * 3600), session: session)
        }
        let live = games.filter(\.isLive).sorted { $0.clutch > $1.clutch }
        let next = games
            .filter { $0.state == .pre && $0.start > now.addingTimeInterval(-2 * 3600) }
            .sorted { $0.start < $1.start }
        return Array((live + next).prefix(20))
    }

    /// Every league's games for one day. A league that fails is skipped; only all failing is an error.
    private static func slates(on day: Date, session: URLSession) async throws -> [Game] {
        let stamp = dayStamp(day)
        let results = await withTaskGroup(of: [Game]?.self, returning: [[Game]?].self) { group in
            for league in League.all {
                group.addTask { try? await slate(league, stamp: stamp, session: session) }
            }
            var collected: [[Game]?] = []
            for await result in group { collected.append(result) }
            return collected
        }
        if results.allSatisfy({ $0 == nil }) { throw ServiceError.allLeaguesFailed }
        return results.compactMap { $0 }.flatMap { $0 }
    }

    private static func slate(_ league: League, stamp: String, session: URLSession) async throws -> [Game] {
        var components = URLComponents(url: base.appendingPathComponent(league.path + "/scoreboard"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "dates", value: stamp)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let board = try JSONDecoder().decode(ESPNScoreboard.self, from: data)
        return (board.events ?? []).compactMap { game(from: $0, league: league) }
    }

    private static func dayStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }

    static func game(from e: ESPNEvent, league L: League) -> Game? {
        guard let id = e.id?.value,
              let competitors = e.competitions?.first?.competitors,
              let a = competitors.first(where: { $0.homeAway == "away" }),
              let h = competitors.first(where: { $0.homeAway == "home" }) else { return nil }

        let type = e.status?.type
        let state = GameState(rawValue: type?.state ?? "") ?? .pre
        let awayScore = Int(a.score?.value ?? "") ?? 0
        let homeScore = Int(h.score?.value ?? "") ?? 0
        let period = e.status?.period ?? 0
        let clock = e.status?.clock ?? 0

        var clutch = 0
        var detail = ""
        if state == .live {
            clutch = Game.clutchRating(league: L, period: period, clock: clock, awayScore: awayScore, homeScore: homeScore)
            let name = period > L.periods ? "OT" : "\(L.mark)\(period)"
            if clock > 0 {
                detail = name + " " + (e.status?.displayClock ?? "")
            } else if (type?.shortDetail ?? "").localizedCaseInsensitiveContains("half") {
                detail = "Half"
            } else {
                detail = period > 0 ? "End " + name : "Live"
            }
        }

        let link = (e.links ?? []).compactMap(\.href).first { $0.hasPrefix("https://") }
        let url = link.flatMap(URL.init(string:)) ?? URL(string: "https://www.espn.com/")!

        return Game(id: id, league: L.code, away: abbreviation(a), home: abbreviation(h),
                    awayScore: awayScore, homeScore: homeScore, state: state,
                    start: parseDate(e.date), clutch: clutch, detail: detail, url: url)
    }

    private static func abbreviation(_ c: ESPNCompetitor) -> String {
        String((c.team?.abbreviation ?? c.team?.shortDisplayName ?? "?").prefix(5))
    }

    /// ESPN dates usually omit seconds ("2026-12-20T00:30Z").
    static func parseDate(_ s: String?) -> Date {
        guard let s else { return .distantPast }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
        return f.date(from: s) ?? .distantPast
    }
}

// MARK: - ESPN scoreboard payload (only the fields we use; everything optional)

struct ESPNScoreboard: Decodable { let events: [ESPNEvent]? }

struct ESPNEvent: Decodable {
    let id: FlexibleString?
    let date: String?
    let status: ESPNStatus?
    let competitions: [ESPNCompetition]?
    let links: [ESPNLink]?
}

struct ESPNStatus: Decodable {
    let clock: Double?
    let displayClock: String?
    let period: Int?
    let type: ESPNStatusType?
}

struct ESPNStatusType: Decodable {
    let state: String?
    let shortDetail: String?
}

struct ESPNCompetition: Decodable { let competitors: [ESPNCompetitor]? }

struct ESPNCompetitor: Decodable {
    let homeAway: String?
    let score: FlexibleString?
    let team: ESPNTeam?
}

struct ESPNTeam: Decodable {
    let abbreviation: String?
    let shortDisplayName: String?
}

struct ESPNLink: Decodable { let href: String? }

/// Accepts a JSON string or number, so a format change on one field can't break the whole payload.
struct FlexibleString: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(Int(d)) }
        else { value = "" }
    }
}
