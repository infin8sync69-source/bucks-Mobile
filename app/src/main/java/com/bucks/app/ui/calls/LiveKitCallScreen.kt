package com.bucks.app.ui.calls

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.Str
import com.bucks.app.data.CallRow
import com.bucks.app.data.InboxRow
import com.bucks.app.data.MessageRow
import kotlinx.coroutines.flow.first
import com.bucks.app.data.endCall
import com.bucks.app.data.fetchCall
import com.bucks.app.data.fetchCallRoomToken
import com.bucks.app.data.fetchCallToken
import com.bucks.app.data.inviteToCallRoom
import com.bucks.app.data.liveCallUpdates
import com.bucks.app.data.promoteCallToRoom
import com.bucks.app.data.respondCallRoom
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.initials
import io.livekit.android.LiveKit
import io.livekit.android.events.RoomEvent
import io.livekit.android.events.collect
import io.livekit.android.renderer.SurfaceViewRenderer
import io.livekit.android.room.Room
import io.livekit.android.room.participant.ConnectionQuality
import io.livekit.android.room.track.LocalVideoTrack
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.VideoTrack
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.ui.res.stringResource

/** Active 1:1 or multi-party call session shared across BucksAppUi (started from chat or received via Realtime/push). */
data class ActiveCall(
    val row: CallRow,
    val peerName: String,
    val incoming: Boolean,
    val autoAnswer: Boolean = false,
    val roomId: String? = null,
)

/** Global call holder so CloudChatScreen and BucksAppUi share one live call state cleanly. */
object CallController {
    var active by mutableStateOf<ActiveCall?>(null)
}

/**
 * Full-screen 1:1 LiveKit audio & video call screen:
 * - Requests mic (+ camera for video) runtime permissions.
 * - Incoming ringing state with Accept / Decline.
 * - Outgoing ringing state with 45s auto-timeout.
 * - Connected state with remote & PiP local video, mute, speaker, camera toggle, camera flip, and hang up.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LiveKitCallScreen(
    vm: BucksViewModel,
    call: ActiveCall,
    onClose: () -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val isVideo = call.row.kind == "VIDEO"
    val audioMgr = remember { ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    var status by remember(call.row.id) { mutableStateOf(call.row.status) }
    var acceptedLocally by remember(call.row.id) { mutableStateOf(!call.incoming || call.autoAnswer) }
    LaunchedEffect(call.row.id, call.incoming, acceptedLocally) {
        if (call.incoming && acceptedLocally) com.bucks.app.data.Push.cancelCall(ctx, call.row.id)
    }
    var answeredOnServer by remember(call.row.id) { mutableStateOf(call.row.status == "ANSWERED") }
    var finished by remember(call.row.id) { mutableStateOf(false) }
    var released by remember(call.row.id) { mutableStateOf(false) }
    var errorMsg by remember(call.row.id) { mutableStateOf<String?>(null) }
    var connected by remember(call.row.id) { mutableStateOf(false) }
    var reconnecting by remember(call.row.id) { mutableStateOf(false) }
    var muted by remember(call.row.id) { mutableStateOf(false) }
    var speaker by remember(call.row.id) { mutableStateOf(isVideo) }
    var camOn by remember(call.row.id) { mutableStateOf(isVideo) }
    var secs by remember(call.row.id) { mutableIntStateOf(0) }
    var remoteVideo by remember(call.row.id) { mutableStateOf<VideoTrack?>(null) }
    var localVideo by remember(call.row.id) { mutableStateOf<LocalVideoTrack?>(null) }
    var retryTick by remember(call.row.id) { mutableIntStateOf(0) }
    var confirmEnd by remember(call.row.id) { mutableStateOf(false) }
    var showChat by remember(call.row.id) { mutableStateOf(false) }
    var showAddPeer by remember(call.row.id) { mutableStateOf(false) }
    var showAudioRoutes by remember(call.row.id) { mutableStateOf(false) }
    var showQuickReply by remember(call.row.id) { mutableStateOf(false) }
    var connQuality by remember(call.row.id) { mutableStateOf(ConnectionQuality.UNKNOWN) }
    var audioRouteLabel by remember(call.row.id) { mutableStateOf(if (isVideo) "Speaker" else "Earpiece") }
    var hasUnreadChat by remember(call.row.id) { mutableStateOf(false) }
    val myId = if (call.incoming) call.row.calleeId else call.row.callerId
    val peerId = if (call.incoming) call.row.callerId else call.row.calleeId
    val hostView = LocalView.current

    val room: Room = remember(call.row.id) { LiveKit.create(ctx.applicationContext) }
    // Call encryption (CallEncryption.kt): 1:1 calls only, and only when both phones support it.
    val crypto = remember(call.row.id) { com.bucks.app.data.CallEncryptionSession(call.row.id) }
    var encrypted by remember(call.row.id) { mutableStateOf(false) }
    var e2eeTrouble by remember(call.row.id) { mutableStateOf(false) }

    fun releaseLocal() {
        if (released) return
        released = true
        com.bucks.app.data.CallForegroundService.stop(ctx)
        runCatching { room.disconnect() }
        runCatching { room.release() }
        runCatching {
            if (Build.VERSION.SDK_INT >= 31) audioMgr.clearCommunicationDevice()
            audioMgr.isSpeakerphoneOn = false
            audioMgr.mode = AudioManager.MODE_NORMAL
        }
    }

    fun applyRemoteStatus(next: String) {
        if (finished) return
        val wasAnswered = status == "ANSWERED"
        status = next
        if (!wasAnswered && next == "ANSWERED" && !call.incoming) {
            runCatching {
                val v = if (Build.VERSION.SDK_INT >= 31) (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
                else @Suppress("DEPRECATION") (ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator)
                if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createOneShot(80, VibrationEffect.DEFAULT_AMPLITUDE))
                else @Suppress("DEPRECATION") v.vibrate(80)
            }
        }
        if (next in setOf("DECLINED", "MISSED", "ENDED", "BUSY")) {
            finished = true
            com.bucks.app.data.Push.cancelCall(ctx, call.row.id)
            releaseLocal()
            onClose()
        }
    }

    fun finish(endStatus: String = "ENDED") {
        if (finished) return
        finished = true
        com.bucks.app.data.Push.cancelCall(ctx, call.row.id)
        call.roomId?.let { com.bucks.app.data.Push.cancelRoomCall(ctx, it) }
        releaseLocal()
        onClose()
        val callId = call.row.id
        val rid = call.roomId
        CoroutineScope(Dispatchers.IO).launch {
            runCatching {
                if (rid != null) Backend.respondCallRoom(rid, if (endStatus == "DECLINED") "DECLINED" else "LEFT")
                else Backend.endCall(callId, endStatus)
            }
        }
    }

    // Loop distinct gentle phone ringtone + vibration while an incoming call is ringing on screen.
    val owner = LocalLifecycleOwner.current
    var visible by remember { mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) }
    DisposableEffect(owner) {
        val obs = LifecycleEventObserver { _, _ -> visible = owner.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) }
        owner.lifecycle.addObserver(obs); onDispose { owner.lifecycle.removeObserver(obs) }
    }
    val ringingNow = call.incoming && !acceptedLocally && !connected && status == "RINGING" && visible
    DisposableEffect(ringingNow) {
        var player: MediaPlayer? = null
        var buzz: Vibrator? = null
        if (ringingNow) {
            player = runCatching {
                MediaPlayer().apply {
                    setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    ctx.resources.openRawResourceFd(com.bucks.app.R.raw.call_ring).use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                    isLooping = true; prepare(); start()
                }
            }.getOrNull()
            buzz = runCatching {
                val v = if (Build.VERSION.SDK_INT >= 31) (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
                else @Suppress("DEPRECATION") (ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator)
                val wave = longArrayOf(0, 500, 300, 500, 1200)
                if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createWaveform(wave, 0)) else @Suppress("DEPRECATION") v.vibrate(wave, 0)
                v
            }.getOrNull()
        }
        onDispose { runCatching { player?.stop() }; runCatching { player?.release() }; runCatching { buzz?.cancel() } }
    }

    val inTalk = connected && status == "ANSWERED"
    val callerRinging = !call.incoming && status == "RINGING" && visible && errorMsg == null
    // Keep screen awake during video calls and turn screen off near the ear on voice earpiece calls.
    DisposableEffect(camOn, remoteVideo != null) {
        val prev = hostView.keepScreenOn
        if (camOn || remoteVideo != null) hostView.keepScreenOn = true
        onDispose { hostView.keepScreenOn = prev }
    }
    DisposableEffect(inTalk, speaker, camOn, remoteVideo != null) {
        var wl: PowerManager.WakeLock? = null
        if (inTalk && !speaker && !camOn && remoteVideo == null) {
            wl = runCatching {
                val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "bucks:call-proximity")
                    .apply { setReferenceCounted(false); acquire(2 * 60 * 60 * 1000L) }
            }.getOrNull()
        }
        onDispose { runCatching { if (wl?.isHeld == true) wl.release() } }
    }
    // Lightweight unread ping for in-call chat drawer.
    DisposableEffect(call.row.conversationId) {
        val (ch, flow) = Backend.liveMessages(call.row.conversationId)
        val job = scope.launch {
            runCatching {
                flow.collect { msg ->
                    if (msg.senderId != myId && !showChat) hasUnreadChat = true
                }
            }
        }
        onDispose { job.cancel(); Backend.releaseChannel(ch) }
    }
    DisposableEffect(callerRinging) {
        var rb: MediaPlayer? = null
        if (callerRinging) {
            rb = runCatching {
                MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    ctx.resources.openRawResourceFd(com.bucks.app.R.raw.ringback).use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                    isLooping = true; prepare(); start()
                }
            }.getOrNull()
        }
        onDispose { runCatching { rb?.stop() }; runCatching { rb?.release() } }
    }

    // Intercept hardware Back so users don't navigate behind the full-screen call overlay.
    BackHandler {
        when {
            inTalk -> confirmEnd = true
            call.incoming && !acceptedLocally -> finish("DECLINED")
            else -> finish("ENDED")
        }
    }

    // Track remote updates for this 1:1 call (hangup, decline, answer) + fallback poll if Realtime drops.
    LaunchedEffect(call.row.id, call.roomId) {
        if (call.roomId != null) return@LaunchedEffect
        while (!finished) {
            delay(2_500)
            if (finished) break
            Backend.fetchCall(call.row.id)?.let { applyRemoteStatus(it.status) }
        }
    }
    DisposableEffect(call.row.id, call.roomId) {
        if (call.roomId != null) {
            onDispose { releaseLocal() }
        } else {
            val (ch, flow) = Backend.liveCallUpdates(call.row.id)
            val job = scope.launch {
                runCatching {
                    flow.collect { upd -> applyRemoteStatus(upd.status) }
                }
            }
            onDispose {
                job.cancel()
                Backend.releaseChannel(ch)
                releaseLocal()
            }
        }
    }

    // Permission check helper
    val neededPerms = remember(isVideo) {
        if (isVideo) arrayOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.CAMERA)
        else arrayOf(Manifest.permission.RECORD_AUDIO)
    }
    var permsGranted by remember(call.row.id) {
        mutableStateOf(neededPerms.all { ContextCompat.checkSelfPermission(ctx, it) == PackageManager.PERMISSION_GRANTED })
    }
    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { res ->
        permsGranted = res.values.all { it }
        if (!permsGranted) errorMsg = "Microphone${if (isVideo) " and camera" else ""} permission is required for calls."
    }
    val camPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            camOn = true
            speaker = true
            audioMgr.isSpeakerphoneOn = true
            scope.launch {
                runCatching {
                    room.localParticipant.setCameraEnabled(true)
                    localVideo = room.localParticipant.getTrackPublication(Track.Source.CAMERA)?.track as? LocalVideoTrack
                }
            }
        }
    }

    // Connect LiveKit room once accepted and permissions granted
    LaunchedEffect(call.row.id, acceptedLocally, permsGranted, retryTick) {
        if (!acceptedLocally) return@LaunchedEffect
        if (!permsGranted) {
            permLauncher.launch(neededPerms)
            return@LaunchedEffect
        }
        errorMsg = null
        launch {
            runCatching {
                room.events.collect { ev ->
                    when (ev) {
                        is RoomEvent.TrackSubscribed -> {
                            val t = ev.track
                            if (t is VideoTrack) remoteVideo = t
                        }
                        is RoomEvent.TrackUnsubscribed -> {
                            if (ev.track == remoteVideo) remoteVideo = null
                        }
                        is RoomEvent.Connected -> { connected = true; reconnecting = false }
                        is RoomEvent.TrackE2EEStateEvent -> {
                            if (ev.participant != room.localParticipant) CallRoomEncryption.trouble(ev.state)?.let { e2eeTrouble = it }
                        }
                        is RoomEvent.Reconnecting -> reconnecting = true
                        is RoomEvent.Reconnected -> reconnecting = false
                        is RoomEvent.ConnectionQualityChanged -> {
                            if (ev.participant == room.localParticipant) connQuality = ev.quality
                        }
                        is RoomEvent.Disconnected -> {
                            reconnecting = false
                            if (connected) finish("ENDED")
                        }
                        else -> {}
                    }
                }
            }
        }
        runCatching {
            if (retryTick > 0 && !connected) runCatching { room.disconnect() }
            var mediaKey: String? = null
            val tok = if (call.roomId != null) {
                if (!answeredOnServer) {
                    Backend.respondCallRoom(call.roomId, "JOINED")
                    answeredOnServer = true
                    status = "ANSWERED"
                }
                Backend.fetchCallRoomToken(call.roomId)
            } else {
                mediaKey = if (call.incoming) {
                    crypto.forIncoming(alreadyAnswered = answeredOnServer).also { answeredOnServer = true }
                } else {
                    crypto.forOutgoing { snapshotFlow { status }.first { it == "ANSWERED" } }
                }
                Backend.fetchCallToken(call.row.id)
            }
            audioMgr.mode = AudioManager.MODE_IN_COMMUNICATION
            audioMgr.isSpeakerphoneOn = speaker
            CallRoomEncryption.configure(room, mediaKey)
            room.connect(tok.url, tok.token)
            encrypted = CallRoomEncryption.isEncrypted(room, mediaKey)
            connected = true
            room.localParticipant.setMicrophoneEnabled(true)
            if (isVideo) {
                room.localParticipant.setCameraEnabled(true)
                val pub = room.localParticipant.getTrackPublication(Track.Source.CAMERA)
                localVideo = pub?.track as? LocalVideoTrack
            }
        }.onFailure { e ->
            runCatching {
                audioMgr.isSpeakerphoneOn = false
                audioMgr.mode = AudioManager.MODE_NORMAL
            }
            errorMsg = e.message ?: "Could not connect the call."
        }
    }

    // Duration timer ticks only once the callee actually answers and the media room is connected.
    LaunchedEffect(inTalk) {
        if (!inTalk) { secs = 0; return@LaunchedEffect }
        com.bucks.app.data.CallForegroundService.start(ctx, call.row.id, call.peerName)
        while (true) {
            delay(1000)
            secs++
        }
    }

    // Auto-timeout unanswered calls after 45 seconds (paused when showing an error with Retry).
    LaunchedEffect(call.row.id, inTalk, errorMsg) {
        if (inTalk || errorMsg != null) return@LaunchedEffect
        delay(45_000)
        if (!inTalk && errorMsg == null && status != "ANSWERED") finish("MISSED")
    }

    Surface(Modifier.fillMaxSize(), color = Color(0xFF0B0B0F)) {
        Box(
            Modifier.fillMaxSize().background(
                Brush.verticalGradient(listOf(Color(0xFF1A1B26), Color(0xFF101016), Color(0xFF09090D)))
            )
        ) {
            // Remote video background (video calls)
            remoteVideo?.let { rv ->
                LiveKitVideoView(room, rv, Modifier.fillMaxSize())
            }

            // Center peer avatar & call state (voice calls or before remote video arrives)
            if (remoteVideo == null) {
                Column(
                    Modifier.align(Alignment.Center).padding(horizontal = 32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    val isRingingState = status == "RINGING" && errorMsg == null
                    val ringColor = if (call.incoming) Color(0xFF22C55E) else Color(0xFFF59E0B)
                    Box(
                        Modifier.size(132.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        if (isRingingState) {
                            Box(
                                Modifier.size(132.dp).clip(CircleShape)
                                    .border(2.dp, ringColor.copy(alpha = 0.55f), CircleShape)
                            )
                        }
                        Box(
                            Modifier.size(112.dp).clip(CircleShape)
                                .background(if (inTalk) Color(0xFF16A34A).copy(alpha = 0.16f) else Color.White.copy(alpha = 0.06f))
                                .border(
                                    width = if (inTalk || isRingingState) 2.dp else 1.dp,
                                    color = when {
                                        inTalk -> Color(0xFF22C55E)
                                        isRingingState -> ringColor
                                        else -> Color.White.copy(alpha = 0.14f)
                                    },
                                    shape = CircleShape
                                ),
                            contentAlignment = Alignment.Center
                        ) {
                            Avatar(initials(call.peerName), size = 92, photoUrl = vm.social.photoOf(peerId))
                        }
                    }
                    Spacer(Modifier.height(18.dp))
                    Text(
                        call.peerName,
                        style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.Bold),
                        color = Color.White,
                        textAlign = TextAlign.Center
                    )
                    Spacer(Modifier.height(10.dp))
                    val pillColor = when {
                        errorMsg != null -> Color(0xFFB3261E).copy(alpha = 0.35f)
                        reconnecting -> Color(0xFFF59E0B).copy(alpha = 0.28f)
                        inTalk -> Color(0xFF16A34A).copy(alpha = 0.28f)
                        status == "RINGING" -> ringColor.copy(alpha = 0.24f)
                        else -> Color.White.copy(alpha = 0.12f)
                    }
                    val dotColor = when {
                        errorMsg != null -> Color(0xFFFFB4AB)
                        reconnecting -> Color(0xFFFBBF24)
                        inTalk -> Color(0xFF4ADE80)
                        status == "RINGING" -> ringColor
                        else -> Color.White.copy(alpha = 0.7f)
                    }
                    Surface(shape = CircleShape, color = pillColor) {
                        Row(
                            Modifier.padding(horizontal = 14.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            if (inTalk) SignalBars(connQuality)
                            Box(Modifier.size(8.dp).clip(CircleShape).background(dotColor))
                            Text(
                                when {
                                    errorMsg != null -> errorMsg!!
                                    reconnecting -> "Reconnecting…"
                                    inTalk -> "Connected · %d:%02d".format(secs / 60, secs % 60)
                                    call.incoming && !acceptedLocally -> if (isVideo) "Incoming video call…" else "Incoming voice call…"
                                    status == "ANSWERED" -> "Answered · Connecting…"
                                    else -> "Ringing…"
                                },
                                style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.SemiBold),
                                color = if (errorMsg != null) Color(0xFFFFB4AB) else Color.White,
                                textAlign = TextAlign.Center
                            )
                        }
                    }
                    if (errorMsg != null) {
                        Spacer(Modifier.height(14.dp))
                        FilledTonalButton(
                            onClick = {
                                if (!permsGranted) permLauncher.launch(neededPerms)
                                else retryTick++
                            },
                            colors = ButtonDefaults.filledTonalButtonColors(
                                containerColor = Color.White.copy(alpha = 0.16f),
                                contentColor = Color.White
                            )
                        ) {
                            Icon(Icons.Rounded.Refresh, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(if (!permsGranted) "Grant permission" else "Try again")
                        }
                    } else if (inTalk && encrypted) {
                        Spacer(Modifier.height(8.dp))
                        CallLockLine(encrypted, e2eeTrouble)
                    }
                }
            } else {
                // Compact top overlay during active video call
                Column(
                    Modifier.align(Alignment.TopStart).statusBarsPadding().padding(20.dp)
                ) {
                    Text(call.peerName, style = MaterialTheme.typography.titleMedium, color = Color.White)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (inTalk) SignalBars(connQuality)
                        Text(
                            when {
                                reconnecting -> "Reconnecting…"
                                inTalk -> "Connected · %d:%02d".format(secs / 60, secs % 60)
                                else -> "Ringing…"
                            },
                            style = MaterialTheme.typography.labelMedium,
                            color = if (reconnecting) Color(0xFFFBBF24) else Color.White.copy(alpha = 0.8f)
                        )
                    }
                    if (inTalk) CallLockLine(encrypted, e2eeTrouble)
                }
            }

            // Seamless mid-call "+ Add" button (promotes active 1:1 call to a multi-party room without dropping anyone).
            if (inTalk) {
                Surface(
                    onClick = {
                        if (encrypted) android.widget.Toast.makeText(ctx, ctx.getString(com.bucks.app.R.string.call_enc_no_add), android.widget.Toast.LENGTH_LONG).show()
                        else showAddPeer = true
                    },
                    shape = CircleShape,
                    color = Color.White.copy(alpha = 0.16f),
                    modifier = Modifier.align(Alignment.TopStart).statusBarsPadding().padding(top = if (remoteVideo != null) 70.dp else 16.dp, start = 16.dp)
                ) {
                    Row(
                        Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        Icon(Icons.Rounded.PersonAdd, "Add person", Modifier.size(16.dp), tint = Color.White)
                        Text("Add", style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold), color = Color.White)
                    }
                }
            }

            // Picture-in-Picture local video preview
            if (camOn && localVideo != null) {
                Box(
                    Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(top = 20.dp, end = 16.dp)
                        .size(width = 104.dp, height = 148.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .border(1.dp, Color.White.copy(alpha = 0.3f), RoundedCornerShape(18.dp))
                ) {
                    LiveKitVideoView(room, localVideo!!, Modifier.fillMaxSize())
                }
            }

            // Bottom controls
            Column(
                Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 36.dp, start = 20.dp, end = 20.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(22.dp)
            ) {
                if (call.incoming && !acceptedLocally) {
                    Row(horizontalArrangement = Arrangement.spacedBy(26.dp), verticalAlignment = Alignment.CenterVertically) {
                        CallRoundAction(
                            icon = Icons.Rounded.CallEnd,
                            label = "Decline",
                            container = Color(0xFFDC2626),
                            content = Color.White,
                            big = true
                        ) { finish("DECLINED") }
                        CallRoundAction(
                            icon = Icons.Rounded.ChatBubbleOutline,
                            label = "Reply",
                            container = Color.White.copy(alpha = 0.16f),
                            content = Color.White
                        ) { showQuickReply = true }
                        CallRoundAction(
                            icon = if (isVideo) Icons.Rounded.Videocam else Icons.Rounded.Call,
                            label = "Accept",
                            container = Color(0xFF16A34A),
                            content = Color.White,
                            big = true
                        ) {
                            com.bucks.app.data.Push.cancelCall(ctx, call.row.id)
                            acceptedLocally = true
                        }
                    }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        CallRoundAction(
                            icon = if (muted) Icons.Rounded.MicOff else Icons.Rounded.Mic,
                            label = if (muted) "Unmute" else "Mute",
                            container = if (muted) Color.White else Color.White.copy(alpha = 0.16f),
                            content = if (muted) Color.Black else Color.White
                        ) {
                            val next = !muted
                            muted = next
                            scope.launch { runCatching { room.localParticipant.setMicrophoneEnabled(!next) } }
                        }
                        CallRoundAction(
                            icon = when {
                                audioRouteLabel.contains("BT", true) || audioRouteLabel.contains("Head", true) -> Icons.Rounded.BluetoothAudio
                                speaker -> Icons.Rounded.VolumeUp
                                else -> Icons.Rounded.Hearing
                            },
                            label = audioRouteLabel,
                            container = if (speaker || audioRouteLabel !in setOf("Earpiece")) Color.White else Color.White.copy(alpha = 0.16f),
                            content = if (speaker || audioRouteLabel !in setOf("Earpiece")) Color.Black else Color.White
                        ) {
                            if (Build.VERSION.SDK_INT >= 31) {
                                showAudioRoutes = true
                            } else {
                                speaker = !speaker
                                audioRouteLabel = if (speaker) "Speaker" else "Earpiece"
                                audioMgr.isSpeakerphoneOn = speaker
                            }
                        }
                        CallRoundAction(
                            icon = if (camOn) Icons.Rounded.Videocam else Icons.Rounded.VideocamOff,
                            label = if (camOn) "Cam off" else "Video",
                            container = if (camOn) Color.White else Color.White.copy(alpha = 0.16f),
                            content = if (camOn) Color.Black else Color.White
                        ) {
                            val next = !camOn
                            if (next && ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                                camPermLauncher.launch(Manifest.permission.CAMERA)
                            } else {
                                camOn = next
                                if (next && !speaker) { speaker = true; audioMgr.isSpeakerphoneOn = true }
                                scope.launch {
                                    runCatching {
                                        room.localParticipant.setCameraEnabled(next)
                                        localVideo = if (next) {
                                            room.localParticipant.getTrackPublication(Track.Source.CAMERA)?.track as? LocalVideoTrack
                                        } else null
                                    }
                                }
                            }
                        }
                        Box {
                            CallRoundAction(
                                icon = Icons.Rounded.ChatBubbleOutline,
                                label = "Chat",
                                container = if (showChat) Color.White else Color.White.copy(alpha = 0.16f),
                                content = if (showChat) Color.Black else Color.White
                            ) {
                                hasUnreadChat = false
                                showChat = true
                            }
                            if (hasUnreadChat) {
                                Box(
                                    Modifier.align(Alignment.TopEnd).padding(top = 2.dp, end = 6.dp)
                                        .size(10.dp).clip(CircleShape).background(Color(0xFF22C55E))
                                )
                            }
                        }
                        if (camOn) {
                            CallRoundAction(
                                icon = Icons.Rounded.Cameraswitch,
                                label = "Flip",
                                container = Color.White.copy(alpha = 0.16f),
                                content = Color.White
                            ) {
                                runCatching { localVideo?.switchCamera() }
                            }
                        }
                    }
                    CallRoundAction(
                        icon = Icons.Rounded.CallEnd,
                        label = "End",
                        container = Color(0xFFDC2626),
                        content = Color.White,
                        big = true
                    ) { if (inTalk) confirmEnd = true else finish("ENDED") }
                }
            }
        }
    }
    if (showAddPeer) {
        AddParticipantSheet(
            callId = call.row.id,
            roomId = call.roomId,
            excludeIds = setOf(myId, peerId),
            onAdded = { name ->
                showAddPeer = false
                vm.toast("Ringing $name into this call…")
            },
            onError = { msg -> vm.toast(msg) },
            onDismiss = { showAddPeer = false }
        )
    }
    if (showAudioRoutes && Build.VERSION.SDK_INT >= 31) {
        AudioRouteSheet(
            audioMgr = audioMgr,
            onPicked = { label, isSpk ->
                audioRouteLabel = label
                speaker = isSpk
                showAudioRoutes = false
            },
            onDismiss = { showAudioRoutes = false }
        )
    }
    if (showQuickReply) {
        QuickReplyDeclineSheet(
            onSelect = { text ->
                showQuickReply = false
                // The call screen closes right away; a reply that didn't go is said, so the caller isn't left without an answer unknowingly.
                CoroutineScope(Dispatchers.IO).launch {
                    runCatching { Backend.send(call.row.conversationId, myId, text) }
                        .onFailure { if (it !is kotlinx.coroutines.CancellationException) withContext(Dispatchers.Main) { vm.toast(Str.get(R.string.call_reply_failed)) } }
                }
                finish("DECLINED")
            },
            onDismiss = { showQuickReply = false }
        )
    }
    if (showChat) {
        InCallChatSheet(
            conversationId = call.row.conversationId,
            myId = myId,
            peerName = call.peerName,
            onDismiss = { showChat = false }
        )
    }
    if (confirmEnd) {
        AlertDialog(
            onDismissRequest = { confirmEnd = false },
            title = { Text("End call?") },
            text = { Text("You are currently in a call with ${call.peerName}.") },
            confirmButton = {
                TextButton(onClick = { confirmEnd = false; finish("ENDED") }) {
                    Text("End call", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmEnd = false }) { Text("Keep talking") }
            }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddParticipantSheet(
    callId: String,
    roomId: String?,
    excludeIds: Set<String>,
    onAdded: (String) -> Unit,
    onError: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var people by remember { mutableStateOf<List<InboxRow>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var inviting by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) {
        runCatching { Backend.inbox() }
            .onSuccess { list ->
                people = list.filter { it.kind == "DIRECT" && it.otherId != null && it.otherId !in excludeIds }
            }
        loading = false
    }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text("Add someone to this call", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            Text("They'll join this same room without dropping the call.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(12.dp))
            when {
                loading -> Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                people.isEmpty() -> Text("No other direct contacts found yet.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 20.dp))
                else -> LazyColumn(Modifier.fillMaxWidth().heightIn(max = 320.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(people, key = { it.conversationId }) { row ->
                        val pid = row.otherId ?: return@items
                        val name = row.otherName?.takeIf { it.isNotBlank() } ?: "Bucks contact"
                        Surface(
                            onClick = {
                                if (inviting != null) return@Surface
                                inviting = pid
                                scope.launch {
                                    runCatching {
                                        if (roomId != null) Backend.inviteToCallRoom(roomId, listOf(pid))
                                        else Backend.promoteCallToRoom(callId, listOf(pid))
                                    }
                                        .onSuccess { onAdded(name) }
                                        .onFailure { e -> onError(e.message ?: "Could not add $name.") }
                                    inviting = null
                                }
                            },
                            shape = RoundedCornerShape(14.dp),
                            color = MaterialTheme.colorScheme.surfaceVariant
                        ) {
                            Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Avatar(initials(name), size = 40)
                                Text(name, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                                if (inviting == pid) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                                else Icon(Icons.Rounded.PersonAdd, "Invite")
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun InCallChatSheet(
    conversationId: String,
    myId: String,
    peerName: String,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var rows by remember(conversationId) { mutableStateOf<List<MessageRow>>(emptyList()) }
    var draft by remember(conversationId) { mutableStateOf("") }
    var sending by remember(conversationId) { mutableStateOf(false) }
    // A message that didn't go comes back into the box with a line saying so; a chat that can't load says that, not nothing.
    var sendFailed by remember(conversationId) { mutableStateOf(false) }
    var loadFailed by remember(conversationId) { mutableStateOf(false) }
    val listState = rememberLazyListState()

    suspend fun load() {
        runCatching { Backend.messages(conversationId, limit = 40) }
            .onSuccess { list ->
                rows = list.filter { it.deletedAt == null && it.attachment?.get("type")?.toString() != "\"call\"" }; loadFailed = false
            }
            .onFailure { if (it !is kotlinx.coroutines.CancellationException) loadFailed = true }
    }

    LaunchedEffect(conversationId) {
        load()
        while (true) {
            delay(3_000)
            load()
        }
    }
    LaunchedEffect(rows.size) {
        if (rows.isNotEmpty()) listState.animateScrollToItem(rows.lastIndex)
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.62f).navigationBarsPadding().imePadding().padding(horizontal = 16.dp)) {
            Text("Chat with $peerName", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            Spacer(Modifier.height(10.dp))
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(rows, key = { it.id }) { m ->
                    val mine = m.senderId == myId
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = if (mine) Arrangement.End else Arrangement.Start) {
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = if (mine) Color(0xFF811FF0) else MaterialTheme.colorScheme.surfaceVariant
                        ) {
                            Text(
                                m.body.ifBlank { "Attachment" },
                                color = if (mine) Color.White else MaterialTheme.colorScheme.onSurfaceVariant,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            if (sendFailed) Text(stringResource(R.string.call_chat_send_failed), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(bottom = 6.dp))
            else if (loadFailed && rows.isEmpty()) Text(stringResource(R.string.gl_load_failed), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(bottom = 6.dp))
            Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = draft,
                    onValueChange = { draft = it; sendFailed = false },
                    placeholder = { Text("Send message, PIN or address…") },
                    singleLine = true,
                    modifier = Modifier.weight(1f)
                )
                FilledIconButton(
                    enabled = draft.isNotBlank() && !sending,
                    onClick = {
                        val text = draft.trim()
                        if (text.isEmpty()) return@FilledIconButton
                        draft = ""
                        sending = true; sendFailed = false
                        scope.launch {
                            val sent = try { Backend.send(conversationId, myId, text); true } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { false }
                            sending = false
                            if (!sent) { if (draft.isBlank()) draft = text; sendFailed = true } else load()
                        }
                    }
                ) {
                    Icon(Icons.Rounded.Send, "Send")
                }
            }
        }
    }
}

@Composable
private fun SignalBars(quality: ConnectionQuality) {
    val (lit, tint) = when (quality) {
        ConnectionQuality.EXCELLENT, ConnectionQuality.GOOD -> 3 to Color(0xFF4ADE80)
        ConnectionQuality.POOR -> 2 to Color(0xFFFBBF24)
        ConnectionQuality.LOST -> 1 to Color(0xFFF87171)
        ConnectionQuality.UNKNOWN -> 2 to Color.White.copy(alpha = 0.55f)
    }
    Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        listOf(5.dp, 8.dp, 11.dp).forEachIndexed { i, h ->
            Box(
                Modifier.width(3.dp).height(h).clip(RoundedCornerShape(1.dp))
                    .background(if (i < lit) tint else Color.White.copy(alpha = 0.25f))
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AudioRouteSheet(
    audioMgr: AudioManager,
    onPicked: (String, Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    val devices = remember {
        if (Build.VERSION.SDK_INT >= 31) audioMgr.availableCommunicationDevices
            .distinctBy { it.type to it.productName.toString() }
        else emptyList()
    }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Audio output", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            if (Build.VERSION.SDK_INT >= 31) {
                devices.forEach { d ->
                    val label = when (d.type) {
                        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Speaker"
                        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "Earpiece"
                        AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET -> d.productName.toString().ifBlank { "Bluetooth" }
                        AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_HEADSET -> "Headset"
                        else -> d.productName.toString().ifBlank { "Audio device" }
                    }
                    val shortLabel = when (d.type) {
                        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Speaker"
                        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "Earpiece"
                        AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET -> "BT"
                        else -> "Headset"
                    }
                    val isSpk = d.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    val icon = when (d.type) {
                        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> Icons.Rounded.VolumeUp
                        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> Icons.Rounded.Hearing
                        AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET -> Icons.Rounded.BluetoothAudio
                        else -> Icons.Rounded.Headset
                    }
                    Surface(
                        onClick = {
                            runCatching {
                                audioMgr.setCommunicationDevice(d)
                                audioMgr.isSpeakerphoneOn = isSpk
                            }
                            onPicked(shortLabel, isSpk)
                        },
                        shape = RoundedCornerShape(14.dp),
                        color = MaterialTheme.colorScheme.surfaceVariant
                    ) {
                        Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(icon, label)
                            Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                            if (audioMgr.communicationDevice?.id == d.id) Icon(Icons.Rounded.Check, "Active", tint = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun QuickReplyDeclineSheet(
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val replies = listOf(
        "Busy right now — I'll call back in 10 min",
        "Please message me here",
        "Driving right now — call later"
    )
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Decline with quick reply", style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
            replies.forEach { r ->
                Surface(
                    onClick = { onSelect(r) },
                    shape = RoundedCornerShape(14.dp),
                    color = MaterialTheme.colorScheme.surfaceVariant
                ) {
                    Text(r, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.fillMaxWidth().padding(14.dp))
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun CallRoundAction(
    icon: ImageVector,
    label: String,
    container: Color,
    content: Color,
    big: Boolean = false,
    onClick: () -> Unit,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FilledIconButton(
            onClick = onClick,
            modifier = Modifier.size(if (big) 70.dp else 56.dp),
            shape = CircleShape,
            colors = IconButtonDefaults.filledIconButtonColors(containerColor = container, contentColor = content)
        ) {
            Icon(icon, label, Modifier.size(if (big) 30.dp else 24.dp))
        }
        Text(label, style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.8f))
    }
}

@Composable
private fun LiveKitVideoView(room: Room, track: VideoTrack, modifier: Modifier = Modifier) {
    AndroidView(
        modifier = modifier,
        factory = { context ->
            SurfaceViewRenderer(context).apply {
                room.initVideoRenderer(this)
                track.addRenderer(this)
                tag = track
            }
        },
        update = { view ->
            val prev = view.tag as? VideoTrack
            if (prev !== track) {
                runCatching { prev?.removeRenderer(view) }
                runCatching { track.addRenderer(view) }
                view.tag = track
            }
        },
        onRelease = { view ->
            val prev = view.tag as? VideoTrack
            runCatching { prev?.removeRenderer(view) }
            runCatching { view.release() }
        }
    )
}
