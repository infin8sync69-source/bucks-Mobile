package com.bucks.app.data

import io.github.jan.supabase.postgrest.postgrest
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/**
 * Reports and moderation (supabase/migrations/reports.sql). Anyone reports a post, comment, Moment, message, profile, listing, review
 * or job; Bucks staff decide.
 */

/** A report I filed (my_reports). status: OPEN, ACTIONED, DISMISSED; [outcome] is what Bucks told me. */
@Serializable data class MyReportRow(
    val id: String, @SerialName("target_type") val targetType: String, @SerialName("target_id") val targetId: String, val reason: String,
    val status: String = "OPEN", val outcome: String = "", val summary: String = "",
    @SerialName("created_at") val createdAt: String = "", @SerialName("resolved_at") val resolvedAt: String? = null,
)

/** One reported thing waiting for staff (reports_to_review): every open report on it, folded together. priority 3 = a child at risk. */
@Serializable data class ReportCase(
    @SerialName("target_type") val targetType: String, @SerialName("target_id") val targetId: String,
    @SerialName("author_id") val authorId: String? = null, @SerialName("author_name") val authorName: String = "",
    val reports: Int = 0, val reasons: List<String> = emptyList(), val notes: List<String> = emptyList(),
    val snapshot: JsonObject = JsonObject(emptyMap()), val media: List<String> = emptyList(),
    val held: Boolean = false, val priority: Int = 1,
    @SerialName("first_at") val firstAt: String = "", @SerialName("last_at") val lastAt: String = "",
) {
    /** The reported text as it was when reported: a post or message body, a comment, a review, a name or a title. */
    val text: String get() = listOf("body", "comment", "caption", "title", "name", "description", "bio", "attachment")
        .firstNotNullOfOrNull { k -> snapshot[k]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } } ?: ""
}

/** The reasons a person can pick, in the order the sheet shows them; the server checks the same list. */
val REPORT_REASONS = listOf(
    "SPAM" to "Spam", "SCAM" to "Scam or fraud", "HARASSMENT" to "Harassment or bullying", "HATE" to "Hate speech",
    "SEXUAL" to "Nudity or sexual content", "CHILD_SAFETY" to "Puts a child at risk", "VIOLENCE" to "Violence or threats",
    "SELF_HARM" to "Self-harm or suicide", "IMPERSONATION" to "Pretending to be someone else", "ILLEGAL" to "Illegal goods or services",
    "PRIVACY" to "Shares someone's private information", "OTHER" to "Something else",
)
fun reportReasonLabel(r: String) = REPORT_REASONS.firstOrNull { it.first == r }?.second ?: r.lowercase().replaceFirstChar { it.uppercase() }

private val rdb get() = Backend.client.postgrest

/** Files the report; reporting the same thing again returns the same report. */
suspend fun Backend.report(type: String, id: String, reason: String, note: String) {
    rdb.rpc("report", buildJsonObject { put("p_type", type); put("p_target", id); put("p_reason", reason); put("p_note", note) })
}
suspend fun Backend.myReports(): List<MyReportRow> = rdb.rpc("my_reports").decodeList()
suspend fun Backend.reportsToReview(): List<ReportCase> = rdb.rpc("reports_to_review").decodeList()
/** action: DISMISS, REMOVE or BAN. */
suspend fun Backend.resolveReport(type: String, id: String, action: String, note: String) {
    rdb.rpc("resolve_report", buildJsonObject { put("p_type", type); put("p_target", id); put("p_action", action); put("p_note", note) })
}
