package com.bucks.app.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.bucks.app.BuildConfig
import com.bucks.app.data.Backend
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** legal_status(): the version everyone must have accepted, and the latest I accepted (0: none). */
@Serializable data class LegalStatus(val required: Int = 1, val accepted: Int = 0)

suspend fun Backend.legalStatus(): LegalStatus? = client.postgrest.rpc("legal_status").decodeList<LegalStatus>().firstOrNull()
suspend fun Backend.acceptLegal(version: Int) { client.postgrest.rpc("accept_legal", buildJsonObject { put("p_version", version) }) }

/**
 * The privacy policy and terms of use (web/, supabase/migrations/consent.sql). [required] is set while the signed-in person has not
 * accepted the current version; the app shell then shows only the consent screen. A failed check never blocks the app: it is asked
 * again at the next sign-in or launch.
 */
class Legal(private val scope: CoroutineScope, private val toast: (String) -> Unit) {
    var required by mutableStateOf<Int?>(null); private set
    var accepting by mutableStateOf(false); private set

    fun check() {
        if (!Backend.enabled) return
        scope.launch {
            try { val s = Backend.legalStatus(); required = s?.takeIf { it.accepted < it.required }?.required }
            catch (e: CancellationException) { throw e } catch (_: Exception) {}
        }
    }

    fun accept() {
        val v = required ?: return
        scope.launch {
            accepting = true
            try { Backend.acceptLegal(v); required = null }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { toast("Couldn't save that. Check your connection and try again."); check() }
            finally { accepting = false }
        }
    }

    fun signedOut() { required = null }

    companion object {
        val base: String get() = BuildConfig.LEGAL_URL.trimEnd('/')
        val privacy get() = "$base/privacy"
        val terms get() = "$base/terms"
        val grievance get() = "$base/privacy#grievance"
        fun open(ctx: Context, url: String) { runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } }
    }
}
