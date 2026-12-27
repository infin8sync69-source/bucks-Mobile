import SwiftUI
import BucksCore
#if os(iOS) && canImport(AVFoundation)
import AVFoundation
import AudioToolbox
#endif

/// Global floating ring banner for actionable `PLACED` shop orders (delivery, pickup, ship, or assigned).
/// Rings loudly over any screen until opened, snoozed for 30 s, or handled by any shop admin.
struct OrderRingBanner: View {
    let order: PendingShopOrder
    let extraCount: Int
    let onOpen: () -> Void
    let onSnooze: () -> Void

    @State private var pulse = false
    @State private var sound = OrderRingPlayer()

    private var modeLabel: String {
        switch order.deliveryMode {
        case "PICKUP": "Pickup"
        case "SHIP": "Ship"
        case "SELF_DELIVERY": "Self-delivery"
        case "STORE_RIDER": "Store rider"
        default: "Delivery"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(BucksColor.ctaAccept.opacity(0.16)).frame(width: 42, height: 42)
                    Image(systemName: "bell.and.waves.left.and.right.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(BucksColor.ctaAccept)
                        .scaleEffect(pulse ? 1.12 : 0.94)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(extraCount > 0 ? "New order (+\(extraCount) more) · ₹\(order.subtotal)" : "New order · ₹\(order.subtotal)")
                        .bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Text("\(order.listingTitle) · \(modeLabel)")
                        .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Muted("\(order.buyerName): \(order.linesSummary)", maxLines: 2)
            HStack(spacing: 8) {
                SmallButton("Open & accept") { sound.stop(); onOpen() }.frame(maxWidth: .infinity)
                SmallButton("Snooze 30s", tonal: true) { sound.stop(); onSnooze() }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).fill(BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).strokeBorder(BucksColor.ctaAccept, lineWidth: 2))
        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
        .padding(.horizontal, Gutter)
        .padding(.top, 8)
        .onAppear {
            sound.start()
            withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) { pulse = true }
        }
        .onDisappear { sound.stop() }
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private final class OrderRingPlayer {
    #if os(iOS) && canImport(AVFoundation)
    private var player: AVAudioPlayer?
    private var hapticTask: Task<Void, Never>?
    #endif

    func start() {
        #if os(iOS) && canImport(AVFoundation)
        stop()
        if let url = Bundle.main.url(forResource: "ride_request", withExtension: "wav") {
            let s = AVAudioSession.sharedInstance()
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? s.setActive(true)
            if let p = try? AVAudioPlayer(contentsOf: url) {
                p.numberOfLoops = -1
                p.volume = 1.0
                p.prepareToPlay()
                p.play()
                player = p
            }
        } else {
            AudioServicesPlaySystemSound(1007)
        }
        hapticTask = Task {
            while !Task.isCancelled {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        #endif
    }

    func stop() {
        #if os(iOS) && canImport(AVFoundation)
        hapticTask?.cancel(); hapticTask = nil
        player?.stop(); player = nil
        #endif
    }
}
