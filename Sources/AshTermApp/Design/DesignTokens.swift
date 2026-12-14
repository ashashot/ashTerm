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
        switch activity {
        case .working: Status.working
        case .waitingForTask: Status.waiting
        case .needsAttention: Status.attention
        case .paused: Status.paused
        case .idle: textSecondary
        case .closed: Status.closed
        }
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