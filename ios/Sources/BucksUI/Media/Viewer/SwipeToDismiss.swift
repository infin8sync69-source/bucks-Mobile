import SwiftUI

/// Drag a full-screen viewer down (or up) to close it, as in Photos: the picture follows the finger and shrinks a little, the black fades
/// and the screen underneath shows through. Let go past about a third of the way, or with a quick flick, and it closes; otherwise it springs
/// back. A drag that starts sideways is left alone (swiping to the next photo), and so is everything while `enabled` is false (a zoomed photo).
///
/// The modifier draws the black background itself, so a viewer using it must not paint its own.
struct SwipeToDismiss: ViewModifier {
    var enabled: Bool = true
    /// True for a full-screen cover: the cover's own background goes clear so the screen below shows as the viewer fades.
    var revealsBehind: Bool = true
    let onDismiss: () -> Void

    @State private var drag: CGFloat = 0
    @State private var vertical: Bool?
    @State private var closing = false

    func body(content: Content) -> some View {
        GeometryReader { g in
            let h = max(g.size.height, 1)
            let progress = min(abs(drag) / (h * 0.6), 1)
            ZStack {
                Color.black.opacity(1 - progress * 0.9).ignoresSafeArea()
                content
                    .scaleEffect(1 - progress * 0.25)
                    .offset(y: drag)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in
                        guard enabled, !closing else { return }
                        if vertical == nil { vertical = abs(v.translation.height) > abs(v.translation.width) * 1.2 }
                        if vertical == true { drag = v.translation.height }
                    }
                    .onEnded { v in
                        defer { vertical = nil }
                        guard enabled, vertical == true, !closing else { return }
                        let flick = abs(v.predictedEndTranslation.height - v.translation.height) > 220
                        if abs(v.translation.height) > h * 0.22 || (flick && abs(v.translation.height) > 40) {
                            closing = true
                            withAnimation(.easeOut(duration: 0.18)) { drag = v.translation.height >= 0 ? h : -h }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onDismiss() }
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                        }
                    }
            )
        }
        .modifier(ClearCover(on: revealsBehind))
        .accessibilityAction(.escape) { onDismiss() }
    }
}

/// A full-screen cover's background, clear so the screen below shows through while the viewer is dragged away.
private struct ClearCover: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        #if os(iOS)
        if on { content.presentationBackground(.clear) } else { content }
        #else
        content
        #endif
    }
}

extension View {
    /// Swipe down (or up) to close, as in Photos. See `SwipeToDismiss`.
    func swipeToDismiss(enabled: Bool = true, revealsBehind: Bool = true, onDismiss: @escaping () -> Void) -> some View {
        modifier(SwipeToDismiss(enabled: enabled, revealsBehind: revealsBehind, onDismiss: onDismiss))
    }
}
