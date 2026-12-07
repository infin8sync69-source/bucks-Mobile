package com.bucks.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.bucks.app.data.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * What is being reported: [type] is POST, COMMENT, MOMENT, MESSAGE, PROFILE, LISTING, REVIEW or JOB. [what] names it in the sheet
 * ("post", "Asha's profile"). [authorId] and [authorName], when known, let the sheet offer to block the person too.
 */
data class ReportTarget(val type: String, val id: String, val what: String, val authorId: String? = null, val authorName: String? = null)

/**
 * Reports and the staff moderation queue (reports.sql). Any screen calls [ask]; the app shell shows the report sheet for [asking].
 * Same shape as [Services]: Compose state plus actions wrapped in go { }, so every failure reaches the person as a toast.
 */
class Reports(private val scope: CoroutineScope, private val social: Social, private val toast: (String) -> Unit) {
    /** The thing the report sheet is open for, or null. */
    var asking by mutableStateOf<ReportTarget?>(null); private set
    var sending by mutableStateOf(false); private set
    /** Ids reported on this phone since sign-in: lists drop them at once (the server already hides them from me). */
    val hidden = mutableStateListOf<String>()
    var mine by mutableStateOf<List<MyReportRow>>(emptyList()); private set
    var mineLoaded by mutableStateOf(false); private set
    var queue by mutableStateOf<List<ReportCase>>(emptyList()); private set
    var queueLoaded by mutableStateOf(false); private set

    private fun go(block: suspend () -> Unit) = scope.launch { try { block() } catch (e: CancellationException) { throw e } catch (e: Exception) { toast(friendly(e)) } }
    private fun friendly(e: Exception): String {
        val m = e.message ?: return "Couldn't reach Bucks. Check your connection and try again."
        return (Regex("\"message\"\\s*:\\s*\"([^\"]+)\"").find(m)?.groupValues?.get(1) ?: m.lineSequence().first().substringAfter("ERROR: "))
            .take(160).replaceFirstChar { it.uppercase() }
    }

    fun ask(t: ReportTarget) { asking = t }
    fun close() { asking = null }

    /** Sends the report, then blocks the author if asked. The thing disappears from my lists either way. */
    fun send(t: ReportTarget, reason: String, note: String, alsoBlock: Boolean) = go {
        sending = true
        try {
            Backend.report(t.type, t.id, reason, note.trim())
            if (t.type in HIDES_FOR_REPORTER) hidden.add(t.id)
            asking = null
            if (alsoBlock && t.authorId != null && t.authorId != social.me?.id) social.block(t.authorId)
            else toast("Thanks. Bucks will look at it and tell you what we decide.")
            if (t.type == "POST") social.refreshFeed()
        } finally { sending = false }
    }

    fun loadMine() = go { mine = Backend.myReports(); mineLoaded = true }

    // ---------- Bucks staff ----------
    fun loadQueue() = go { queue = Backend.reportsToReview(); queueLoaded = true }
    fun resolve(c: ReportCase, action: String, note: String) = go {
        Backend.resolveReport(c.targetType, c.targetId, action, note.trim())
        queue = queue.filterNot { it.targetType == c.targetType && it.targetId == c.targetId }
        toast(when (action) { "DISMISS" -> "Dismissed. The reporters are told it stays."; "BAN" -> "Taken down and the account is banned."
            else -> if (c.targetType == "LISTING") "Listing suspended." else "Taken down. The author is told why." })
    }

    /** The next account on this phone starts clean. */
    fun signedOut() { asking = null; hidden.clear(); mine = emptyList(); mineLoaded = false; queue = emptyList(); queueLoaded = false }

    companion object {
        /** What the server stops showing the reporter (hidden_for_me): the same set disappears from lists here. */
        val HIDES_FOR_REPORTER = setOf("POST", "COMMENT", "MOMENT", "REVIEW")
        /** "post" -> "Post", for staff cards and My reports. */
        fun typeLabel(t: String) = when (t) { "MOMENT" -> "Moment"; else -> t.lowercase().replaceFirstChar { it.uppercase() } }
    }
}
