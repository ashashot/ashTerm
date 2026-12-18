import SwiftUI

/// Design tokens of the app (docs/DESIGN.md §1): semantic colors, the spacing grid,
/// corner radii and motion. Views take their values from here instead of raw system
/// colors or magic numbers, so the whole product looks like one piece.
enum DesignTokens {
    // MARK: - Colors

    /// What an agent of a room is doing. The meaning never rides on color alone:
    /// every status pairs the color with an icon and a word (RoomStatusBadge).
    enum Status {
        static let working = Color.green
        static let waiting = Color.purple
        static let attention = Color.orange
        static let paused = Color.yellow
        static let closed = Color(nsColor: .tertiaryLabelColor)
    }

    /// Errors and destructive actions.
    static let danger = Color.red
    /// Secondary text.
    static let textSecondary = Color.secondary

    /// The color of a room activity.
    static func color(of activity: RoomActivity) -> Color {
        StatusStyle(activity).color
    }

    /// Word, symbol and color of a status (docs/mockups/34-states.png). The six states of 2.0:
    /// Working, Needs you, Waiting for input, Paused, Exited, Not running.
    struct StatusStyle: Equatable {
        private let titleResource: LocalizedStringResource
        var title: String { InterfaceLanguage.current.text(titleResource) }
        let symbol: String
        let color: Color

        static let working = StatusStyle(title: "Working", symbol: "waveform", color: Status.working)
        static let needsYou = StatusStyle(title: "Needs you", symbol: "exclamationmark.circle.fill", color: Status.attention)
        static let waiting = StatusStyle(title: "Waiting for input", symbol: "clock", color: Status.waiting)
        static let paused = StatusStyle(title: "Paused", symbol: "pause.fill", color: Status.paused)
        static let exited = StatusStyle(title: "Exited", symbol: "stop.circle", color: Status.closed)
        static let notRunning = StatusStyle(title: "Not running", symbol: "circle.dashed", color: Status.closed)

        init(title: LocalizedStringResource, symbol: String, color: Color) {
            self.titleResource = title
            self.symbol = symbol
            self.color = color
        }

        init(_ activity: RoomActivity) {
            self = switch activity {
            case .working: .working
            case .waitingForTask: .waiting
            case .needsAttention: .needsYou
            case .paused: .paused
            case .idle: .exited
            case .closed: .notRunning
            }
        }

        init(_ status: SessionStatus) {
            self = switch status {
            case .working: .working
            case .waitingForInput: .waiting
            case .needsAttention: .needsYou
            }
        }
    }

    // MARK: - Typography

    /// SF Pro sizes of 2.0 (docs/mockups/SPEC-2.0.md): regular text, medium labels, semibold headings.
    enum TextSize {
        static let caption: CGFloat = 12
        static let metadata: CGFloat = 13
        static let control: CGFloat = 14
        static let body: CGFloat = 15
        static let emphasizedRow: CGFloat = 16
        static let section: CGFloat = 18
        static let page: CGFloat = 24
        static let display: CGFloat = 26
    }

    // MARK: - Spacing

    /// The 4 pt grid everything is built on.
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32

        /// Inner padding of a card.
        static let cardPadding: CGFloat = 12
        /// Distance between cards.
        static let cardGap: CGFloat = 12
        /// One nesting level in lists.
        static let nesting: CGFloat = 8
        /// Around the terminal grid, on every side.
        static let terminalInset: CGFloat = 16
        /// Sidebar rows: one line, or a title with a status line under it.
        static let sidebarRow: CGFloat = 36
        static let sidebarRowWithSubtitle: CGFloat = 56
    }

    // MARK: - Corner radii

    enum Radius {
        /// Cards and buttons.
        static let card: CGFloat = 10
        /// Badges and inner elements.
        static let badge: CGFloat = 6
    }

    // MARK: - Motion

    enum Motion {
        /// A status change is a short fade, or none at all.
        static let statusFade: Double = 0.15

        /// The animation for a status change; nil when the user asked for less motion.
        static func statusFade(reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .easeInOut(duration: statusFade)
        }
    }
}