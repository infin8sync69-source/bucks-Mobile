import AudioToolbox
import AVFoundation
import AVKit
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
    @State private var showChat = false
    @State private var showAddPeer = false
    @State private var showQuickReply = false
    @State private var addNotice: String?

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
                    HStack(spacing: 6) {
                        if model.inTalk { SignalBarsView(quality: model.connQuality) }
                        Text(model.reconnecting ? "Reconnecting…" : (model.inTalk ? "Connected · \(model.durationText)" : model.statusText))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(model.reconnecting ? Color(red: 0.984, green: 0.749, blue: 0.141) : .white.opacity(0.82))
                    }
                    if model.inTalk { CallLockLine(encrypted: model.encrypted, trouble: model.e2eeTrouble) }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if model.inTalk {
                Button {
                    if model.encrypted {
                        addNotice = CallEncryptionCopy.noAdd
                        Task {
                            try? await Task.sleep(for: .seconds(3))
                            addNotice = nil
                        }
                    } else {
                        showAddPeer = true
                    }
                } label: {
                    Label("Add", systemImage: "person.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .padding(.top, model.remoteVideo != nil ? 64 : 16)
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if let notice = addNotice {
                Text(notice)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color(red: 0.086, green: 0.639, blue: 0.290).opacity(0.88)))
                    .padding(.top, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            if model.camOn, let local = model.localVideo {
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
        .sheet(isPresented: $showChat) {
            InCallChatSheet(
                conversationId: call.row.conversationId,
                myId: call.incoming ? call.row.calleeId : call.row.callerId,
                peerName: call.peerName
            )
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Decline with quick reply", isPresented: $showQuickReply, titleVisibility: .visible) {
            Button("Busy right now — I'll call back in 10 min") { model.declineWithReply("Busy right now — I'll call back in 10 min") }
            Button("Please message me here") { model.declineWithReply("Please message me here") }
            Button("Driving right now — call later") { model.declineWithReply("Driving right now — call later") }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAddPeer) {
            AddParticipantSheet(
                callId: call.row.id,
                roomId: call.roomId,
                excludeIds: [call.row.callerId, call.row.calleeId],
                onAdded: { name in
                    showAddPeer = false
                    addNotice = "Ringing \(name) into this call…"
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        addNotice = nil
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
    }

    private var centerIdentity: some View {
        let isRinging = model.status == "RINGING" && model.errorMsg == nil
        let ringColor = call.incoming ? Color(red: 0.133, green: 0.773, blue: 0.369) : Color(red: 0.961, green: 0.620, blue: 0.043)
        let dotColor: Color = model.errorMsg != nil
            ? Color(red: 1.0, green: 0.706, blue: 0.671)
            : model.reconnecting ? Color(red: 0.984, green: 0.749, blue: 0.141)
            : model.inTalk ? Color(red: 0.290, green: 0.871, blue: 0.502)
            : isRinging ? ringColor : .white.opacity(0.75)
        let pillBg: Color = model.errorMsg != nil
            ? Color(red: 0.702, green: 0.149, blue: 0.118).opacity(0.35)
            : model.reconnecting ? Color(red: 0.961, green: 0.620, blue: 0.043).opacity(0.28)
            : model.inTalk ? Color(red: 0.086, green: 0.639, blue: 0.290).opacity(0.28)
            : isRinging ? ringColor.opacity(0.24) : .white.opacity(0.12)
        return VStack(spacing: 16) {
            ZStack {
                if isRinging {
                    Circle()
                        .strokeBorder(ringColor.opacity(0.55), lineWidth: 2)
                        .frame(width: 134, height: 134)
                }
                Circle()
                    .fill(model.inTalk ? Color(red: 0.086, green: 0.639, blue: 0.290).opacity(0.16) : .white.opacity(0.06))
                    .frame(width: 112, height: 112)
                    .overlay(Circle().strokeBorder(model.inTalk ? Color(red: 0.133, green: 0.773, blue: 0.369) : isRinging ? ringColor : .white.opacity(0.14), lineWidth: model.inTalk || isRinging ? 2 : 1))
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

            HStack(spacing: 8) {
                if model.inTalk { SignalBarsView(quality: model.connQuality) }
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(model.statusText)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(model.errorMsg != nil ? Color(red: 1.0, green: 0.706, blue: 0.671) : .white)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Capsule().fill(pillBg))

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
            } else if model.inTalk && model.encrypted {
                CallLockLine(encrypted: model.encrypted, trouble: model.e2eeTrouble)
            }
        }
        .padding(.horizontal, 32)
    }

    @ViewBuilder
    private var controls: some View {
        if call.incoming && !model.acceptedLocally {
            HStack(spacing: 28) {
                callButton(symbol: "phone.down.fill", label: "Decline", bg: Color(red: 0.863, green: 0.149, blue: 0.149), fg: .white, big: true) {
                    model.finish("DECLINED")
                }
                callButton(symbol: "bubble.left.fill", label: "Reply", bg: .white.opacity(0.16), fg: .white) {
                    showQuickReply = true
                }
                callButton(symbol: isVideo ? "video.fill" : "phone.fill", label: "Accept", bg: Color(red: 0.086, green: 0.639, blue: 0.290), fg: .white, big: true) {
                    model.accept()
                }
            }
        } else {
            VStack(spacing: 22) {
                HStack(spacing: 12) {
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

                    VStack(spacing: 6) {
                        ZStack {
                            Circle().fill(.white.opacity(0.16)).frame(width: 56, height: 56)
                            RoutePickerView().frame(width: 34, height: 34)
                        }
                        Text("Audio")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.82))
                    }

                    callButton(
                        symbol: model.camOn ? "video.fill" : "video.slash.fill",
                        label: model.camOn ? "Cam off" : "Video",
                        bg: model.camOn ? .white : .white.opacity(0.16),
                        fg: model.camOn ? .black : .white
                    ) { model.toggleCamera() }

                    callButton(
                        symbol: "bubble.left.fill",
                        label: "Chat",
                        bg: showChat ? .white : .white.opacity(0.16),
                        fg: showChat ? .black : .white
                    ) { showChat = true }

                    if model.camOn {
                        callButton(
                            symbol: "arrow.triangle.2.circlepath.camera.fill",
                            label: "Flip",
                            bg: .white.opacity(0.16),
                            fg: .white
                        ) { model.flipCamera() }
                    }
                }

                callButton(symbol: "phone.down.fill", label: "End", bg: Color(red: 0.863, green: 0.149, blue: 0.149), fg: .white, big: true) {
                    if model.inTalk { confirmEnd = true } else { model.finish("ENDED") }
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
    @Published var reconnecting = false
    @Published var connQuality: ConnectionQuality = .unknown
    @Published var muted = false
    @Published var speaker: Bool
    @Published var camOn: Bool
    @Published var secs = 0
    @Published var remoteVideo: VideoTrack?
    @Published var localVideo: LocalVideoTrack?
    /// True only while the room is connected with frame encryption (CallRoomEncryption.swift).
    @Published var encrypted = false
    @Published var e2eeTrouble = false
    private let crypto: CallEncryptionSession
    private var e2eeWatcher: CallE2EEWatcher?

    private var room: Room?
    private var delegateProxy: RoomDelegateProxy?
    private var updatesTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var ringPlayer: AVAudioPlayer?
    private var ringbackPlayer: AVAudioPlayer?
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
        self.crypto = CallEncryptionSession(callId: call.row.id)
    }

    var durationText: String {
        String(format: "%d:%02d", secs / 60, secs % 60)
    }

    var inTalk: Bool { connected && status == "ANSWERED" }

    var statusText: String {
        if let errorMsg { return errorMsg }
        if reconnecting { return "Reconnecting…" }
        if inTalk { return "Connected · \(durationText)" }
        if call.incoming && !acceptedLocally { return isVideo ? "Incoming video call…" : "Incoming voice call…" }
        if status == "ANSWERED" { return "Answered · Connecting…" }
        return "Ringing…"
    }

    func start() {
        guard !started else { return }
        started = true
        listenForRemoteUpdates()
        scheduleTimeout()
        if acceptedLocally {
            if !call.incoming && status == "RINGING" { startRingback() }
            beginConnect()
        } else {
            startRinging()
        }
    }

    private func startRingback() {
        guard ringbackPlayer == nil, !finished, status == "RINGING" else { return }
        guard let url = Bundle.main.url(forResource: "ringback", withExtension: "wav") else { return }
        let av = AVAudioSession.sharedInstance()
        try? av.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .defaultToSpeaker])
        try? av.setActive(true)
        if !speaker { try? av.overrideOutputAudioPort(.none) }
        let p = try? AVAudioPlayer(contentsOf: url)
        p?.numberOfLoops = -1
        p?.volume = 0.85
        p?.prepareToPlay()
        p?.play()
        ringbackPlayer = p
    }

    private func stopRingback() {
        ringbackPlayer?.stop()
        ringbackPlayer = nil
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
        updateDeviceSensors()
    }

    func toggleCamera() {
        let next = !camOn
        Task { [weak self] in
            guard let self, let room = self.room else { return }
            if next {
                let ok: Bool
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: ok = true
                case .notDetermined: ok = await AVCaptureDevice.requestAccess(for: .video)
                default: ok = false
                }
                guard ok else { return }
            }
            self.camOn = next
            if next && !self.speaker {
                self.speaker = true
                self.applySpeaker(true)
            }
            self.updateDeviceSensors()
            try? await room.localParticipant.setCamera(enabled: next)
            if next {
                self.localVideo = room.localParticipant.localVideoTracks.first(where: { $0.source == .camera })?.track as? LocalVideoTrack
            } else {
                self.localVideo = nil
            }
        }
    }

    private func updateDeviceSensors() {
        let videoActive = camOn || remoteVideo != nil
        UIApplication.shared.isIdleTimerDisabled = videoActive
        UIDevice.current.isProximityMonitoringEnabled = inTalk && !videoActive && !speaker
    }

    func flipCamera() {
        guard let capturer = localVideo?.capturer as? CameraCapturer else { return }
        Task { _ = try? await capturer.switchCameraPosition() }
    }

    func declineWithReply(_ text: String) {
        let convId = call.row.conversationId
        let sender = call.incoming ? call.row.calleeId : call.row.callerId
        Task.detached {
            _ = try? await Backend.shared.send(convId, me: sender, body: text)
        }
        finish("DECLINED")
    }

    func finish(_ endStatus: String = "ENDED") {
        guard !finished else { return }
        finished = true
        let callId = call.row.id
        let roomId = call.roomId
        cleanupLocalOnly()
        onClose()
        Task.detached {
            if let roomId {
                _ = try? await Backend.shared.respondCallRoom(roomId: roomId, state: endStatus == "DECLINED" ? "DECLINED" : "LEFT")
            } else {
                _ = try? await Backend.shared.endCall(callId: callId, status: endStatus)
            }
        }
    }

    func cleanupLocalOnly() {
        stopRinging()
        stopRingback()
        UIApplication.shared.isIdleTimerDisabled = false
        UIDevice.current.isProximityMonitoringEnabled = false
        updatesTask?.cancel(); updatesTask = nil
        pollTask?.cancel(); pollTask = nil
        connectTask?.cancel(); connectTask = nil
        timerTask?.cancel(); timerTask = nil
        timeoutTask?.cancel(); timeoutTask = nil
        let activeRoom = room
        room = nil
        delegateProxy = nil
        e2eeWatcher = nil
        if let activeRoom {
            Task { await activeRoom.disconnect() }
        }
        applySpeaker(false)
    }

    private func applyRemoteStatus(_ next: String) {
        guard !finished else { return }
        let wasAnswered = status == "ANSWERED"
        status = next
        if next == "ANSWERED" {
            stopRingback()
            if !wasAnswered && !call.incoming {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            syncTalkState()
        }
        if ["DECLINED", "MISSED", "ENDED", "BUSY"].contains(next) {
            finished = true
            cleanupLocalOnly()
            onClose()
        }
    }

    private func listenForRemoteUpdates() {
        updatesTask?.cancel()
        pollTask?.cancel()
        guard call.roomId == nil else { return }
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
            guard let self, !self.finished, !self.inTalk, self.errorMsg == nil, self.status != "ANSWERED" else { return }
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
                let tok: CallToken
                var mediaKey: String?
                if let roomId = self.call.roomId {
                    if !self.answeredOnServer {
                        _ = try await Backend.shared.respondCallRoom(roomId: roomId, state: "JOINED")
                        self.answeredOnServer = true
                        self.status = "ANSWERED"
                    }
                    tok = try await Backend.shared.fetchCallRoomToken(roomId: roomId)
                } else {
                    if self.call.incoming {
                        mediaKey = try await self.crypto.forIncoming(alreadyAnswered: self.answeredOnServer)
                        self.answeredOnServer = true
                    } else {
                        mediaKey = try await self.crypto.forOutgoing { [weak self] in
                            while let self, self.status != "ANSWERED" {
                                try await Task.sleep(for: .milliseconds(250))
                            }
                        }
                    }
                    tok = try await Backend.shared.fetchCallToken(callId: self.call.row.id)
                }
                guard !Task.isCancelled, !self.finished else { return }

                let proxy = RoomDelegateProxy(
                    onVideoSubscribed: { [weak self] track in self?.remoteVideo = track; self?.updateDeviceSensors() },
                    onVideoUnsubscribed: { [weak self] track in
                        if self?.remoteVideo?.sid == track.sid { self?.remoteVideo = nil; self?.updateDeviceSensors() }
                    },
                    onConnected: { [weak self] in self?.markConnected() },
                    onReconnecting: { [weak self] in self?.reconnecting = true },
                    onQuality: { [weak self] q in self?.connQuality = q },
                    onDisconnected: { [weak self] in
                        guard let self, self.connected, !self.finished else { return }
                        self.reconnecting = false
                        self.finish("ENDED")
                    }
                )
                let newRoom = Room(delegate: proxy, roomOptions: CallRoomEncryption.roomOptions(key: mediaKey))
                self.delegateProxy = proxy
                self.room = newRoom
                let watcher = CallE2EEWatcher(onTrouble: { [weak self] t in self?.e2eeTrouble = t })
                newRoom.add(delegate: watcher)
                self.e2eeWatcher = watcher

                try await newRoom.connect(url: tok.url, token: tok.token)
                self.encrypted = CallRoomEncryption.isEncrypted(newRoom, key: mediaKey)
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
        reconnecting = false
        if !connected { connected = true }
        syncTalkState()
        updateDeviceSensors()
    }

    private func syncTalkState() {
        guard inTalk else { return }
        updateDeviceSensors()
        guard timerTask == nil else { return }
        stopRingback()
        timeoutTask?.cancel(); timeoutTask = nil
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
    let onReconnecting: @MainActor () -> Void
    let onQuality: @MainActor (ConnectionQuality) -> Void
    let onDisconnected: @MainActor () -> Void

    init(
        onVideoSubscribed: @escaping @MainActor (VideoTrack) -> Void,
        onVideoUnsubscribed: @escaping @MainActor (VideoTrack) -> Void,
        onConnected: @escaping @MainActor () -> Void,
        onReconnecting: @escaping @MainActor () -> Void,
        onQuality: @escaping @MainActor (ConnectionQuality) -> Void,
        onDisconnected: @escaping @MainActor () -> Void
    ) {
        self.onVideoSubscribed = onVideoSubscribed
        self.onVideoUnsubscribed = onVideoUnsubscribed
        self.onConnected = onConnected
        self.onReconnecting = onReconnecting
        self.onQuality = onQuality
        self.onDisconnected = onDisconnected
    }

    nonisolated func room(_ room: Room, participant: Participant, didUpdateConnectionQuality connectionQuality: ConnectionQuality) {
        guard participant is LocalParticipant else { return }
        Task { @MainActor in onQuality(connectionQuality) }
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
        case .reconnecting:
            Task { @MainActor in onReconnecting() }
        case .disconnected:
            if oldConnectionState == .connected || oldConnectionState == .reconnecting {
                Task { @MainActor in onDisconnected() }
            }
        default:
            break
        }
    }
}

private struct SignalBarsView: View {
    let quality: ConnectionQuality
    private var spec: (lit: Int, color: Color) {
        switch quality {
        case .excellent, .good: (3, Color(red: 0.290, green: 0.871, blue: 0.502))
        case .poor: (2, Color(red: 0.984, green: 0.749, blue: 0.141))
        case .lost: (1, Color(red: 0.973, green: 0.443, blue: 0.443))
        default: (2, .white.opacity(0.55))
        }
    }
    var body: some View {
        let s = spec
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < s.lit ? s.color : .white.opacity(0.25))
                    .frame(width: 3, height: CGFloat(5 + i * 3))
            }
        }
        .accessibilityLabel("Call signal")
    }
}

private struct RoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.backgroundColor = .clear
        v.tintColor = .white
        v.activeTintColor = UIColor(red: 0.290, green: 0.871, blue: 0.502, alpha: 1)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct AddParticipantSheet: View {
    let callId: String
    let roomId: String?
    let excludeIds: Set<String>
    let onAdded: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var people: [InboxRow] = []
    @State private var loading = true
    @State private var inviting: String?
    @State private var errText: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if people.isEmpty {
                    Text("No other direct contacts found yet.")
                        .foregroundStyle(.secondary)
                        .padding()
                } else {
                    List(people) { row in
                        let pid = row.otherId ?? ""
                        let name = (row.otherName?.isEmpty == false) ? row.otherName! : "Bucks contact"
                        Button {
                            guard inviting == nil, !pid.isEmpty else { return }
                            inviting = pid
                            errText = nil
                            Task {
                                do {
                                    if let roomId {
                                        _ = try await Backend.shared.inviteToCallRoom(roomId: roomId, invitees: [pid])
                                    } else {
                                        _ = try await Backend.shared.promoteCallToRoom(callId: callId, invitees: [pid])
                                    }
                                    onAdded(name)
                                } catch {
                                    errText = friendlyError(error)
                                }
                                inviting = nil
                            }
                        } label: {
                            HStack {
                                Text(name).font(.body)
                                Spacer()
                                if inviting == pid { ProgressView() }
                                else { Image(systemName: "person.badge.plus").foregroundStyle(Color(red: 0.506, green: 0.122, blue: 0.941)) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to call")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if let errText {
                    Text(errText).font(.caption).foregroundStyle(.red).padding(8)
                }
            }
        }
        .task {
            if let list = try? await Backend.shared.inbox() {
                people = list.filter { $0.kind == "DIRECT" && $0.otherId != nil && !excludeIds.contains($0.otherId!) }
            }
            loading = false
        }
    }
}

private struct InCallChatSheet: View {
    let conversationId: String
    let myId: String
    let peerName: String

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [MessageRow] = []
    @State private var draft = ""
    @State private var sending = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(rows) { m in
                                let mine = m.senderId == myId
                                HStack {
                                    if mine { Spacer(minLength: 48) }
                                    Text(m.body.isEmpty ? "Attachment" : m.body)
                                        .font(.subheadline)
                                        .foregroundStyle(mine ? .white : .primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(mine ? Color(red: 0.506, green: 0.122, blue: 0.941) : Color(.secondarySystemBackground))
                                        )
                                    if !mine { Spacer(minLength: 48) }
                                }
                                .id(m.id)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: rows.count) { _, _ in
                        if let last = rows.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    TextField("Send message, PIN or address…", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.send)
                        .onSubmit { sendDraft() }
                    Button { sendDraft() } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.gray : Color(red: 0.506, green: 0.122, blue: 0.941)))
                    }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .navigationTitle("Chat with \(peerName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .task(id: conversationId) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func load() async {
        guard let list = try? await Backend.shared.messages(conversationId, limit: 40) else { return }
        rows = list.filter { m in
            guard m.deletedAt == nil else { return false }
            if case let .object(obj) = m.attachment, obj["type"]?.string == "call" { return false }
            return true
        }
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        draft = ""
        sending = true
        Task {
            _ = try? await Backend.shared.send(conversationId, me: myId, body: text)
            sending = false
            await load()
        }
    }
}
