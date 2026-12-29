package com.bucks.app.data

import android.content.Context
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import com.bucks.app.ui.PendingReferral

/**
 * Reads the Google Play Install Referrer string once per install so referral links like
 * `?ref=ABCD1234&role=DRIVER` survive the Play Store hop. Fails silently on sideloads/non-Play devices.
 */
object InstallReferrerReader {
    private const val PREFS_NAME = "bucks_install_ref"
    private const val KEY_CHECKED = "checked_v1"

    fun checkOnce(context: Context, onCaptured: (() -> Unit)? = null) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_CHECKED, false)) return
        val client = runCatching { InstallReferrerClient.newBuilder(context.applicationContext).build() }.getOrNull()
            ?: return
        runCatching {
            client.startConnection(object : InstallReferrerStateListener {
                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                    try {
                        if (responseCode == InstallReferrerClient.InstallReferrerResponse.OK) {
                            val raw = runCatching { client.installReferrer?.installReferrer }.getOrNull().orEmpty().trim()
                            prefs.edit().putBoolean(KEY_CHECKED, true).apply()
                            if (raw.isNotEmpty()) {
                                val normalized = if (raw.contains("://")) raw else "bucks://join?${raw.trimStart('?')}"
                                if (PendingReferral.capture(normalized) != null) onCaptured?.invoke()
                            }
                        } else if (
                            responseCode == InstallReferrerClient.InstallReferrerResponse.FEATURE_NOT_SUPPORTED ||
                            responseCode == InstallReferrerClient.InstallReferrerResponse.DEVELOPER_ERROR
                        ) {
                            prefs.edit().putBoolean(KEY_CHECKED, true).apply()
                        }
                    } finally {
                        runCatching { client.endConnection() }
                    }
                }

                override fun onInstallReferrerServiceDisconnected() {
                    runCatching { client.endConnection() }
                }
            })
        }.onFailure {
            runCatching { client.endConnection() }
        }
    }
}
