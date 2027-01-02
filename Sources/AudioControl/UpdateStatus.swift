import SwiftUI

/// The version and everything about updates: looking for one, the offer, the progress and how it went. It's all the same piece of
/// glass, which grows and shrinks with what it has to say, and the window along with it.
struct UpdateStatus: View {
    let updater: Updater
    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isOnGlass) private var isInMenuBar

    /// Whether the window grows along with a height that's animated. In macOS 15 it may stay as it was, and cut off what doesn't fit.
    private var windowFollows: Bool {
        if #available(macOS 26, *) { !isInMenuBar } else { false }
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { new in
                withAnimation(windowFollows && !reduceMotion && height != nil ? .smooth(duration: 0.35) : nil) { height = new }
            }
            .frame(height: height, alignment: .top)
            .card(color)
            .animation(.easeOut(duration: 0.25), value: color)
    }

    private var content: some View {
        ZStack(alignment: .topLeading) {
            switch updater.state {
            case .idle, .checking, .upToDate:
                HStack {
                    Text("Version \(Updater.version)")
                    Spacer()
                    answer
                }
                .frame(minHeight: 24)
                .transition(.turn)
            case .available(let release), .updating(let release, _):
                VStack(alignment: .leading, spacing: 10) {
                    Text(release.offer()).tint(linkColor)
                    UpdateButton(progress: progress, animates: !reduceMotion) { Task { await updater.install(release) } }
                }
                .transition(.turn)
            case .failed(let problem, _):
                VStack(alignment: .leading, spacing: 10) {
                    Text(problem)
                    HStack {
                        Button("Try Again") { Task { await updater.tryAgain() } }
                        Button("Open Download Page") { NSWorkspace.shared.open(Updater.downloadPage) }
                    }
                }
                .transition(.turn)
            case .updated:
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(Updater.welcomeText()).tint(linkColor)
                }
                .frame(minHeight: 24)
                .transition(.turn)
            }
        }
        .animation(.default, value: color)  // the transitions have their own, but need to be asked for
    }

    @ViewBuilder private var answer: some View {
        ZStack(alignment: .trailing) {
            switch updater.state {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.quiet)
                }
                .transition(.turn)
            case .upToDate:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("You’re up to date").foregroundStyle(.quiet)
                }
                .accessibilityElement(children: .combine)
                .transition(.turn)
            default:
                Button("Check for Updates") { Task { await updater.check() } }.transition(.turn)
            }
        }
        .animation(.default, value: updater.state)
    }

    /// Lighter than macOS's own, which is hard to read on tinted glass. Only for the text, as buttons would be filled with it.
    private var linkColor: Color { Color(nsColor: .linkColor).mix(with: .primary, by: 0.35) }

    private var progress: Double? { if case .updating(_, let part) = updater.state { part } else { nil } }

    private var color: Color {
        switch updater.state {
        case .idle, .checking, .upToDate: .noTint
        case .available, .updating: .accentColor.opacity(0.15)
        case .failed: .yellow.opacity(0.15)
        case .updated: .green.opacity(0.15)
        }
    }
}

private extension AnyTransition {
    /// One text makes way before the next one comes, so they're never on top of each other.
    static let turn = asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.05)), removal: .opacity.animation(.easeOut(duration: 0.1)))
}

/// A piece of glass. Once it's clicked, it draws together into a drop, which stretches back to its full width as the work gets done.
private struct UpdateButton: View {
    /// From 0 to 1, or nil if it's still a button.
    let progress: Double?
    let animates: Bool
    let action: () -> Void

    var body: some View {
        Button("Update and Relaunch", action: action)
            .buttonStyle(Style(progress: progress, animates: animates))
            .allowsHitTesting(progress == nil)  // if it were disabled, the glass would lose its color
            .accessibilityRepresentation {
                if let progress {
                    ProgressView("Updating…", value: progress)
                } else {
                    Button("Update and Relaunch", action: action)
                }
            }
    }

    private struct Style: ButtonStyle {
        let progress: Double?
        let animates: Bool
        private static let height: CGFloat = 30

        func makeBody(configuration: Configuration) -> some View {
            GeometryReader { space in
                let width = Self.height + (space.size.width - Self.height) * (progress ?? 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).opacity(progress == nil ? 0 : 1)
                    Color.clear.frame(width: width).glass(.accentColor, in: .capsule)
                    Group {
                        configuration.label.modifier(OnAccent())
                            .opacity(progress == nil ? 1 : 0)
                            .animation(.easeOut(duration: 0.1), value: progress == nil)
                        ZStack {
                            Text("Updating…")
                            // Another color where the glass is.
                            Text("Updating…").modifier(OnAccent())
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .mask(alignment: .leading) { Rectangle().frame(width: width) }
                        }
                        .opacity(progress == nil ? 0 : 1)
                        .animation(.easeOut(duration: 0.2).delay(0.1), value: progress == nil)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .animation(animates ? .smooth(duration: 0.45) : nil, value: width)
            }
            .frame(height: Self.height)
            .fontWeight(.medium)
            .brightness(configuration.isPressed ? -0.1 : 0)
            .scaleEffect(configuration.isPressed && animates ? 0.98 : 1)
            .animation(animates ? .spring(duration: 0.36, bounce: 0.35) : nil, value: configuration.isPressed)
            .contentShape(.capsule)
        }
    }
}

/// White on glass in the accent color. In a window without focus that glass turns gray, and then it's the color of any other text.
private struct OnAccent: ViewModifier {
    @Environment(\.appearsActive) private var isActive

    func body(content: Content) -> some View {
        content.foregroundStyle(isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
    }
}
