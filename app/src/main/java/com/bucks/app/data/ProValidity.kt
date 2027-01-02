package com.bucks.app.data

import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * What the Bucks Pro card's validity bar shows (iOS `proValidity` in BucksCore/ProValidity.swift):
 * [fraction] is how full the bar is (0..1) and [value] is the VALIDITY line.
 */
data class ProValidity(val fraction: Float, val value: String, val paid: Boolean)

private val PRO_IST: ZoneId = ZoneId.of("Asia/Kolkata")

private fun parseProInstant(iso: String?): Instant? {
    val s = iso?.trim()?.replace(" ", "T")?.takeIf { it.isNotEmpty() } ?: return null
    return runCatching { OffsetDateTime.parse(s).toInstant() }.getOrNull()
        ?: runCatching { Instant.parse(s) }.getOrNull()
        ?: runCatching { LocalDate.parse(s.take(10)).atStartOfDay(PRO_IST).toInstant() }.getOrNull()
}

/** Length of a plan in months: from the known plan codes, then "PRO_3M", then "3 months"; 1 when nothing says. */
fun proPlanMonths(planCode: String?, planLabel: String?): Int {
    DEFAULT_PRO_PLANS.firstOrNull { it.code == planCode }?.let { return it.months }
    planCode?.let { Regex("(\\d+)\\s*M", RegexOption.IGNORE_CASE).find(it)?.groupValues?.get(1)?.toIntOrNull() }?.takeIf { it > 0 }?.let { return it }
    planLabel?.let { Regex("(\\d+)\\s*month", RegexOption.IGNORE_CASE).find(it)?.groupValues?.get(1)?.toIntOrNull() }?.takeIf { it > 0 }?.let { return it }
    return 1
}

private fun monthsLabel(months: Int) = if (months == 1) "1 month" else "$months months"

/**
 * Before a paid subscription the bar is the 100 free orders: remaining / limit, "N / 100 orders".
 * Once paid it is the time left in the current period: (till - now) / (till - from), "Till 10 Apr 2027 · 3 months".
 * A missing valid-from counts back the plan's length from valid-till.
 */
fun proValidity(
    access: ProAccess,
    status: ProStatus?,
    now: Instant = Instant.now(),
    locale: Locale = Locale.getDefault(),
): ProValidity {
    if (!access.paidActive) {
        val limit = access.freeOrdersLimit.coerceAtLeast(1)
        val remaining = access.ordersRemaining.coerceIn(0, limit)
        return ProValidity(remaining.toFloat() / limit.toFloat(), "$remaining / $limit orders", paid = false)
    }
    val months = proPlanMonths(status?.planCode, status?.planLabel)
    val plan = status?.planLabel?.takeIf { it.isNotBlank() } ?: monthsLabel(months)
    val till = parseProInstant(status?.validTill) ?: return ProValidity(1f, plan, paid = true)
    val from = parseProInstant(status?.validFrom)
        ?: till.atZone(PRO_IST).minusMonths(months.toLong()).toInstant()
    val total = till.toEpochMilli() - from.toEpochMilli()
    val left = till.toEpochMilli() - now.toEpochMilli()
    val fraction = if (total <= 0) (if (left > 0) 1f else 0f) else (left.toDouble() / total.toDouble()).toFloat().coerceIn(0f, 1f)
    val day = till.atZone(PRO_IST).format(DateTimeFormatter.ofPattern("d MMM yyyy", locale))
    return ProValidity(fraction, "Till $day · $plan", paid = true)
}

/** The Bucks Pro card's status pill: "Active", "Renew" once the free orders are used up, or the licence's plan and state. */
fun proStatusPill(access: ProAccess, licencePlanLabel: String?, licenceState: String?): String = when {
    access.paidActive -> "Active"
    access.subscriptionRequired -> "Renew"
    licencePlanLabel != null && licenceState != null ->
        "$licencePlanLabel · ${licenceState.lowercase().replaceFirstChar { it.uppercase() }}"
    else -> "Active"
}
