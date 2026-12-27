import AVFoundation
import CallKit
import Foundation
import PushKit
import BucksCore

/// Native iOS background & lock-screen call experience using CallKit + PushKit VoIP.
///
/// Activation checklist (Apple Developer Portal):
/// 1. Enable VoIP push on `com.bucksios.app` (creates `com.bucksios.app.voip` APNs topic).
/// 2. Call `CallKitManager.shared.registerVoIP()` at launch once your server sends `apns-push-type: voip` pushes.
/// 3. Send the received hex VoIP token to your backend if separating VoIP tokens from FCM tokens.
@MainActor
public final class CallKitManager: NSObject, CXProviderDelegate, PKPushRegistryDelegate {
    public static let shared = CallKitManager()

    private let provider: CXProvider
    private let callController = CXCallController()
    private var voipRegistry: PKPushRegistry?
    private var activeCallIds: [UUID: String] = [:]
    private var uuidByCallId: [String: UUID] = [:]
    public private(set) var lastVoipToken: String?

    private override init() {
        let cfg = CXProviderConfiguration()
        cfg.supportsVideo = true
        cfg.maximumCallsPerCallGroup = 1
        cfg.maximumCallGroups = 1
        cfg.supportedHandleTypes = [.generic, .phoneNumber]
        cfg.includesCallsInRecents = false
        cfg.ringtoneSound = "call_ring.wav"
        self.provider = CXProvider(configuration: cfg)
        super.init()
        self.provider.setDelegate(self, queue: nil)
    }

    /// Registers for PushKit VoIP pushes (call once `com.bucksios.app.voip` is active on your server).
    public func registerVoIP() {
        guard voipRegistry == nil else { return }
        let reg = PKPushRegistry(queue: .main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        voipRegistry = reg
    }

    /// Presents the native full-screen CallKit incoming call UI (works on locked screen and through Focus/DND).
    public func reportIncomingCall(callId: String, callerName: String, isVideo: Bool, completion: ((Error?) -> Void)? = nil) {
        let uuid = uuidByCallId[callId] ?? UUID()
        uuidByCallId[callId] = uuid
        activeCallIds[uuid] = callId

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVideo
        update.supportsHolding = false
        update.supportsGrouping = true
        update.supportsUngrouping = false
        update.supportsDTMF = false

        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            completion?(error)
        }
    }

    public func endCall(callId: String) {
        guard let uuid = uuidByCallId[callId] else { return }
        let action = CXEndCallAction(call: uuid)
        let tx = CXTransaction(action: action)
        callController.request(tx) { _ in }
        activeCallIds.removeValue(forKey: uuid)
        uuidByCallId.removeValue(forKey: callId)
    }

    // MARK: - PKPushRegistryDelegate

    public nonisolated func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            self.lastVoipToken = token
        }
    }

    public nonisolated func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { completion(); return }
        let dict = payload.dictionaryPayload
        let callId = (dict["call_id"] as? String) ?? UUID().uuidString
        let caller = (dict["caller_name"] as? String) ?? (dict["title"] as? String) ?? "Bucks call"
        let isVideo = (dict["kind"] as? String)?.uppercased() == "VIDEO"
        Task { @MainActor in
            // iOS requires reporting a CallKit call immediately on every VoIP push.
            self.reportIncomingCall(callId: callId, callerName: caller, isVideo: isVideo) { _ in
                completion()
            }
        }
    }

    // MARK: - CXProviderDelegate

    public nonisolated func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor in
            self.activeCallIds.removeAll()
            self.uuidByCallId.removeAll()
        }
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let uuid = action.callUUID
        Task { @MainActor in
            if let callId = self.activeCallIds[uuid], let row = await Backend.shared.fetchCall(id: callId) {
                CallCenter.shared.handleIncoming(row, peerName: row.kind == "VIDEO" ? "Video call" : "Voice call")
            }
            action.fulfill()
        }
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let uuid = action.callUUID
        Task { @MainActor in
            if let callId = self.activeCallIds.removeValue(forKey: uuid) {
                self.uuidByCallId.removeValue(forKey: callId)
                _ = try? await Backend.shared.endCall(callId: callId, status: "DECLINED")
                CallCenter.shared.clear()
            }
            action.fulfill()
        }
    }

    public nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        action.fulfill()
    }

    public nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        try? audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .defaultToSpeaker])
    }
}
