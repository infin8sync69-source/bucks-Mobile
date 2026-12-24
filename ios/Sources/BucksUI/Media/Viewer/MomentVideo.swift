import SwiftUI
import AVFoundation
import BucksCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private func formatVideoClock(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds > 0 else { return "0:00" }
    let t = Int(seconds.rounded()), h = t / 3600, m = (t % 3600) / 60, s = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// Drives one AVPlayer for a clip: progress 0...1, buffering, end of clip or loop, pause, mute, seek, and error reporting.
@MainActor
final class ClipPlayer {
    let player: AVPlayer
    var onProgress: (Float) -> Void = { _ in }
    var onTime: (Double, Double) -> Void = { _, _ in }
    var onEnded: () -> Void = {}
    var onBuffering: (Bool) -> Void = { _ in }
    var onFailed: (Bool) -> Void = { _ in }
    private let loop: Bool
    private let url: URL
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var itemStatusObserver: NSKeyValueObservation?
    private var wantsPlay = false

    init(url: URL, loop: Bool, muted: Bool) {
        self.url = url
        #if os(iOS)
        // A clip should be heard even with the silent switch on, like a video in any other app.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        self.loop = loop
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        player.isMuted = muted
        attachObservers(to: item)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 else { return }
                let cur = min(max(t.seconds, 0), d)
                self.onTime(cur, d)
                self.onProgress(Float(cur / d))
            }
        }
        statusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let waiting = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in self?.onBuffering(waiting || (self?.wantsPlay == true && p.currentItem?.status == .unknown)) }
        }
    }

    private func attachObservers(to item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.loop { self.player.seek(to: .zero); if self.wantsPlay { self.player.play() } } else { self.onEnded() }
            }
        }
        itemStatusObserver?.invalidate()
        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] it, _ in
            let bad = it.status == .failed
            let ready = it.status == .readyToPlay
            Task { @MainActor in
                if bad { self?.onBuffering(false); self?.onFailed(true) }
                else if ready { self?.onFailed(false) }
            }
        }
    }

    func setPaused(_ paused: Bool) {
        wantsPlay = !paused
        if paused { player.pause() } else { player.play() }
    }

    func setMuted(_ muted: Bool) { player.isMuted = muted }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped = max(0, seconds)
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(by delta: Double) {
        let cur = player.currentTime().seconds
        let dur = player.currentItem?.duration.seconds ?? 0
        let target = cur + delta
        seek(to: dur.isFinite && dur > 0 ? min(max(0, target), dur) : max(0, target))
    }

    func retry() {
        onFailed(false); onBuffering(true)
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        attachObservers(to: item)
        if wantsPlay { player.play() }
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObserver?.invalidate(); statusObserver = nil
        itemStatusObserver?.invalidate(); itemStatusObserver = nil
        player.replaceCurrentItem(with: nil)
    }
}

#if canImport(UIKit)
private final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerUIView {
        let v = PlayerLayerUIView(); v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect; v.playerLayer.player = player
        return v
    }
    func updateUIView(_ v: PlayerLayerUIView, context: Context) { if v.playerLayer.player !== player { v.playerLayer.player = player } }
}
#elseif canImport(AppKit)
private struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true
        let l = AVPlayerLayer(player: player); l.videoGravity = .resizeAspect; l.backgroundColor = NSColor.black.cgColor
        v.layer = l
        return v
    }
    func updateNSView(_ v: NSView, context: Context) { (v.layer as? AVPlayerLayer)?.player = player }
}
#endif

/// Plays one video (a signed URL or a file picked on the phone), fitted into its box on black.
/// When `showControls` is true, renders auto-hiding playback controls: play/pause, ±10s skip, seek slider,
/// elapsed/total clock, mute/unmute, optional full-screen button, and error retry state.
struct MomentVideo: View {
    let url: URL
    var paused: Bool
    var loop = false
    var muted = false
    var showControls = false
    var onToggleChrome: (() -> Void)? = nil
    var onFullscreen: (() -> Void)? = nil
    var onProgress: (Float) -> Void = { _ in }
    var onEnded: () -> Void = {}

    @Environment(\.scenePhase) private var scenePhase
    @State private var clip: ClipPlayer?
    @State private var buffering = true
    @State private var failed = false
    @State private var userPaused = false
    @State private var isMuted = false
    @State private var currentSec: Double = 0
    @State private var durationSec: Double = 0
    @State private var dragging = false
    @State private var dragFrac: Double = 0
    @State private var controlsVisible = true
    @State private var lastTouch = 0

    private var effectivePaused: Bool { paused || userPaused }
    private var shouldPlay: Bool { !effectivePaused && scenePhase == .active }

    var body: some View {
        ZStack {
            Color.black
            if let clip { PlayerLayerView(player: clip.player) }
            if failed {
                VStack(spacing: 8) {
                    Text("Couldn't play video").bucks(.titleSmall).foregroundStyle(.white)
                    SmallButton("Retry") { clip?.retry() }
                }.padding(16)
            } else if buffering {
                BucksLoader(color: .white).accessibilityLabel("Buffering")
            }
            if showControls && !failed && (controlsVisible || userPaused) {
                controlsOverlay
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard showControls else { return }
            withAnimation(.easeInOut(duration: 0.18)) { controlsVisible.toggle() }
            lastTouch += 1
            onToggleChrome?()
        }
        .task(id: url) {
            isMuted = muted
            userPaused = false
            failed = false
            currentSec = 0
            durationSec = 0
            controlsVisible = true
            let c = ClipPlayer(url: url, loop: loop, muted: muted)
            c.onProgress = { onProgress($0) }
            c.onTime = { cur, dur in
                if !dragging { currentSec = cur }
                durationSec = dur
            }
            c.onEnded = { onEnded() }
            c.onBuffering = { buffering = $0 }
            c.onFailed = { failed = $0 }
            clip = c
            c.setPaused(!shouldPlay)
            await withTaskCancellationHandler { try? await Task.sleep(nanoseconds: .max / 2) } onCancel: { Task { @MainActor in c.stop() } }
        }
        .task(id: "\(showControls)-\(controlsVisible)-\(effectivePaused)-\(dragging)-\(lastTouch)") {
            guard showControls && controlsVisible && !effectivePaused && !dragging else { return }
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { controlsVisible = false } }
        }
        .onChange(of: shouldPlay) { _, play in clip?.setPaused(!play) }
        .onChange(of: isMuted) { _, m in clip?.setMuted(m) }
    }

    private var controlsOverlay: some View {
        ZStack {
            Color.black.opacity(0.25).allowsHitTesting(false)
            HStack(spacing: 22) {
                Button { clip?.skip(by: -10); lastTouch += 1 } label: {
                    Image(systemName: "gobackward.10").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.45)))
                }.buttonStyle(.plain).accessibilityLabel("Back 10 seconds")
                Button { userPaused.toggle(); lastTouch += 1 } label: {
                    Image(systemName: effectivePaused ? "play.fill" : "pause.fill").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 58, height: 58).background(Circle().fill(.black.opacity(0.55)))
                }.buttonStyle(.plain).accessibilityLabel(effectivePaused ? "Play" : "Pause")
                Button { clip?.skip(by: 10); lastTouch += 1 } label: {
                    Image(systemName: "goforward.10").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.45)))
                }.buttonStyle(.plain).accessibilityLabel("Forward 10 seconds")
            }
            VStack(spacing: 4) {
                Spacer()
                VStack(spacing: 4) {
                    if durationSec > 0 {
                        Slider(
                            value: Binding(
                                get: { dragging ? dragFrac : min(max(currentSec / durationSec, 0), 1) },
                                set: { dragging = true; dragFrac = $0; lastTouch += 1 }
                            ),
                            in: 0...1,
                            onEditingChanged: { editing in
                                if !editing {
                                    let target = dragFrac * durationSec
                                    currentSec = target
                                    clip?.seek(to: target)
                                    dragging = false
                                    lastTouch += 1
                                }
                            }
                        )
                        .tint(.white)
                    }
                    HStack(spacing: 8) {
                        let shown = dragging ? (dragFrac * durationSec) : currentSec
                        Text(durationSec > 0 ? "\(formatVideoClock(shown)) / \(formatVideoClock(durationSec))" : formatVideoClock(shown))
                            .bucks(.labelSmall).monospacedDigit().foregroundStyle(.white)
                        Spacer()
                        Button { isMuted.toggle(); lastTouch += 1 } label: {
                            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                        }.buttonStyle(.plain).accessibilityLabel(isMuted ? "Unmute" : "Mute")
                        if let onFullscreen {
                            Button(action: onFullscreen) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                            }.buttonStyle(.plain).accessibilityLabel("Full screen")
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom))
            }
        }
    }
}
