import AudioToolbox
import AVFoundation
import SwiftUI
import UIKit
import BucksCore
import LiveKit

/// Full-screen 1:1 LiveKit audio & video call screen (matches Android's `LiveKitCallScreen.kt`):
/// - Incoming ringing state with Accept / Decline.
/// - Outgoing ringing state with 45s auto-timeout.
/// - Requests microphone (+ camera for video) permission before connecting.
/// - Connected state with remote & PiP local video, mute, speaker/earpiece, camera toggle, camera flip, and hang up.
struct LiveKitCallScreen: View {
    let call: ActiveCall
    let onClose: () -> Void

    @StateObject private var model: LiveKitCallModel
    @State private var confirmEnd = false

    init(call: ActiveCall, onClose: @escaping () -> Void) {
        self.call = call
        self.onClose = onClose
        _model = StateObject(wrappedValue: LiveKitCallModel(call: call, onClose: onClose))
    }

    private var isVideo: Bool { call.row.kind == "VIDEO" }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.11, blue: 0.15), Color(red: 0.06, green: 0.06, blue: 0.09), Color(red: 0.035, green: 0.035, blue: 0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            if let remote = model.remoteVideo {
                SwiftUIVideoView(remote, layoutMode: .fill)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            } else {
                centerIdentity
            }

            if model.remoteVideo != nil {
                VStack(alignment: .leading, spacing: 2) {
                    Text(call.peerName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(model.durationText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.82))
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if isVideo && model.camOn, let local = model.localVideo {
                SwiftUIVideoView(local, layoutMode: .fill)
                    .frame(width: 104, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.white.opacity(0.32), lineWidth: 1)
                    )
                    .padding(.top, 16)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            controls
                .padding(.bottom, 32)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .statusBarHidden(false)
        .onAppear { model.start() }
        .onDisappear { model.cleanupLocalOnly() }
        .alert("End call?", isPresented: $confirmEnd) {
            Button("Keep talking", role: .cancel) {}
            Button("End call", role: .destructive) { model.finish("ENDED") }
        } message: {
            Text("You are currently in a call with \(call.peerName).")
        }
    }

    private var centerIdentity: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.06))
                    .frame(width: 116, height: 116)
                    .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                Circle()
                    .fill(Color(red: 0.506, green: 0.122, blue: 0.941))
                    .frame(width: 92, height: 92)
                Text(callInitials(call.peerName))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text(call.peerName)
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text(model.statusText)
                .font(.body)
                .foregroundStyle(model.errorMsg != nil ? Color(red: 1.0, green: 0.706, blue: 0.671) : .white.opacity(0.78))
                .multilineTextAlignment(.center)

            if model.errorMsg != nil {
                Button {
                    model.retry()
                } label: {
                    Label(model.permsDenied ? "Open Settings" : "Try again", systemImage: model.permsDenied ? "gear" : "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            } else if model.connected {
                Text("Encrypted via LiveKit · Bucks")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.52))
            }
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private var controls: some View {
        if call.incoming && !model.acceptedLocally {
            HStack(spacing: 52) {
                callButton(symbol: "phone.down.fill", label: "Decline", bg: Color(red: 0.863, green: 0.149, blue: 0.149), fg: .white, big: true) {
                    model.finish("DECLINED")
                }
                callButton(symbol: isVideo ? "video.fill" : "phone.fill", label: "Accept", bg: Color(red: 0.086, green: 0.639, blue: 0.290), fg: .white, big: true) {
                    model.accept()
                }
            }
        } else {
            VStack(spacing: 22) {
                HStack(spacing: 18) {
                    callButton(
                        symbol: model.muted ? "mic.slash.fill" : "mic.fill",
                        label: model.muted ? "Unmute" : "Mute",
                        bg: model.muted ? .white : .white.opacity(0.16),
                        fg: model.muted ? .black : .white
                    ) { model.toggleMute() }

                    callButton(
                        symbol: model.speaker ? "speaker.wave.3.fill" : "ear.fill",
                        label: model.speaker ? "Speaker" : "Earpiece",
                        bg: model.speaker ? .white : .white.opacity(0.16),
                        fg: model.speaker ? .black : .white
                    ) { model.toggleSpeaker() }

                    if isVideo {
                        callButton(
                            symbol: model.camOn ? "video.fill" : "video.slash.fill",
                            label: model.camOn ? "Cam off" : "Cam on",
                            bg: !model.camOn ? .white : .white.opacity(0.16),
                            fg: !model.camOn ? .black : .white
                        ) { model.toggleCamera() }

                        callButton(
                            symbol: "arrow.triangle.2.circlepath.camera.fill",
                            label: "Flip",
                            bg: .white.opacity(0.16),
                            fg: .white
                        ) { model.flipCamera() }
                    }
                }

                callButton(symbol: "phone.down.fill", label: "End", bg: Color(red: 0.863, green: 0.149, blue: 0.149), fg: .white, big: true) {
                    if model.connected { confirmEnd = true } else { model.finish("ENDED") }
                }
            }
        }
    }

    private func callButton(symbol: String, label: String, bg: Color, fg: Color, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: big ? 28 : 22, weight: .semibold))
                    .foregroundStyle(fg)
                    .frame(width: big ? 70 : 56, height: big ? 70 : 56)
                    .background(Circle().fill(bg))
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func callInitials(_ name: String) -> String {
        let parts = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        let letters = parts.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "B" : letters
    }
}

@MainActor
private final class LiveKitCallModel: ObservableObject {
    let call: ActiveCall
    private let onClose: () -> Void
    private let isVideo: Bool

    @Published var status: String
    @Published var acceptedLocally: Bool
    @Published var errorMsg: String?
    @Published var permsDenied = false
    @Published var connected = false
    @Published var muted = false
    @Published var speaker: Bool
    @Published var camOn: Bool
    @Published var secs = 0
    @Published var remoteVideo: VideoTrack?
    @Published var localVideo: LocalVideoTrack?

    private var room: Room?
    private var delegateProxy: RoomDelegateProxy?
    private var updatesTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var ringPlayer: AVAudioPlayer?
    private var ringBuzzTask: Task<Void, Never>?
    private var started = false
    private var finished = false
    private var answeredOnServer: Bool

    init(call: ActiveCall, onClose: @escaping () -> Void) {
        self.call = call
        self.onClose = onClose
        self.isVideo = call.row.kind == "VIDEO"
        self.status = call.row.status
        self.acceptedLocally = !call.incoming
        self.answeredOnServer = call.row.status == "ANSWERED"
        self.speaker = call.row.kind == "VIDEO"
        self.camOn = call.row.kind == "VIDEO"
    }

    var durationText: String {
        String(format: "%d:%02d", secs / 60, secs % 60)
    }

    var statusText: String {
        if let errorMsg { return errorMsg }
        if connected { return durationText }
        if call.incoming && !acceptedLocally { return isVideo ? "Incoming video call…" : "Incoming voice call…" }
        if status == "ANSWERED" { return "Connecting…" }
        return isVideo ? "Video calling…" : "Calling…"
    }

    func start() {
        guard !started else { return }
        started = true
        listenForRemoteUpdates()
        scheduleTimeout()
        if acceptedLocally {
            beginConnect()
        } else {
            startRinging()
        }
    }

    func accept() {
        guard !acceptedLocally else { return }
        stopRinging()
        acceptedLocally = true
        beginConnect()
    }

    private func startRinging() {
        guard ringPlayer == nil else { return }
        if let url = Bundle.main.url(forResource: "call_ring", withExtension: "wav") {
            let av = AVAudioSession.sharedInstance()
            try? av.setCategory(.playback, mode: .default, options: [.duckOthers])
            try? av.setActive(true)
            let player = try? AVAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1
            player?.volume = 1.0
            player?.prepareToPlay()
            player?.play()
            ringPlayer = player
        }
        ringBuzzTask?.cancel()
        ringBuzzTask = Task { [weak self] in
            while !Task.isCancelled {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(for: .seconds(2.2))
                guard let self, !self.finished, !self.acceptedLocally else { return }
            }
        }
    }

    private func stopRinging() {
        let wasPlaying = ringPlayer != nil
        ringPlayer?.stop()
        ringPlayer = nil
        ringBuzzTask?.cancel()
        ringBuzzTask = nil
        if wasPlaying {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    func retry() {
        if permsDenied {
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            return
        }
        errorMsg = nil
        beginConnect()
    }

    func toggleMute() {
        let next = !muted
        muted = next
        Task { try? await room?.localParticipant.setMicrophone(enabled: !next) }
    }

    func toggleSpeaker() {
        let next = !speaker
        speaker = next
        applySpeaker(next)
    }

    func toggleCamera() {
        let next = !camOn
        camOn = next
        Task { [weak self] in
            guard let self, let room = self.room else { return }
            try? await room.localParticipant.setCamera(enabled: next)
            if next {
                self.localVideo = room.localParticipant.localVideoTracks.first(where: { $0.source == .camera })?.track as? LocalVideoTrack
            } else {
                self.localVideo = nil
            }
        }
    }

    func flipCamera() {
        guard let capturer = localVideo?.capturer as? CameraCapturer else { return }
        Task { _ = try? await capturer.switchCameraPosition() }
    }

    func finish(_ endStatus: String = "ENDED") {
        guard !finished else { return }
        finished = true
        let callId = call.row.id
        cleanupLocalOnly()
        onClose()
        Task.detached {
            _ = try? await Backend.shared.endCall(callId: callId, status: endStatus)
        }
    }

    func cleanupLocalOnly() {
        stopRinging()
        updatesTask?.cancel(); updatesTask = nil
        pollTask?.cancel(); pollTask = nil
        connectTask?.cancel(); connectTask = nil
        timerTask?.cancel(); timerTask = nil
        timeoutTask?.cancel(); timeoutTask = nil
        let activeRoom = room
        room = nil
        delegateProxy = nil
        if let activeRoom {
            Task { await activeRoom.disconnect() }
        }
        applySpeaker(false)
    }

    private func applyRemoteStatus(_ next: String) {
        guard !finished else { return }
        status = next
        if ["DECLINED", "MISSED", "ENDED", "BUSY"].contains(next) {
            finished = true
            cleanupLocalOnly()
            onClose()
        }
    }

    private func listenForRemoteUpdates() {
        updatesTask?.cancel()
        pollTask?.cancel()
        let callId = call.row.id
        updatesTask = Task { [weak self] in
            for await upd in Backend.shared.liveCallUpdates(callId: callId) {
                guard let self, !self.finished else { return }
                self.applyRemoteStatus(upd.status)
                if self.finished { return }
            }
        }
        // Fallback poll in case Realtime disconnects or misses an event.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                guard let self, !Task.isCancelled, !self.finished else { return }
                if let row = await Backend.shared.fetchCall(id: callId) {
                    self.applyRemoteStatus(row.status)
                    if self.finished { return }
                }
            }
        }
    }

    private func scheduleTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, !self.finished, !self.connected, self.errorMsg == nil else { return }
            self.finish("MISSED")
        }
    }

    private func beginConnect() {
        connectTask?.cancel()
        errorMsg = nil
        permsDenied = false
        connectTask = Task { [weak self] in
            guard let self else { return }
            let ok = await self.requestPermissions()
            guard !Task.isCancelled else { return }
            guard ok else {
                self.permsDenied = true
                self.errorMsg = "Microphone\(self.isVideo ? " and camera" : "") permission is required for calls."
                return
            }
            do {
                if let oldRoom = self.room {
                    self.room = nil
                    self.delegateProxy = nil
                    await oldRoom.disconnect()
                }
                if self.call.incoming && !self.answeredOnServer {
                    _ = try await Backend.shared.answerCall(callId: self.call.row.id)
                    self.answeredOnServer = true
                }
                let tok = try await Backend.shared.fetchCallToken(callId: self.call.row.id)
                guard !Task.isCancelled, !self.finished else { return }

                let proxy = RoomDelegateProxy(
                    onVideoSubscribed: { [weak self] track in self?.remoteVideo = track },
                    onVideoUnsubscribed: { [weak self] track in
                        if self?.remoteVideo?.sid == track.sid { self?.remoteVideo = nil }
                    },
                    onConnected: { [weak self] in self?.markConnected() },
                    onDisconnected: { [weak self] in
                        guard let self, self.connected, !self.finished else { return }
                        self.finish("ENDED")
                    }
                )
                let newRoom = Room(delegate: proxy)
                self.delegateProxy = proxy
                self.room = newRoom

                try await newRoom.connect(url: tok.url, token: tok.token)
                guard !Task.isCancelled, !self.finished else {
                    await newRoom.disconnect()
                    return
                }
                self.markConnected()
                self.applySpeaker(self.speaker)
                try await newRoom.localParticipant.setMicrophone(enabled: !self.muted)
                if self.isVideo && self.camOn {
                    try await newRoom.localParticipant.setCamera(enabled: true)
                    self.localVideo = newRoom.localParticipant.localVideoTracks.first(where: { $0.source == .camera })?.track as? LocalVideoTrack
                }
            } catch is CancellationError {
                return
            } catch let ce as CallError {
                guard !self.finished else { return }
                self.errorMsg = ce.message
            } catch let be as BackendError {
                guard !self.finished else { return }
                self.errorMsg = friendlyError(be)
            } catch {
                guard !self.finished else { return }
                let msg = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                self.errorMsg = msg.isEmpty ? "Could not connect the call." : msg
            }
        }
    }

    private func markConnected() {
        guard !connected else { return }
        connected = true
        timeoutTask?.cancel(); timeoutTask = nil
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.secs += 1
            }
        }
    }

    private func requestPermissions() async -> Bool {
        let micOk: Bool
        switch AVAudioApplication.shared.recordPermission {
        case .granted: micOk = true
        case .denied: micOk = false
        case .undetermined: micOk = await AVAudioApplication.requestRecordPermission()
        @unknown default: micOk = false
        }
        guard micOk else { return false }
        if !isVideo { return true }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        @unknown default: return false
        }
    }

    private func applySpeaker(_ on: Bool) {
        let av = AVAudioSession.sharedInstance()
        guard av.category == .playAndRecord else { return }
        try? av.overrideOutputAudioPort(on ? .speaker : .none)
    }
}

/// Bridges LiveKit's `nonisolated` `RoomDelegate` callbacks onto `@MainActor`.
private final class RoomDelegateProxy: RoomDelegate, @unchecked Sendable {
    let onVideoSubscribed: @MainActor (VideoTrack) -> Void
    let onVideoUnsubscribed: @MainActor (VideoTrack) -> Void
    let onConnected: @MainActor () -> Void
    let onDisconnected: @MainActor () -> Void

    init(
        onVideoSubscribed: @escaping @MainActor (VideoTrack) -> Void,
        onVideoUnsubscribed: @escaping @MainActor (VideoTrack) -> Void,
        onConnected: @escaping @MainActor () -> Void,
        onDisconnected: @escaping @MainActor () -> Void
    ) {
        self.onVideoSubscribed = onVideoSubscribed
        self.onVideoUnsubscribed = onVideoUnsubscribed
        self.onConnected = onConnected
        self.onDisconnected = onDisconnected
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        guard let video = publication.track as? VideoTrack else { return }
        Task { @MainActor in onVideoSubscribed(video) }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didUnsubscribeTrack publication: RemoteTrackPublication) {
        guard let video = publication.track as? VideoTrack else { return }
        Task { @MainActor in onVideoUnsubscribed(video) }
    }

    nonisolated func room(_ room: Room, didUpdateConnectionState connectionState: ConnectionState, from oldConnectionState: ConnectionState) {
        switch connectionState {
        case .connected:
            Task { @MainActor in onConnected() }
        case .disconnected:
            if oldConnectionState == .connected || oldConnectionState == .reconnecting {
                Task { @MainActor in onDisconnected() }
            }
        default:
            break
        }
    }
}
