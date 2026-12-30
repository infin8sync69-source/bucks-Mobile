package com.bucks.app.data

import com.bucks.app.BuildConfig
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

@Serializable
data class VendorUndoBanner(
    @SerialName("log_id") val logId: String = "",
    val summary: String = "",
    @SerialName("item_count") val itemCount: Int = 0,
    @SerialName("undo_until") val undoUntil: String = "",
)

@Serializable
data class VendorDailySummary(
    @SerialName("listing_id") val listingId: String = "",
    @SerialName("orders_today") val ordersToday: Int = 0,
    @SerialName("revenue_today") val revenueToday: Long = 0,
    @SerialName("pending_orders") val pendingOrders: Int = 0,
    @SerialName("active_orders") val activeOrders: Int = 0,
    @SerialName("delivered_today") val deliveredToday: Int = 0,
    @SerialName("cancelled_today") val cancelledToday: Int = 0,
    @SerialName("total_items") val totalItems: Int = 0,
    @SerialName("out_of_stock_count") val outOfStockCount: Int = 0,
    @SerialName("low_stock_count") val lowStockCount: Int = 0,
    @SerialName("last_undo") val lastUndo: VendorUndoBanner? = null,
)

data class VendorDiffSnapshot(val price: Int?, val mrp: Int?, val stock: Int?, val inStock: Boolean?)

data class VendorDiffRow(
    val op: String,
    val itemId: String?,
    val name: String,
    val unit: String,
    val before: VendorDiffSnapshot?,
    val after: VendorDiffSnapshot,
    val priceChangePct: Double?,
    val highRisk: Boolean,
)

data class VendorStagedDiff(
    val stagedId: String,
    val summary: String,
    val riskLevel: String,
    val riskReasons: List<String>,
    val itemCount: Int,
    val diffRows: List<VendorDiffRow>,
    val expiresAt: String = "",
)

data class VendorAgentItem(
    val id: String,
    val name: String,
    val price: Int,
    val unit: String,
    val stock: Int?,
    val inStock: Boolean,
)

data class VendorAgentReply(
    val status: String,
    val text: String,
    val route: String = "",
    val staged: VendorStagedDiff? = null,
    val dailySummary: VendorDailySummary? = null,
    val items: List<VendorAgentItem> = emptyList(),
    val actionTool: String? = null,
    val actionArgs: Map<String, String> = emptyMap(),
    val needsClarification: Boolean = false,
    val choices: List<String> = emptyList(),
)

@Serializable
data class VendorAppliedResult(
    @SerialName("log_id") val logId: String = "",
    @SerialName("applied_count") val appliedCount: Int = 0,
    val summary: String = "",
    @SerialName("undo_until") val undoUntil: String = "",
)

@Serializable
data class VendorUndoResult(
    @SerialName("log_id") val logId: String = "",
    @SerialName("restored_count") val restoredCount: Int = 0,
    val summary: String = "",
    @SerialName("stock_adjusted") val stockAdjusted: Boolean = false,
    @SerialName("stock_note") val stockNote: String? = null,
)

/**
 * RPC + Edge Function client for the Vendor Catalogue & Price Agent (supabase/migrations/agent_catalogue.sql).
 * All price/stock writes stay staged on the server until the owner physically taps Apply (and checks the
 * high-risk box if >25% swing, <₹5, or >10 items). 24h Undo reverses the last applied batch atomically.
 */
object BackendAgent {
    private val db get() = Backend.client.postgrest
    private val base get() = BuildConfig.SUPABASE_URL.trimEnd('/')

    suspend fun dailySummary(listingId: String): VendorDailySummary =
        db.rpc("vendor_daily_summary", buildJsonObject { put("p_listing", listingId) }).decodeAs()

    suspend fun applyStaged(stagedId: String, ackHighRisk: Boolean): VendorAppliedResult =
        db.rpc("apply_staged_catalogue_action", buildJsonObject {
            put("p_staged", stagedId)
            put("p_ack_high_risk", ackHighRisk)
        }).decodeAs()

    suspend fun undoChange(logId: String): VendorUndoResult =
        db.rpc("undo_catalogue_change", buildJsonObject { put("p_log", logId) }).decodeAs()

    suspend fun askVendor(listingId: String, text: String, voice: Boolean, lang: String): VendorAgentReply {
        if (!Backend.enabled || base.isBlank()) {
            return VendorAgentReply("unavailable", "Assistant isn't connected right now.")
        }
        val token = Backend.currentAccessToken() ?: return VendorAgentReply("unauthorized", "Please sign in first.")
        val ctx = JSONObject()
            .put("active_role", "VENDOR")
            .put("active_listing_id", listingId)
            .put("lang", lang)
            .put("voice_lang", lang)
        val payload = JSONObject()
            .put("text", text)
            .put("route", "lite")
            .put("voice", voice)
            .put("context", ctx)
            .put("stream", false)
        return withContext(Dispatchers.IO) {
            runCatching {
                val c = URL("$base/functions/v1/assistant").openConnection() as HttpURLConnection
                try {
                    c.requestMethod = "POST"
                    c.doOutput = true
                    c.connectTimeout = 10_000
                    c.readTimeout = 45_000
                    c.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
                    c.setRequestProperty("Authorization", "Bearer $token")
                    c.setRequestProperty("Content-Type", "application/json")
                    c.outputStream.use { it.write(payload.toString().toByteArray()) }
                    val code = c.responseCode
                    when {
                        code == HttpURLConnection.HTTP_UNAUTHORIZED ->
                            VendorAgentReply("unauthorized", "Please sign in again to use Bucks Shop Assistant.")
                        code == 429 ->
                            VendorAgentReply("slow", "Too many requests — wait a moment and try again.")
                        code == HttpURLConnection.HTTP_UNAVAILABLE ->
                            VendorAgentReply("busy", "Shop Assistant is busy right now. Try again in a moment.")
                        code !in 200..299 ->
                            VendorAgentReply("unavailable", "Couldn't reach Bucks Shop Assistant right now.")
                        else ->
                            parseReply(JSONObject(c.inputStream.bufferedReader().use { it.readText() }))
                    }
                } finally {
                    c.disconnect()
                }
            }.getOrElse { VendorAgentReply("unavailable", "Couldn't reach Bucks Shop Assistant right now.") }
        }
    }

    private fun parseReply(j: JSONObject): VendorAgentReply {
        val status = j.optString("status", "unavailable")
        val text = j.optString("text", "")
        val route = j.optString("route", "")
        val staged = j.optJSONObject("staged")?.let(::parseStaged)
        val summary = j.optJSONObject("daily_summary")?.let { s ->
            val undo = s.optJSONObject("last_undo")?.let { u ->
                val logId = u.optString("log_id").trim()
                if (logId.isBlank()) null
                else VendorUndoBanner(logId, u.optString("summary"), u.optInt("item_count"), u.optString("undo_until"))
            }
            VendorDailySummary(
                listingId = s.optString("listing_id"),
                ordersToday = s.optInt("orders_today"),
                revenueToday = s.optLong("revenue_today"),
                pendingOrders = s.optInt("pending_orders"),
                activeOrders = s.optInt("active_orders"),
                deliveredToday = s.optInt("delivered_today"),
                cancelledToday = s.optInt("cancelled_today"),
                totalItems = s.optInt("total_items"),
                outOfStockCount = s.optInt("out_of_stock_count"),
                lowStockCount = s.optInt("low_stock_count"),
                lastUndo = undo,
            )
        }
        val items = j.optJSONArray("vendor_items")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }.map { o ->
                VendorAgentItem(
                    id = o.optString("id"),
                    name = o.optString("name"),
                    price = o.optInt("price"),
                    unit = o.optString("unit"),
                    stock = if (o.isNull("stock")) null else o.optInt("stock"),
                    inStock = o.optBoolean("in_stock", true),
                )
            }
        }.orEmpty()
        val actionObj = j.optJSONObject("action")
        val actionTool = actionObj?.optString("tool")?.takeIf { it.isNotBlank() }
        val actionArgs = actionObj?.optJSONObject("args")?.let { a ->
            a.keys().asSequence().associateWith { a.optString(it) }
        }.orEmpty()
        val choices = j.optJSONArray("choices")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optString(it).takeIf(String::isNotBlank) }
        }.orEmpty()
        return VendorAgentReply(
            status = status,
            text = when (status) {
                "consent" -> "Turn on Cloud AI in Settings to use voice updates."
                "off" -> "Cloud AI is currently turned off."
                "minor" -> "Cloud AI is only available for adult accounts."
                "slow" -> "Too many requests — wait a moment and try again."
                "quota" -> text.ifBlank { "Today's assistant limit is reached. Try again tomorrow." }
                "busy" -> text.ifBlank { "Shop Assistant is busy right now. Try again in a moment." }
                "blocked" -> text.ifBlank { "I can't help with that request. Try a catalogue or sales command." }
                "unavailable" -> text.ifBlank { "Shop Assistant isn't available right now. Try again shortly." }
                "unauthorized" -> text.ifBlank { "Please sign in again to use Bucks Shop Assistant." }
                else -> text.ifBlank { "Couldn't process that. Try rephrasing your shop command." }
            },
            route = route,
            staged = staged,
            dailySummary = summary,
            items = items,
            actionTool = actionTool,
            actionArgs = actionArgs,
            needsClarification = j.optBoolean("needs_clarification"),
            choices = choices,
        )
    }

    private fun parseStaged(o: JSONObject): VendorStagedDiff? {
        val id = o.optString("staged_id")
        if (id.isBlank()) return null
        val reasons = o.optJSONArray("risk_reasons")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optString(it).takeIf(String::isNotBlank) }
        }.orEmpty()
        val rows = o.optJSONArray("diff_rows")?.let(::parseDiffRows).orEmpty()
        return VendorStagedDiff(
            stagedId = id,
            summary = o.optString("summary"),
            riskLevel = o.optString("risk_level", "LOW"),
            riskReasons = reasons,
            itemCount = o.optInt("item_count", rows.size),
            diffRows = rows,
            expiresAt = o.optString("expires_at").takeIf { it != "null" }.orEmpty(),
        )
    }

    private fun parseDiffRows(arr: JSONArray): List<VendorDiffRow> =
        (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }.map { r ->
            fun snap(obj: JSONObject?) = obj?.let {
                VendorDiffSnapshot(
                    price = if (it.isNull("price")) null else it.optInt("price"),
                    mrp = if (it.isNull("mrp")) null else it.optInt("mrp"),
                    stock = if (it.isNull("stock")) null else it.optInt("stock"),
                    inStock = if (it.isNull("in_stock")) null else it.optBoolean("in_stock"),
                )
            }
            val after = snap(r.optJSONObject("after")) ?: VendorDiffSnapshot(null, null, null, null)
            VendorDiffRow(
                op = r.optString("op", "UPDATE"),
                itemId = r.optString("item_id").takeIf { it.isNotBlank() && it != "null" },
                name = r.optString("name"),
                unit = r.optString("unit"),
                before = snap(r.optJSONObject("before")),
                after = after,
                priceChangePct = if (r.isNull("price_change_pct") || !r.has("price_change_pct")) null else r.optDouble("price_change_pct"),
                highRisk = r.optBoolean("high_risk"),
            )
        }
}
