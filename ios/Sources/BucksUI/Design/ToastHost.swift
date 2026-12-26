import SwiftUI

/// App-wide snackbar: `center.show("Saved")`; the message clears itself after 3 s.
@MainActor public final class ToastCenter: ObservableObject {
    @Published public var message: String?
    @Published public var actionTitle: String?
    private var onAction: (() -> Void)?
    private var task: Task<Void, Never>?
    public init() {}
    public func show(_ text: String, actionTitle: String? = nil, onAction: (() -> Void)? = nil) {
        message = text
        self.actionTitle = actionTitle
        self.onAction = onAction
        task?.cancel()
        task = Task { [weak self] in
            // Longer window for readability, undo actions, and VoiceOver announcements.
            let secs: UInt64 = (actionTitle != nil || text.count > 60) ? 5_000_000_000 : 3_800_000_000
            try? await Task.sleep(nanoseconds: secs)
            if !Task.isCancelled { self?.dismiss() }
        }
    }
    public func runAction() {
        let cb = onAction
        dismiss()
        cb?()
    }
    public func dismiss() { task?.cancel(); message = nil; actionTitle = nil; onAction = nil }
}

public extension View {
    /// Overlays the toast centre's message as a snackbar cleared above the floating bottom tab bar.
    func bucksToasts(_ center: ToastCenter) -> some View { modifier(ToastHost(center: center)) }
}

private struct ToastHost: ViewModifier {
    @ObservedObject var center: ToastCenter
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let m = center.message {
                HStack(spacing: 12) {
                    Text(m).font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let title = center.actionTitle {
                        Button(title) { center.runAction() }
                            .font(.bucks(.labelLarge))
                            .foregroundStyle(BucksColor.accent)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 520)
                .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.secondary))
                .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, BucksBottomBar.reserved + 16)
                .transition(.move(edge: .bottom).combined(with: .opacity)).onTapGesture { center.dismiss() }
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: center.message)
    }
}
