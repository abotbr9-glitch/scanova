import SwiftUI

enum Theme {
    /// Brand navy for icons/text/tints: deep navy in light mode, light blue in
    /// dark mode so it stays visible on dark cards/backgrounds.
    static let navy = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.55, green: 0.75, blue: 1.00, alpha: 1)
            : UIColor(red: 0.04, green: 0.10, blue: 0.24, alpha: 1)
    })
    /// Fixed navy for filled backgrounds that carry white text (both modes).
    static let navyFixed = Color(red: 0.04, green: 0.10, blue: 0.24)
    static let navyDark = Color(red: 0.02, green: 0.04, blue: 0.10)
    static let sky = Color(red: 0.25, green: 0.60, blue: 0.95)
    static let success = Color(red: 0.16, green: 0.62, blue: 0.38)
    static let warning = Color(red: 0.95, green: 0.55, blue: 0.15)
    static let danger = Color(red: 0.85, green: 0.25, blue: 0.25)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let gradient = LinearGradient(colors: [navyFixed, Color(red: 0.08, green: 0.25, blue: 0.55)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
    }
}
extension View { func card() -> some View { modifier(CardModifier()) } }

struct PrimaryButton: View {
    let title: String; let icon: String; var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Theme.gradient).foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

struct EmptyStateView: View {
    let icon: String; let title: String; let message: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 52)).foregroundStyle(Theme.sky)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }.padding(32)
    }
}

/// Bilingual string helper. Arabic is the default language.
struct L {
    let ar: Bool
    func s(_ arabic: String, _ english: String) -> String { ar ? arabic : english }
}
