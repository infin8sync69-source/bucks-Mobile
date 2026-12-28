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

const val PRO_PAYMENT_LINK_BASE = "https://razorpay.me/@buckstech"
const val DEFAULT_FREE_ORDERS_LIMIT = 100

@Serializable
data class ProPlan(
    val code: String,
    val track: String = "BUSINESS",
    val label: String,
    val months: Int,
    @SerialName("price_paise") val pricePaise: Int,
    val badge: String? = null,
    @SerialName("sort_order") val sortOrder: Int = 0,
    @SerialName("payment_url") val paymentUrl: String? = null,
) {
    val rupees: Int get() = pricePaise / 100
    val perMonthRupees: Int get() = if (months > 0) (rupees / months) else rupees
    val paymentLinkUrl: String get() = paymentUrl?.takeIf { it.isNotBlank() } ?: "$PRO_PAYMENT_LINK_BASE/$rupees"
}

@Serializable
data class ProStatus(
    @SerialName("is_pro") val isPro: Boolean = false,
    @SerialName("is_trial") val isTrial: Boolean = false,
    @SerialName("trial_eligible") val trialEligible: Boolean = false,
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
    @SerialName("orders_used") val ordersUsed: Int = 0,
    @SerialName("free_orders_limit") val freeOrdersLimit: Int? = null,
    @SerialName("orders_remaining") val ordersRemaining: Int? = null,
    @SerialName("subscription_required") val subscriptionRequired: Boolean? = null,
    @SerialName("paid_active") val paidActive: Boolean? = null,
)

/** Computed Pro access and 100-order starter quota state across updated and pre-migration backends. */
data class ProAccess(
    val isPro: Boolean,
    val paidActive: Boolean,
    val ordersUsed: Int,
    val freeOrdersLimit: Int,
    val ordersRemaining: Int,
    val subscriptionRequired: Boolean,
)

/** Evaluates [ProStatus] into [ProAccess]. No upfront payment is requested; notifications begin at 100 orders. */
fun resolveProAccess(status: ProStatus?): ProAccess {
    val st = status ?: return ProAccess(
        isPro = true,
        paidActive = false,
        ordersUsed = 0,
        freeOrdersLimit = DEFAULT_FREE_ORDERS_LIMIT,
        ordersRemaining = DEFAULT_FREE_ORDERS_LIMIT,
        subscriptionRequired = false,
    )
    val limit = (st.freeOrdersLimit ?: DEFAULT_FREE_ORDERS_LIMIT).coerceAtLeast(0)
    val used = st.ordersUsed.coerceAtLeast(0)
    val paid = st.paidActive ?: (st.isPro && !st.isTrial && !st.validTill.isNullOrBlank())
    val subRequired = st.subscriptionRequired ?: (used >= limit && !paid)
    val remaining = (st.ordersRemaining ?: (limit - used)).coerceAtLeast(0)
    val isPro = when {
        paid -> true
        subRequired -> false
        else -> st.isPro || used < limit
    }
    return ProAccess(
        isPro = isPro,
        paidActive = paid,
        ordersUsed = used,
        freeOrdersLimit = limit,
        ordersRemaining = remaining,
        subscriptionRequired = subRequired,
    )
}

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

/** Single unified Bucks Pro subscription plans (server always sets the charged amount). */
val DEFAULT_PRO_PLANS = listOf(
    ProPlan("PRO_1M", "BUSINESS", "1 month", 1, 19900, null, 1, "$PRO_PAYMENT_LINK_BASE/199"),
    ProPlan("PRO_3M", "BUSINESS", "3 months", 3, 49900, "Save 16%", 2, "$PRO_PAYMENT_LINK_BASE/499"),
    ProPlan("PRO_6M", "BUSINESS", "6 months", 6, 69900, "Save 41% · Popular", 3, "$PRO_PAYMENT_LINK_BASE/699"),
    ProPlan("PRO_12M", "BUSINESS", "12 months", 12, 129900, "Save 46% · Best value", 4, "$PRO_PAYMENT_LINK_BASE/1299"),
)

private val proJson = Json { ignoreUnknownKeys = true }

suspend fun Backend.proPlans(): List<ProPlan> =
    client.postgrest.from("pro_plans")
        .select { order("sort_order", Order.ASCENDING) }
        .decodeList()

suspend fun Backend.myProStatus(): ProStatus =
    client.postgrest.rpc("my_pro_status").decodeList<ProStatus>().firstOrNull() ?: ProStatus()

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

/** Reactive app-wide Bucks Pro membership holder (single plan unlocks Businesses, Services & Vehicles). */
object ProState {
    var status by mutableStateOf<ProStatus?>(null)
        private set
    var plans by mutableStateOf<List<ProPlan>>(DEFAULT_PRO_PLANS)
        private set
    var loaded by mutableStateOf(false)
        private set

    /** Active Bucks Pro access (free up to 100 orders, then via monthly subscription). */
    val access: ProAccess get() = resolveProAccess(status)
    val isPro: Boolean get() = access.isPro
    val paidActive: Boolean get() = access.paidActive
    val ordersUsed: Int get() = access.ordersUsed
    val freeOrdersLimit: Int get() = access.freeOrdersLimit
    val ordersRemaining: Int get() = access.ordersRemaining
    val subscriptionRequired: Boolean get() = access.subscriptionRequired

    /** Back-compat alias — unified under the single Bucks Pro subscription. */
    val isBikePro: Boolean get() = isPro

    fun plansFor(@Suppress("UNUSED_PARAMETER") track: String = "BUSINESS"): List<ProPlan> =
        plans.filter { it.track.equals("BUSINESS", ignoreCase = true) }
            .ifEmpty { DEFAULT_PRO_PLANS }

    suspend fun refresh() {
        runCatching { Backend.proPlans() }.getOrNull()?.filter { it.track.equals("BUSINESS", ignoreCase = true) }?.takeIf { it.isNotEmpty() }?.let { plans = it }
        status = runCatching { Backend.myProStatus() }.getOrNull() ?: status ?: ProStatus()
        loaded = true
    }

    fun markActive(@Suppress("UNUSED_PARAMETER") track: String, planCode: String?, planLabel: String?, validTill: String?, @Suppress("UNUSED_PARAMETER") isTrial: Boolean = false) {
        val cur = status ?: ProStatus()
        status = cur.copy(
            isPro = true,
            isTrial = false,
            trialEligible = false,
            paidActive = true,
            subscriptionRequired = false,
            planCode = planCode,
            planLabel = planLabel,
            validTill = validTill,
            daysLeft = cur.daysLeft.takeIf { it > 0 } ?: 30,
        )
        loaded = true
    }

    fun signedOut() {
        status = null
        loaded = false
    }
}
