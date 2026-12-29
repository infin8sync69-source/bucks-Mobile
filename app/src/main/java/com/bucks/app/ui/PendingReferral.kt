package com.bucks.app.ui

import java.net.URLDecoder

/** Parsed payload from `https://bucks.app/join?ref=...&role=...&area=...` or `bucks://join?...`. */
data class ReferralLink(
    val ref: String,
    val role: String = "GENERAL",
    val area: String = "",
    val service: String = "",
) {
    /** Destination route token after sign-in: role-aware onboarding shortcut. */
    val targetHint: String
        get() = when (role) {
            "DRIVER", "RIDER" -> "vehicles"
            "BUSINESS", "SERVICE" -> "listings"
            else -> "referrals"
        }
}

/**
 * Pure parser and session holder for incoming referral deep links.
 * Works for custom scheme `bucks://join?...` immediately and `https://bucks.app/join?...`
 * once App Links `assetlinks.json` is hosted on bucks.app.
 */
object PendingReferral {
    private val REF_SAFE_RE = Regex("^[A-Za-z0-9-]{6,40}$")
    private val ROLES = setOf("RIDER", "DRIVER", "BUSINESS", "STORE_RIDER", "SERVICE", "GENERAL")

    @Volatile
    var current: ReferralLink? = null
        private set

    fun parse(rawUrl: String?): ReferralLink? {
        val u = rawUrl?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val lower = u.lowercase()
        val isJoin = lower.startsWith("bucks://join") ||
            lower.startsWith("https://bucks.app/join") ||
            lower.startsWith("http://bucks.app/join") ||
            lower.startsWith("https://www.bucks.app/join")
        if (!isJoin) return null
        val query = u.substringAfter('?', "").substringBefore('#')
        if (query.isEmpty()) return null
        val params = mutableMapOf<String, String>()
        query.split('&').forEach { pair ->
            val k = pair.substringBefore('=', "").lowercase()
            val v = pair.substringAfter('=', "")
            if (k.isNotEmpty() && v.isNotEmpty()) {
                params[k] = runCatching { URLDecoder.decode(v, "UTF-8") }.getOrDefault(v).trim()
            }
        }
        val ref = params["ref"]?.takeIf { REF_SAFE_RE.matches(it) } ?: return null
        val role = params["role"]?.uppercase()?.takeIf { it in ROLES } ?: "GENERAL"
        val area = params["area"].orEmpty().take(40)
        val service = params["service"].orEmpty().uppercase().take(30)
        return ReferralLink(ref = ref, role = role, area = area, service = service)
    }

    fun capture(rawUrl: String?): ReferralLink? = parse(rawUrl)?.also { current = it }

    fun take(): ReferralLink? {
        val link = current
        current = null
        return link
    }
}
