package com.bucks.app.data

import com.bucks.app.BuildConfig

/**
 * Optional soft-upgrade gate backed by `public.settings` (`min_app_version_android`, encoded as
 * `major * 10000 + minor * 100 + patch`, e.g. `10203` for `1.2.3`).
 * When the setting row is absent or unreachable, returns null so launches are never blocked.
 */
object VersionGate {
    const val SETTING_KEY = "min_app_version_android"

    fun code(version: String): Int {
        val parts = version.split(".").mapNotNull { it.trim().toIntOrNull() }
        val major = parts.getOrElse(0) { 0 }
        val minor = parts.getOrElse(1) { 0 }
        val patch = parts.getOrElse(2) { 0 }
        return major * 10_000 + minor * 100 + patch
    }

    fun format(code: Int): String {
        if (code <= 0) return ""
        return "${code / 10_000}.${(code / 100) % 100}.${code % 100}"
    }

    suspend fun checkUpdateNeeded(currentVersion: String = BuildConfig.VERSION_NAME): String? {
        val minCode = runCatching { Backend.settingValue(SETTING_KEY)?.toInt() }.getOrNull() ?: return null
        if (minCode <= 0) return null
        return if (code(currentVersion) < minCode) format(minCode) else null
    }
}
