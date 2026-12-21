package com.bucks.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.bucks.app.BuildConfig
import com.google.firebase.auth.FirebaseAuth
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.net.HttpURLConnection
import java.net.URL

@Serializable
data class ProPlan(
    val code: String,
    val track: String = "BUSINESS",
    val label: String,
    val months: Int,
    @SerialName("price_paise") val pricePaise: Int,
    val badge: String? = null,
    @SerialName("sort_order") val sortOrder: Int = 0,
) {
    val rupees: Int get() = pricePaise / 100
    val perMonthRupees: Int get() = if (months > 0) (rupees / months) else rupees
}

@Serializable
data class ProStatus(
    @SerialName("is_pro") val isPro: Boolean = false,
    @SerialName("is_trial") val isTrial: Boolean = false,
    @SerialName("trial_eligible") val trialEligible: Boolean = true,
    @SerialName("plan_code") val planCode: String? = null,
    @SerialName("plan_label") val planLabel: String? = null,
    @SerialName("valid_from") val validFrom: String? = null,
    @SerialName("valid_till") val validTill: String? = null,
    @SerialName("days_left") val daysLeft: Int = 0,
    @SerialName("bike_pro") val bikePro: Boolean = false,
    @SerialName("bike_plan_code") val bikePlanCode: String? = null,
    @SerialName("bike_plan_label") val bikePlanLabel: String? = null,
    @SerialName("bike_valid_till") val bikeValidTill: String? = null,
    @SerialName("bike_days_left") val bikeDaysLeft: Int = 0,
)

@Serializable
data class ProTrialResponse(
    val ok: Boolean = false,
    @SerialName("is_trial") val isTrial: Boolean = true,
    val track: String = "BUSINESS",
    @SerialName("plan_code") val planCode: String? = null,
    @SerialName("plan_label") val planLabel: String? = null,
    @SerialName("valid_till") val validTill: String? = null,
)

@Serializable
data class ProOrderResponse(
    @SerialName("order_id") val orderId: String,
    @SerialName("key_id") val keyId: String,
    @SerialName("amount_paise") val amountPaise: Int,
    val currency: String = "INR",
    @SerialName("plan_code") val planCode: String,
    @SerialName("plan_label") val planLabel: String = "",
    val months: Int = 1,
    val name: String = "",
    val phone: String = "",
)

@Serializable
data class ProVerifyResponse(
    val ok: Boolean = false,
    @SerialName("already_paid") val alreadyPaid: Boolean = false,
    val track: String = "BUSINESS",
    @SerialName("valid_till") val validTill: String? = null,
    @SerialName("plan_code") val planCode: String? = null,
    @SerialName("plan_label") val planLabel: String? = null,
)

/** Fallback display plans shown if the table has not been applied yet (server always sets the charged amount). */
val DEFAULT_PRO_PLANS = listOf(
    ProPlan("PRO_1M", "BUSINESS", "1 month", 1, 49900, null, 1),
    ProPlan("PRO_6M", "BUSINESS", "6 months", 6, 249900, "Save 16% · Popular", 2),
    ProPlan("PRO_12M", "BUSINESS", "12 months", 12, 449900, "Save 25% · Best value", 3),
    ProPlan("BIKE_1M", "BIKE", "1 month", 1, 19900, null, 4),
    ProPlan("BIKE_6M", "BIKE", "6 months", 6, 99900, "Save 16% · Popular", 5),
    ProPlan("BIKE_12M", "BIKE", "12 months", 12, 179900, "Save 25% · Best value", 6),
)

private val proJson = Json { ignoreUnknownKeys = true }

suspend fun Backend.proPlans(): List<ProPlan> =
    client.postgrest.from("pro_plans")
        .select { order("sort_order", Order.ASCENDING) }
        .decodeList()

suspend fun Backend.myProStatus(): ProStatus =
    client.postgrest.rpc("my_pro_status").decodeList<ProStatus>().firstOrNull() ?: ProStatus()

suspend fun Backend.claimProTrial(): ProTrialResponse =
    client.postgrest.rpc("claim_pro_trial").decodeAs()

private suspend fun callProEdgeFunction(name: String, jsonBody: String): String = withContext(Dispatchers.IO) {
    val fb = FirebaseAuth.getInstance().currentUser?.getIdToken(false)?.await()?.token
        ?: error("Please sign in again to continue.")
    val conn = URL("${BuildConfig.SUPABASE_URL.trimEnd('/')}/functions/v1/$name").openConnection() as HttpURLConnection
    try {
        conn.requestMethod = "POST"
        conn.doOutput = true
        conn.connectTimeout = 10_000
        conn.readTimeout = 20_000
        conn.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
        conn.setRequestProperty("Authorization", "Bearer $fb")
        conn.setRequestProperty("Content-Type", "application/json")
        conn.outputStream.use { it.write(jsonBody.toByteArray(Charsets.UTF_8)) }
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
        if (code !in 200..299) {
            val msg = runCatching {
                Regex(""""error"\s*:\s*"([^"]+)"""").find(body)?.groupValues?.get(1)
            }.getOrNull()
            error(msg ?: "Payment service error ($code).")
        }
        body
    } finally {
        conn.disconnect()
    }
}

suspend fun Backend.createProOrder(planCode: String): ProOrderResponse {
    val raw = callProEdgeFunction("razorpay-create-order", """{"plan_code":"$planCode"}""")
    return proJson.decodeFromString(ProOrderResponse.serializer(), raw)
}

suspend fun Backend.verifyProPayment(orderId: String, paymentId: String, signature: String): ProVerifyResponse {
    val body = """{"order_id":"$orderId","payment_id":"$paymentId","signature":"$signature"}"""
    val raw = callProEdgeFunction("razorpay-verify-payment", body)
    return proJson.decodeFromString(ProVerifyResponse.serializer(), raw)
}

/** Reactive app-wide Bucks Pro membership holder (Business Pro + 2-Wheeler Delivery Pro). */
object ProState {
    var status by mutableStateOf<ProStatus?>(null)
        private set
    var plans by mutableStateOf<List<ProPlan>>(DEFAULT_PRO_PLANS)
        private set
    var loaded by mutableStateOf(false)
        private set

    /** Active Business Pro membership (lists Products / Services). */
    val isPro: Boolean get() = status?.isPro == true

    /** Active 2-Wheeler Delivery Pro membership (attaches a 2-wheeler for delivery). */
    val isBikePro: Boolean get() = status?.bikePro == true

    fun plansFor(track: String): List<ProPlan> =
        plans.filter { it.track.equals(track, ignoreCase = true) }
            .ifEmpty { DEFAULT_PRO_PLANS.filter { it.track.equals(track, ignoreCase = true) } }

    suspend fun refresh() {
        runCatching { Backend.proPlans() }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { plans = it }
        status = runCatching { Backend.myProStatus() }.getOrNull() ?: ProStatus()
        loaded = true
    }

    fun markActive(track: String, planCode: String?, planLabel: String?, validTill: String?, isTrial: Boolean = false) {
        val cur = status ?: ProStatus()
        status = if (track.equals("BIKE", ignoreCase = true)) {
            cur.copy(
                bikePro = true,
                bikePlanCode = planCode,
                bikePlanLabel = planLabel,
                bikeValidTill = validTill,
                bikeDaysLeft = cur.bikeDaysLeft.takeIf { it > 0 } ?: 30,
            )
        } else {
            cur.copy(
                isPro = true,
                isTrial = isTrial,
                trialEligible = false,
                planCode = planCode,
                planLabel = planLabel,
                validTill = validTill,
                daysLeft = cur.daysLeft.takeIf { it > 0 } ?: 30,
            )
        }
        loaded = true
    }

    fun signedOut() {
        status = null
        loaded = false
    }
}
