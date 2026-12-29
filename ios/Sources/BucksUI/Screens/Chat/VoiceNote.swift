import SwiftUI
import BucksCore
#if os(iOS)
import AVFoundation
#endif

/// Extracts duration seconds encoded in `voice_<N>s.m4a`, or 0 if unavailable.
func parseVoiceDurationSec(_ name: String) -> Int {
    guard let r = name.range(of: #"voice_(\d+)s\."#, options: .regularExpression) else { return 0 }
    let digits = name[r].filter(\.isNumber)
    return Int(digits) ?? 0
}

func formatVoiceClock(_ sec: Int) -> String {
    let s = max(0, sec)
    return String(format: "%d:%02d", s / 60, s % 60)
}

#if os(iOS)
/// AAC (.m4a) voice-note recorder (~240 KB/min, plays natively on iOS & Android).
@MainActor final class VoiceRecorder {
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var startedAt: Date?

    func start(onStarted: @escaping (Bool) -> Void) {
        cancel()
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else { onStarted(false); return }
                let session = AVAudioSession.sharedInstance()
                do {
                    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
                    try session.setActive(true)
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice_\(Int(Date().timeIntervalSince1970 * 1000)).m4a")
                    let settings: [String: Any] = [
                        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                        AVSampleRateKey: 22050,
                        AVNumberOfChannelsKey: 1,
                        AVEncoderBitRateKey: 32000,
                        AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
                    ]
                    let r = try AVAudioRecorder(url: url, settings: settings)
                    r.record(forDuration: 300)
                    self.recorder = r
                    self.fileURL = url
                    self.startedAt = Date()
                    onStarted(true)
                } catch {
                    onStarted(false)
                }
            }
        }
    }

    func stopAndBuild() -> Picked? {
        guard let r = recorder, let url = fileURL else { return nil }
        let elapsed = max(1, Int(Date().timeIntervalSince(startedAt ?? Date())))
        r.stop()
        recorder = nil
        fileURL = nil
        startedAt = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url), data.count >= 512 else { return nil }
        return Picked(data: data, name: "voice_\(elapsed)s.m4a", mime: "audio/mp4")
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        fileURL = nil
        startedAt = nil
    }
}

/// Shared single-stream AVPlayer so starting one voice note automatically pauses any other.
@MainActor @Observable
final class VoicePlayerCenter {
    static let shared = VoicePlayerCenter()
    private(set) var activePath: String?
    private(set) var loadingPath: String?
    private(set) var playing = false
    private(set) var progress: Double = 0
    private(set) var elapsedSec = 0
    private(set) var totalSec = 0

    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?

    func toggle(path: String, url: URL?) {
        if activePath == path, let p = player {
            if playing {
                p.pause()
                playing = false
            } else {
                if progress >= 0.99 { p.seek(to: .zero) }
                p.play()
                playing = true
                startPolling()
            }
            return
        }
        guard let url else { return }
        stop()
        activePath = path
        loadingPath = path
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.playing = false
                self?.progress = 0
                self?.elapsedSec = 0
                self?.player?.seek(to: .zero)
            }
        }
        loadingPath = nil
        p.play()
        playing = true
        startPolling()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let p = self.player, self.playing else { break }
                let cur = p.currentTime().seconds
                let dur = p.currentItem?.duration.seconds ?? 0
                if dur.isFinite && dur > 0 {
                    self.totalSec = max(1, Int(dur.rounded()))
                    self.elapsedSec = max(0, Int(cur))
                    self.progress = min(max(cur / dur, 0), 1)
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        if let obs = endObserver { NotificationCenter.default.removeObserver(obs); endObserver = nil }
        player?.pause()
        player = nil
        activePath = nil
        loadingPath = nil
        playing = false
        progress = 0
        elapsedSec = 0
        totalSec = 0
    }
}
#endif

private let waveBars: [CGFloat] = [8, 14, 20, 12, 24, 18, 10, 22, 16, 24, 14, 18, 10, 16, 12, 8]

/// In-bubble voice message player with waveform progress bars and play/pause toggle.
struct VoiceNoteBubble: View {
    let a: ChatAttachment
    let fg: Color
    let accent: Color
    @State private var busy = false
    @Environment(AppSession.self) private var session

    var body: some View {
        #if os(iOS)
        let center = VoicePlayerCenter.shared
        let isThis = center.activePath == a.path
        let isPlaying = isThis && center.playing
        let frac = isThis ? center.progress : 0
        let namedDur = a.voiceDurationSec
        let total = (isThis && center.totalSec > 0) ? center.totalSec : namedDur
        let shown = (isThis && (isPlaying || center.elapsedSec > 0)) ? center.elapsedSec : total
        #else
        let isPlaying = false
        let frac = 0.0
        let total = a.voiceDurationSec
        let shown = total
        #endif

        HStack(spacing: 10) {
            Button {
                #if os(iOS)
                if VoicePlayerCenter.shared.activePath == a.path {
                    VoicePlayerCenter.shared.toggle(path: a.path, url: nil)
                } else {
                    busy = true
                    Task {
                        defer { busy = false }
                        if let url = try? await Backend.shared.signedURL(bucket: "chat", path: a.path) {
                            VoicePlayerCenter.shared.toggle(path: a.path, url: url)
                        } else {
                            session.toast("Could not play voice message.")
                        }
                    }
                }
                #else
                session.toast("Voice playback is available on iPhone.")
                #endif
            } label: {
                ZStack {
                    Circle().fill(accent.opacity(0.18))
                    if busy { ProgressView().controlSize(.small).tint(fg) }
                    else { Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(fg) }
                }
                .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause voice message" : "Play voice message")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(Array(waveBars.enumerated()), id: \.offset) { idx, h in
                        let filled = frac > 0 && (Double(idx) / Double(waveBars.count)) <= frac
                        Capsule().fill(filled ? accent : fg.opacity(0.34)).frame(maxWidth: .infinity).frame(height: h)
                    }
                }
                .frame(height: 24)
                Text(total > 0 ? formatVoiceClock(shown) : "Voice message")
                    .bucks(.labelSmall).fontWeight(.semibold).foregroundStyle(fg.opacity(0.85))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(minWidth: 216, maxWidth: 260)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.10)))
    }
}
