import SwiftUI

/// First-run onboarding (docs/DESIGN.md §3): three screens, each skippable.
/// Shown once — the UserDefaults flag keeps it away after the first run.
/// Return moves to the next screen, Escape skips; page changes respect Reduce Motion.
struct OnboardingView: View {
    let onFinished: () -> Void

    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct Page {
        let symbol: String
        let title: LocalizedStringKey
        let body: LocalizedStringKey
    }

    // Texts of docs/mockups/20-welcome.png, 21-team.png and 22-start.png.
    private static let pages: [Page] = [
        Page(
            symbol: "apple.terminal",
            title: "See what’s running",
            body: "Track processes, ports and resource use alongside your terminal. See which agents need your input."
        ),
        Page(
            symbol: "person.3",
            title: "Bring agents together",
            body: "Give agents roles and let them share updates in a room. Pause one agent or the entire room at any time."
        ),
        Page(
            symbol: "folder.badge.plus",
            title: "Start a project",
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
                .frame(width: 460, height: 250)

            pageDots

            Spacer(minLength: 0)

            controls
        }
        .padding(DesignTokens.Spacing.xl)
        .frame(width: 560, height: 460)
        .background(alignment: .top) {
            // The soft accent glow behind the symbol; plain surface with Reduce Transparency.
            if !reduceTransparency {
                RadialGradient(colors: [Color.accentColor.opacity(0.18), .clear],
                               center: .center, startRadius: 0, endRadius: 200)
                    .frame(width: 420, height: 320)
                    .offset(y: 10)
                    .accessibilityHidden(true)
            }
        }
    }

    private var pageContent: some View {
        VStack(spacing: DesignTokens.Spacing.md) {
            Image(systemName: Self.pages[page].symbol)
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(.tint)
                .frame(height: 80)
                .padding(.bottom, DesignTokens.Spacing.sm)
                .accessibilityHidden(true)
            Text(Self.pages[page].title)
                .font(.system(size: DesignTokens.TextSize.display, weight: .semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(Self.pages[page].body)
                .font(.system(size: DesignTokens.TextSize.body))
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
            Button(page < Self.pages.count - 1 ? "Next" : "Get started") {
                advance()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .frame(minWidth: 140)
        }
        .controlSize(.large)
        .frame(width: 480)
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