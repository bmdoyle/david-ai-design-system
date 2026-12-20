import SwiftUI

/// Arena scoreboard palette: near-black board, amber score digits.
enum Board {
    static let ground = Color(hex: 0x12151C)
    static let well = Color(hex: 0x1F2430)
    static let ink = Color(hex: 0xF5F6F8)
    static let gray = Color(hex: 0xF5F6F8).opacity(0.72)
    static let muted = Color(hex: 0xF5F6F8).opacity(0.62)
    static let amber = Color(hex: 0xFFB020)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// A team's code beside its score in amber digits.
struct TeamLine: View {
    let code: String
    let score: Int
    let size: CGFloat
    let showScore: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(code)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Board.ink)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showScore {
                Text("\(score)")
                    .font(.system(size: size, weight: .bold).monospacedDigit())
                    .foregroundStyle(Board.amber)
                    .contentTransition(.numericText())
            }
        }
    }
}

/// A heat meter that fills with the clutch rating.
struct ClutchMeter: View {
    let value: Int

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Board.ink.opacity(0.18))
                Capsule().fill(Board.amber)
                    .frame(width: max(0, geo.size.width * CGFloat(value) / 100))
            }
        }
        .frame(height: 6)
        .accessibilityLabel("Clutch rating \(value) of 100")
    }
}

/// The hero board for the top game.
struct GameBoard: View {
    let game: Game
    var scoreSize: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(game.league + " " + (game.isLive ? game.detail : "up next"))
                .font(.subheadline)
                .foregroundStyle(Board.gray)
                .lineLimit(1)
            VStack(spacing: scoreSize > 17 ? 8 : 4) {
                TeamLine(code: game.away, score: game.awayScore, size: scoreSize, showScore: game.isLive)
                TeamLine(code: game.home, score: game.homeScore, size: scoreSize, showScore: game.isLive)
            }
            .padding(.top, scoreSize > 20 ? 6 : 4)
            Spacer(minLength: 8)
            if game.isLive {
                HStack(spacing: 8) {
                    Text("Clutch \(game.clutch)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Board.amber)
                        .fixedSize()
                    ClutchMeter(value: game.clutch)
                }
            } else {
                Text(game.status())
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Board.gray)
            }
        }
    }
}

/// One line per game: matchup, status, clutch.
struct GameRow: View {
    let game: Game

    var body: some View {
        HStack(spacing: 8) {
            Text(game.matchup)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Board.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(game.status())
                .font(.footnote)
                .foregroundStyle(Board.gray)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
            Text(game.isLive ? "\(game.clutch)" : game.league)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(game.isLive ? (game.isHot ? Board.amber : Board.gray) : Board.muted)
                .frame(width: 36, alignment: .trailing)
        }
    }
}
