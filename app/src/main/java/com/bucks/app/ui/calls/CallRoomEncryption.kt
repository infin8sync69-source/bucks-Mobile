package com.bucks.app.ui.calls

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.CallEncryptionRules
import io.livekit.android.e2ee.BaseKeyProvider
import io.livekit.android.e2ee.E2EEOptions
import io.livekit.android.e2ee.E2EEState
import io.livekit.android.room.Room

/**
 * LiveKit frame encryption (SFrame, AES-GCM) for a 1:1 call, set up with LiveKit's own key provider in shared-key mode and its default
 * ratchet settings. The key comes from CallEncryptionSession; nothing here makes or changes keys.
 */
object CallRoomEncryption {
    /** Sets up frame encryption with [key], or none when [key] is null. Call before Room.connect. */
    fun configure(room: Room, key: String?) {
        room.e2eeOptions = key?.let { k -> E2EEOptions(keyProvider = BaseKeyProvider().apply { setSharedKey(k, null) }) }
    }

    /** True once the room connected with encryption on. */
    fun isEncrypted(room: Room, key: String?): Boolean = key != null && room.e2eeManager != null

    /** For the other phone's tracks: true when its media can't be decrypted, false when it decrypts, null while it is starting. */
    fun trouble(state: E2EEState): Boolean? = when (state) {
        E2EEState.OK, E2EEState.KEY_RATCHETED -> false
        E2EEState.MISSING_KEY, E2EEState.ENCRYPTION_FAILED, E2EEState.DECRYPTION_FAILED, E2EEState.INTERNAL_ERROR -> true
        E2EEState.NEW -> null
    }
}

/** The small line under the call status: a lock only while the call really is encrypted, a warning when decrypting fails. */
@Composable
fun CallLockLine(encrypted: Boolean, trouble: Boolean, modifier: Modifier = Modifier) {
    if (!encrypted) return
    val ok = CallEncryptionRules.showLock(encrypted, trouble)
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        val tint = if (ok) Color.White.copy(alpha = 0.6f) else Color(0xFFFBBF24)
        Icon(if (ok) Icons.Rounded.Lock else Icons.Rounded.Warning, null, Modifier.size(12.dp), tint = tint)
        Text(
            stringResource(if (ok) R.string.call_enc_lock else R.string.call_enc_trouble),
            style = MaterialTheme.typography.labelSmall,
            color = tint
        )
    }
}
