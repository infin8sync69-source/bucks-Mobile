package com.bucks.app.ui.screens

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.bucks.app.data.Picked
import com.bucks.app.ui.BucksViewModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

private val VOICE_DUR_REGEX = Regex("""voice_(\d+)s\.""")

/** Parses duration seconds encoded in `voice_<N>s.m4a`, or 0 if unavailable. */
internal fun parseVoiceDurationSec(name: String): Int =
    VOICE_DUR_REGEX.find(name)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0

internal fun formatVoiceClock(sec: Int): String {
    val s = sec.coerceAtLeast(0)
    return "%d:%02d".format(s / 60, s % 60)
}

/** Lightweight AAC (.m4a) voice-note recorder (~240 KB/min, plays natively on Android & iOS). */
internal class VoiceRecorder(private val ctx: Context) {
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var startedAtMs: Long = 0L

    val isRecording: Boolean get() = recorder != null

    fun start(): Boolean {
        cancel()
        val out = File(ctx.cacheDir, "voice_${System.currentTimeMillis()}.m4a")
        return runCatching {
            val r = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(ctx) else @Suppress("DEPRECATION") MediaRecorder()
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioSamplingRate(22050)
            r.setAudioChannels(1)
            r.setAudioEncodingBitRate(32_000)
            r.setMaxDuration(300_000)
            r.setOutputFile(out.absolutePath)
            r.prepare()
            r.start()
            recorder = r
            file = out
            startedAtMs = System.currentTimeMillis()
            true
        }.getOrElse {
            runCatching { out.delete() }
            false
        }
    }

    fun stopAndBuild(): Picked? {
        val r = recorder ?: return null
        val out = file
        val elapsedSec = ((System.currentTimeMillis() - startedAtMs) / 1000L).toInt().coerceAtLeast(1)
        recorder = null
        file = null
        startedAtMs = 0L
        val stopped = runCatching { r.stop() }.isSuccess
        runCatching { r.reset(); r.release() }
        if (!stopped || out == null || !out.exists() || out.length() < 512L) {
            runCatching { out?.delete() }
            return null
        }
        val bytes = runCatching { out.readBytes() }.getOrNull()
        runCatching { out.delete() }
        if (bytes == null || bytes.isEmpty()) return null
        return Picked(bytes, "voice_${elapsedSec}s.m4a", "audio/mp4")
    }

    fun cancel() {
        val r = recorder
        val out = file
        recorder = null
        file = null
        startedAtMs = 0L
        if (r != null) {
            runCatching { r.stop() }
            runCatching { r.reset(); r.release() }
        }
        runCatching { out?.delete() }
    }
}

/** Shared single-stream voice-note player so starting one note automatically pauses any other. */
internal object VoicePlayerCenter {
    var activePath by mutableStateOf<String?>(null)
        private set
    var playing by mutableStateOf(false)
        private set
    var loadingPath by mutableStateOf<String?>(null)
        private set
    var progress by mutableFloatStateOf(0f)
        private set
    var elapsedSec by mutableIntStateOf(0)
        private set
    var totalSec by mutableIntStateOf(0)
        private set

    private var player: MediaPlayer? = null

    fun toggle(path: String, url: String) {
        if (activePath == path && player != null) {
            val mp = player ?: return
            if (mp.isPlaying) {
                runCatching { mp.pause() }
                playing = false
            } else {
                runCatching { mp.start() }
                playing = true
            }
            return
        }
        stop()
        loadingPath = path
        activePath = path
        val mp = MediaPlayer()
        player = mp
        runCatching {
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .build()
            )
            mp.setDataSource(url)
            mp.setOnPreparedListener { ready ->
                if (player !== ready) return@setOnPreparedListener
                loadingPath = null
                totalSec = (ready.duration / 1000).coerceAtLeast(1)
                progress = 0f
                elapsedSec = 0
                ready.start()
                playing = true
            }
            mp.setOnCompletionListener { done ->
                if (player !== done) return@setOnCompletionListener
                playing = false
                progress = 0f
                elapsedSec = 0
                runCatching { done.seekTo(0) }
            }
            mp.setOnErrorListener { failed, _, _ ->
                if (player === failed) stop()
                true
            }
            mp.prepareAsync()
        }.onFailure {
            stop()
        }
    }

    fun syncProgress() {
        val mp = player ?: return
        if (!playing) return
        runCatching {
            val dur = mp.duration
            val pos = mp.currentPosition
            if (dur > 0) {
                totalSec = (dur / 1000).coerceAtLeast(1)
                elapsedSec = (pos / 1000).coerceAtLeast(0)
                progress = (pos.toFloat() / dur.toFloat()).coerceIn(0f, 1f)
            }
        }
    }

    fun stop() {
        val old = player
        player = null
        activePath = null
        loadingPath = null
        playing = false
        progress = 0f
        elapsedSec = 0
        totalSec = 0
        if (old != null) {
            runCatching { if (old.isPlaying) old.stop() }
            runCatching { old.release() }
        }
    }
}

private val WAVE_BARS = listOf(8, 14, 20, 12, 24, 18, 10, 22, 16, 24, 14, 18, 10, 16, 12, 8)

@Composable
internal fun VoiceNoteBubble(
    vm: BucksViewModel,
    path: String,
    name: String,
    fg: Color,
    accent: Color,
) {
    val scope = rememberCoroutineScope()
    val isThis = VoicePlayerCenter.activePath == path
    val isPlaying = isThis && VoicePlayerCenter.playing
    val isLoading = VoicePlayerCenter.loadingPath == path
    val frac = if (isThis) VoicePlayerCenter.progress else 0f
    val namedDur = remember(name) { parseVoiceDurationSec(name) }
    val shownTotal = if (isThis && VoicePlayerCenter.totalSec > 0) VoicePlayerCenter.totalSec else namedDur
    val shownElapsed = if (isThis && (isPlaying || VoicePlayerCenter.elapsedSec > 0)) VoicePlayerCenter.elapsedSec else shownTotal

    LaunchedEffect(isPlaying) {
        while (isPlaying) {
            VoicePlayerCenter.syncProgress()
            delay(150)
        }
    }

    Row(
        Modifier.widthIn(min = 216.dp, max = 260.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(fg.copy(alpha = 0.10f))
            .padding(horizontal = 10.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Box(
            Modifier.size(38.dp).clip(CircleShape).background(accent.copy(alpha = 0.18f))
                .clickable(enabled = !isLoading) {
                    if (isThis && !isLoading) {
                        VoicePlayerCenter.toggle(path, "")
                    } else {
                        scope.launch {
                            val url = runCatching { vm.social.fileUrl("chat", path) }.getOrNull()
                            if (url != null) VoicePlayerCenter.toggle(path, url)
                            else vm.toast("Could not play voice message.")
                        }
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            when {
                isLoading -> CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = fg)
                isPlaying -> Icon(Icons.Rounded.Pause, "Pause voice message", Modifier.size(22.dp), tint = fg)
                else -> Icon(Icons.Rounded.PlayArrow, "Play voice message", Modifier.size(24.dp), tint = fg)
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(
                Modifier.fillMaxWidth().height(24.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp)
            ) {
                WAVE_BARS.forEachIndexed { idx, h ->
                    val filled = (idx.toFloat() / WAVE_BARS.size.toFloat()) <= frac && frac > 0f
                    Box(
                        Modifier.weight(1f).height(h.dp).clip(CircleShape)
                            .background(if (filled) accent else fg.copy(alpha = 0.34f))
                    )
                }
            }
            Text(
                if (shownTotal > 0) formatVoiceClock(shownElapsed) else "Voice message",
                style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold),
                color = fg.copy(alpha = 0.85f)
            )
        }
    }
}
