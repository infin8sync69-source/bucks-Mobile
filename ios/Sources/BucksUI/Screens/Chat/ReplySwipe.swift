import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Swipe a message right to reply. Only a mostly rightward drag that starts away from the left edge counts: anything else is left to
/// the chat's scrolling, and a drag from the edge stays the back swipe. A cancelled drag (the system took the touch) never replies.
struct ReplySwipe: ViewModifier {
    let enabled: Bool
    @Binding var swipe: CGFloat
    @Binding var armed: Bool
    let replyAt: CGFloat
    let onReply: () -> Void
    /// Width of the strip along the left edge that belongs to the back swipe.
    static let edge: CGFloat = 28

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            // A UIKit pan that declines vertical drags before they start, so the scroll view gets them untouched. (A SwiftUI
            // DragGesture on each row can hold up the chat's scrolling on iOS 18.)
            content.gesture(ReplyPan(enabled: enabled, onChange: follow, onEnd: finish))
        } else {
            content.simultaneousGesture(drag, including: enabled ? .all : .subviews)
        }
        #else
        content.simultaneousGesture(drag, including: enabled ? .all : .subviews)
        #endif
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global).onChanged { v in
            if swipe == 0 {
                let dx = v.translation.width, dy = v.translation.height
                guard v.startLocation.x >= Self.edge, dx > 0, dx > abs(dy) * 1.6 else { return }
            }
            follow(v.translation.width)
        }.onEnded { _ in finish(swipe > 0) }
    }

    private func follow(_ dx: CGFloat) {
        let x = max(0, dx)
        swipe = x < replyAt ? x : replyAt + (x - replyAt) * 0.2
        if x >= replyAt && !armed { armed = true; Haptics.light() } else if x < replyAt && armed { armed = false }
    }

    private func finish(_ lifted: Bool) {
        if armed && lifted { onReply() }
        armed = false
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { swipe = 0 }
    }
}

#if os(iOS)
@available(iOS 18.0, *)
private struct ReplyPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let onChange: (CGFloat) -> Void
    let onEnd: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.enabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .changed: onChange(recognizer.translation(in: recognizer.view).x)
        case .ended: onEnd(true)
        case .cancelled, .failed: onEnd(false)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            // The back swipe starts at the left edge of the window; leave it alone.
            if pan.location(in: nil).x - pan.translation(in: nil).x < ReplySwipe.edge { return false }
            let v = pan.velocity(in: view)
            return v.x > 0 && v.x > abs(v.y) * 1.6
        }

        // The back swipe always wins over a reply.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other is UIScreenEdgePanGestureRecognizer
        }
    }
}
#endif
