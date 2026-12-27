import SwiftUI
import BucksCore

/// Ringing nearby riders inside 5 km; once nobody takes it, offers to ring again or change the ride type.
struct SearchingScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var ask = false

    var body: some View {
        Group { if let r = session.dispatch.ride { content(r) } else { Color.clear } }
            .bucksBackground()
            .navigationBarBackButtonHidden(true)
            .bucksHideNavigationBar()
            .bucksConfirm(isPresented: $ask, title: "Cancel this ride request?", message: "Drivers nearby will stop being rung. You can book again any time.",
                          confirmTitle: "Cancel ride", cancelTitle: "Keep searching", destructive: true, onConfirm: cancel)
            .onAppear { session.dispatch.mapShown() }
            .onDisappear { session.dispatch.mapHidden() }
    }

    private func content(_ r: Ride) -> some View {
        let me = session.pickupAt
        let n = session.onlineCount(r.kind)
        let cancelling = session.dispatch.cancelling
        var pins = [MapPin(id: "me", at: me, title: "Pick-up", tint: BucksColor.accent, isMe: true), MapPin(id: "dest", at: r.dest.at, title: r.dest.name, tint: BucksColor.bad)]
        pins += session.dispatch.drivers.filter { $0.online && $0.vehicle == r.kind }.compactMap { d in d.at.map { MapPin(id: "d-\(d.id)", at: $0, tint: BucksColor.primary) } }
        return VStack(spacing: 0) {
            // Back while searching asks first (leaving would leave the request ringing); once nobody took it, Back just leaves.
            BucksTopBar(onBack: { if r.status == .searching { ask = true } else { leave() } })
            // The 5 km circle the request rings within, with the riders of this kind that are in it.
            BucksMap(pins: pins, circle: (me, 5000), zoomMeters: 10000).frame(maxWidth: .infinity, maxHeight: .infinity)
            Sheet {
                if r.status == .searching {
                    HStack(spacing: 12) {
                        PulseRings { VehicleArtwork(kind: r.kind.rawValue, size: CGSize(width: 44, height: 32), framed: false).breathe(amount: 0.08) }.frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Looking for nearby \(r.kind.label.lowercased()) drivers").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                            Muted(r.picked > 0 ? "\(r.kind.label) · only the ones you picked are rung · first to accept gets the ride" : "\(r.kind.label) · drivers nearby are rung · first to accept gets the ride")
                        }
                    }
                    if session.dispatch.enabled {
                        Muted("Want a faster pickup? Add an optional tip (fare now ₹\(r.fare)).").padding(.top, 10)
                        HStack(spacing: 8) {
                            ForEach([10, 20, 30], id: \.self) { amt in
                                SmallButton("+₹\(amt)", tonal: true, enabled: !session.dispatch.widening) { session.dispatch.boostRide(add: amt) }.frame(maxWidth: .infinity, minHeight: 48)
                            }
                        }.padding(.top, 6)
                    }
                    // Only the drivers the rider picked are being rung: they can widen it to everyone nearby at any time.

                    if r.picked > 0 {

                        Muted("Ringing the \(r.picked) \(r.picked == 1 ? "driver" : "drivers") you picked. No answer? Ring every \(r.kind.label.lowercased()) nearby instead.").padding(.top, 10)

                        PrimaryButton(session.dispatch.widening ? "Ringing everyone…" : "Ring everyone nearby", enabled: !session.dispatch.widening) { session.dispatch.ringEveryone() }.padding(.top, 12)

                    }
                    BadButton(cancelling ? "Cancelling…" : "Cancel request", enabled: !cancelling, action: cancel).padding(.top, r.picked > 0 ? 10 : 14)
                } else {
                    Text("No driver accepted").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    Muted(n > 0 ? "All nearby drivers were busy. Try again or switch vehicle type." : "Nobody is online nearby.")
                    if session.dispatch.enabled {
                        HStack(spacing: 8) {
                            ForEach([10, 20, 30], id: \.self) { amt in
                                SmallButton("+₹\(amt) & retry", tonal: true, enabled: !session.dispatch.widening) { session.dispatch.boostRide(add: amt) }.frame(maxWidth: .infinity, minHeight: 48)
                            }
                        }.padding(.top, 10)
                    }
                    PrimaryButton("Ring again") { session.requestRide() }.padding(.top, 14)
                    GhostButton("Change ride type") { router.path = [.chooseRide] }.padding(.top, 10)
                }
            }
        }
    }

    private func leave() { session.dispatch.dismissEndedRide(); router.popToRoot() }

    private func cancel() {
        Task { if await session.cancelRide() { router.popToRoot() } }
    }
}
