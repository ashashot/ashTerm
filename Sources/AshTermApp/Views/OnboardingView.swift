import SwiftUI

/// First-run onboarding (docs/DESIGN.md §3): three screens, each skippable.
/// Shown once — the UserDefaults flag keeps it away after the first run.
/// Return moves to the next screen, Escape skips; page changes respect Reduce Motion.
struct OnboardingView: View {
    let onFinished: () -> Void

    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Page {
        let symbol: String
        let title: String
        let body: String
    }

    private static let pages: [Page] = [
        Page(
            symbol: "eye",
            title: "ashTerm sees what runs in your terminal",
            body: "Processes, resources, ports, git — and your AI agents. See what's working, what it costs, and who's waiting for you, at a glance."
        ),
        Page(
            symbol: "person.3",
            title: "Run a room of agents",
            body: "Give each agent a role and let them work together. They mail each other through the app, and every room has a lead. Pause any of them without spending tokens."
        ),
        Page(
            symbol: "folder.badge.plus",
            title: "Open a folder or start a project",
            body: "Open a project folder to see its sessions, or create a new project and launch your first agent."
        ),
    ]

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.lg) {
            Spacer(minLength: 0)

            // A fixed-height frame keeps the dots and buttons from jumping
            // while the text of the three screens differs in length.
            pageContent
                .id(page)
                .transition(.opacity)
                .frame(width: 440, height: 220)

            pageDots

            Spacer(minLength: 0)

            controls
        }
        .padding(DesignTokens.Spacing.xl)
        .frame(width: 520)
    }

    private var pageContent: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Image(systemName: Self.pages[page].symbol)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.tint)
                .frame(height: 52)
                .accessibilityHidden(true)
            Text(Self.pages[page].title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(Self.pages[page].body)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The active dot is both larger and accent-coloured, so the current page
    /// never rides on colour alone.
    private var pageDots: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            ForEach(Self.pages.indices, id: \.self) { index in
                Circle()
                    .fill(index == page ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: index == page ? 8 : 6, height: index == page ? 8 : 6)
            }
        }
        .animation(DesignTokens.Motion.statusFade(reduceMotion: reduceMotion), value: page)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack {
            Button("Skip", action: onFinished)
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(page < Self.pages.count - 1 ? "Next" : "Get Started") {
                advance()
            }
            .keyboardShortcut(.defaultAction)
        }
        .frame(width: 440)
    }

    private func advance() {
        guard page < Self.pages.count - 1 else {
            onFinished()
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            page += 1
        }
    }
}