package com.bucks.app.ui.calls

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import com.bucks.app.data.Backend
import com.bucks.app.data.CallRow
import com.bucks.app.data.answerCall
import com.bucks.app.data.endCall
import com.bucks.app.data.fetchCall
import com.bucks.app.data.fetchCallToken
import com.bucks.app.data.liveCallUpdates
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.initials
import io.livekit.android.LiveKit
import io.livekit.android.events.RoomEvent
import io.livekit.android.events.collect
import io.livekit.android.renderer.SurfaceViewRenderer
import io.livekit.android.room.Room
import io.livekit.android.room.track.LocalVideoTrack
import io.livekit.android.room.track.Track
import io.livekit.android.room.track.VideoTrack
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Active call session shared across BucksAppUi (started from chat or received via Realtime). */
data class ActiveCall(
    val row: CallRow,
    val peerName: String,
    val incoming: Boolean,
    val autoAnswer: Boolean = false,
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
    var muted by remember(call.row.id) { mutableStateOf(false) }
    var speaker by remember(call.row.id) { mutableStateOf(isVideo) }
    var camOn by remember(call.row.id) { mutableStateOf(isVideo) }
    var secs by remember(call.row.id) { mutableIntStateOf(0) }
    var remoteVideo by remember(call.row.id) { mutableStateOf<VideoTrack?>(null) }
    var localVideo by remember(call.row.id) { mutableStateOf<LocalVideoTrack?>(null) }
    var retryTick by remember(call.row.id) { mutableIntStateOf(0) }
    var confirmEnd by remember(call.row.id) { mutableStateOf(false) }

    val room: Room = remember(call.row.id) { LiveKit.create(ctx.applicationContext) }

    fun releaseLocal() {
        if (released) return
        released = true
        runCatching { room.disconnect() }
        runCatching { room.release() }
        runCatching {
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
        releaseLocal()
        onClose()
        val callId = call.row.id
        CoroutineScope(Dispatchers.IO).launch {
            runCatching { Backend.endCall(callId, endStatus) }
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

    // Track remote updates for this call (hangup, decline, answer) + fallback poll if Realtime drops.
    LaunchedEffect(call.row.id) {
        while (!finished) {
            delay(2_500)
            if (finished) break
            Backend.fetchCall(call.row.id)?.let { applyRemoteStatus(it.status) }
        }
    }
    DisposableEffect(call.row.id) {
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
                        is RoomEvent.Connected -> connected = true
                        is RoomEvent.Disconnected -> {
                            if (connected) finish("ENDED")
                        }
                        else -> {}
                    }
                }
            }
        }
        runCatching {
            if (retryTick > 0 && !connected) runCatching { room.disconnect() }
            if (call.incoming && !answeredOnServer) {
                Backend.answerCall(call.row.id)
                answeredOnServer = true
            }
            val tok = Backend.fetchCallToken(call.row.id)
            audioMgr.mode = AudioManager.MODE_IN_COMMUNICATION
            audioMgr.isSpeakerphoneOn = speaker
            room.connect(tok.url, tok.token)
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
        while (true) {
            delay(1000)
            secs++
        }
    }

    // Auto-timeout unanswered calls after 45 seconds (paused when showing an error with Retry).
    LaunchedEffect(call.row.id, inTalk, errorMsg) {
        if (inTalk || errorMsg != null) return@LaunchedEffect
        delay(45_000)
        if (!inTalk && errorMsg == null) finish("MISSED")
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
                            Avatar(initials(call.peerName), size = 92)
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
                        inTalk -> Color(0xFF16A34A).copy(alpha = 0.28f)
                        status == "RINGING" -> ringColor.copy(alpha = 0.24f)
                        else -> Color.White.copy(alpha = 0.12f)
                    }
                    val dotColor = when {
                        errorMsg != null -> Color(0xFFFFB4AB)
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
                            Box(Modifier.size(8.dp).clip(CircleShape).background(dotColor))
                            Text(
                                when {
                                    errorMsg != null -> errorMsg!!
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
                    } else if (inTalk) {
                        Spacer(Modifier.height(8.dp))
                        Text(
                            "Encrypted via LiveKit · Bucks",
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.White.copy(alpha = 0.52f)
                        )
                    }
                }
            } else {
                // Compact top overlay during active video call
                Column(
                    Modifier.align(Alignment.TopStart).statusBarsPadding().padding(20.dp)
                ) {
                    Text(call.peerName, style = MaterialTheme.typography.titleMedium, color = Color.White)
                    Text(if (inTalk) "Connected · %d:%02d".format(secs / 60, secs % 60) else "Ringing…", style = MaterialTheme.typography.labelMedium, color = Color.White.copy(alpha = 0.8f))
                }
            }

            // Picture-in-Picture local video preview
            if (isVideo && camOn && localVideo != null) {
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
                    Row(horizontalArrangement = Arrangement.spacedBy(48.dp), verticalAlignment = Alignment.CenterVertically) {
                        CallRoundAction(
                            icon = Icons.Rounded.CallEnd,
                            label = "Decline",
                            container = Color(0xFFDC2626),
                            content = Color.White,
                            big = true
                        ) { finish("DECLINED") }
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
                    Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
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
                            icon = if (speaker) Icons.Rounded.VolumeUp else Icons.Rounded.Hearing,
                            label = if (speaker) "Speaker" else "Earpiece",
                            container = if (speaker) Color.White else Color.White.copy(alpha = 0.16f),
                            content = if (speaker) Color.Black else Color.White
                        ) {
                            speaker = !speaker
                            audioMgr.isSpeakerphoneOn = speaker
                        }
                        if (isVideo) {
                            CallRoundAction(
                                icon = if (camOn) Icons.Rounded.Videocam else Icons.Rounded.VideocamOff,
                                label = if (camOn) "Camera off" else "Camera on",
                                container = if (!camOn) Color.White else Color.White.copy(alpha = 0.16f),
                                content = if (!camOn) Color.Black else Color.White
                            ) {
                                val next = !camOn
                                camOn = next
                                scope.launch {
                                    runCatching {
                                        room.localParticipant.setCameraEnabled(next)
                                        if (next) {
                                            localVideo = room.localParticipant.getTrackPublication(Track.Source.CAMERA)?.track as? LocalVideoTrack
                                        }
                                    }
                                }
                            }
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
                    ) { finish("ENDED") }
                }
            }
        }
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
