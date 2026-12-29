import SwiftUI

final class PanelModel: ObservableObject {
    enum Status: Equatable { case off, checking, up, down(since: String) }

    @Published var status = Status.checking
    @Published var isOn = true
    @Published var opensAtLogin = false
    @Published var notificationsBlocked = false

    var setOn: (Bool) -> Void = { _ in }
    var setOpensAtLogin: (Bool) -> Void = { _ in }
    var sendTest: () -> Void = {}
    var showStats: () -> Void = {}
    var openNotificationSettings: () -> Void = {}
    var quit: () -> Void = {}
}

extension PanelModel.Status {
    var icon: Image {
        switch self {
        case .off: return Image(systemName: "pause.fill")
        case .checking: return Image(systemName: "ellipsis")
        case .up: return Image(systemName: "globe")
        case .down: return Image(nsImage: slashedGlobe(pointSize: 28, weight: .semibold))
        }
    }
    var title: String {
        switch self {
        case .off: return "Alerts are off"
        case .checking: return "Checking your internet…"
        case .up: return "You're online"
        case .down: return "You're offline"
        }
    }
    var detail: String {
        switch self {
        case .off: return "Turn alerts on to watch your connection."
        case .checking: return "This only takes a moment."
        case .up: return "We'll tell you if the internet goes down."
        case .down(let since): return "Down since \(since). We'll tell you when it's back."
        }
    }
    var color: Color {
        switch self {
        case .off, .checking: return .gray
        case .up: return .brand
        case .down: return Color(red: 0.88, green: 0.29, blue: 0.25)
        }
    }
}

extension Color {
    static let brand = Color(red: 0.07, green: 0.60, blue: 0.44)
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 16) {
            hero
            if model.notificationsBlocked { blockedBanner }
            VStack(spacing: 0) {
                row("bell.fill", "Internet alerts", "When it drops or returns",
                    Binding(get: { model.isOn }, set: { model.setOn($0) }))
                Divider().padding(.leading, 54)
                row("power", "Open at login", "Start with your Mac",
                    Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            }
            .background(card)
            footer
        }
        .padding(16)
        .frame(width: 340)
        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.965))
    }

    private var hero: some View {
        VStack(spacing: 10) {
            model.status.icon
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(model.status.color))
                .padding(7)
                .background(Circle().fill(model.status.color.opacity(0.16)))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(model.status.title).font(.system(size: 19, weight: .bold, design: .rounded))
                Text(model.status.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
        .background(card)
    }

    private var blockedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("Notifications are blocked").font(.system(size: 12, weight: .medium))
            Spacer()
            Button("Open Settings") { model.openNotificationSettings() }.controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.14)))
    }

    private var footer: some View {
        HStack {
            Button { model.showStats() } label: {
                Label("View stats", systemImage: "chart.bar.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.brand))
                    .contentShape(Capsule())
            }
            Spacer()
            quietButton("Send test alert") { model.sendTest() }
            quietButton("Quit") { model.quit() }.keyboardShortcut("q")
        }
        .buttonStyle(.plain)
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(8)
                .contentShape(Rectangle())
        }
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(scheme == .dark ? Color(white: 0.18) : .white)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07)))
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.brand)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.brand.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(title, isOn: isOn).toggleStyle(.switch).tint(.brand).labelsHidden()
        }
        .padding(12)
    }
}
