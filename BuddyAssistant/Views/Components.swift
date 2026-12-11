import SwiftUI

// MARK: - 通用小组件

struct AvatarView: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [.blue, .indigo],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

struct StateBadge: View {
    let state: LoginState

    var body: some View {
        Text(state.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(badgeColor.opacity(0.18))
            .foregroundColor(badgeColor)
            .clipShape(Capsule())
    }

    private var badgeColor: Color {
        switch state {
        case .loggedIn: return .green
        case .expired: return .red
        case .loggedOut: return .gray
        case .unknown: return .orange
        }
    }
}

struct OutcomeBadge: View {
    let outcome: ClaimOutcome

    var body: some View {
        Text(outcome.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    private var color: Color {
        switch outcome {
        case .success: return .green
        case .alreadyClaimed: return .blue
        case .unverified: return .orange
        case .failed, .networkError, .notLoggedIn, .rateLimited, .serverError: return .red
        }
    }
}
