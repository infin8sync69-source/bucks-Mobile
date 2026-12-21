package com.bucks.app.ui.pro

import android.app.Activity
import com.bucks.app.data.ProOrderResponse
import com.razorpay.Checkout
import com.razorpay.PaymentData
import org.json.JSONObject

/**
 * Bridges Razorpay's Activity-level PaymentResultWithDataListener callback back to the active Compose screen.
 * Safe across recompositions; cleared when the callback fires or screen disposes.
 */
object RazorpayBridge {
    private var onSuccess: ((orderId: String, paymentId: String, signature: String) -> Unit)? = null
    private var onError: ((code: Int, message: String) -> Unit)? = null

    fun startCheckout(
        activity: Activity,
        order: ProOrderResponse,
        onPaid: (orderId: String, paymentId: String, signature: String) -> Unit,
        onFail: (code: Int, message: String) -> Unit,
    ) {
        onSuccess = onPaid
        onError = onFail
        val checkout = Checkout()
        checkout.setKeyID(order.keyId)
        val options = JSONObject().apply {
            put("name", "Bucks Pro")
            put("description", "Bucks Pro · ${order.planLabel.ifBlank { order.planCode }}")
            put("order_id", order.orderId)
            put("currency", order.currency)
            put("amount", order.amountPaise)
            put("theme", JSONObject().put("color", "#6D28D9"))
            put("prefill", JSONObject().apply {
                if (order.name.isNotBlank()) put("name", order.name)
                if (order.phone.isNotBlank()) put("contact", order.phone)
            })
            put("notes", JSONObject().put("plan_code", order.planCode))
        }
        try {
            checkout.open(activity, options)
        } catch (e: Exception) {
            onSuccess = null
            onError = null
            onFail(-1, e.message ?: "Could not open Razorpay checkout.")
        }
    }

    fun dispatchSuccess(paymentId: String?, data: PaymentData?) {
        val cb = onSuccess
        onSuccess = null
        onError = null
        val oid = data?.orderId.orEmpty()
        val pid = paymentId ?: data?.paymentId.orEmpty()
        val sig = data?.signature.orEmpty()
        if (oid.isNotBlank() && pid.isNotBlank() && sig.isNotBlank()) {
            cb?.invoke(oid, pid, sig)
        }
    }

    fun dispatchError(code: Int, response: String?) {
        val cb = onError
        onSuccess = null
        onError = null
        val msg = when {
            code == Checkout.PAYMENT_CANCELED -> "Payment cancelled."
            !response.isNullOrBlank() -> response.take(180)
            else -> "Payment could not be completed."
        }
        cb?.invoke(code, msg)
    }

    fun clear() {
        onSuccess = null
        onError = null
    }
}
