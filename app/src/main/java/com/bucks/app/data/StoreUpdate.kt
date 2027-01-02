package com.bucks.app.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.model.UpdateAvailability
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

/**
 * Whether the Play Store has a newer version of this app (pilot feedback 30), through Google's in-app update check. Only for builds
 * installed from Play: test builds update themselves ([AppUpdate], Settings → App versions), and a sideloaded build gets no answer.
 * Never blocks: no answer in 5 seconds, or any error, is "no update".
 */
object StoreUpdate {
    suspend fun available(ctx: Context): Boolean {
        if (AppUpdate.enabled) return false
        return withTimeoutOrNull(5_000) {
            suspendCancellableCoroutine { c ->
                runCatching {
                    AppUpdateManagerFactory.create(ctx).appUpdateInfo
                        .addOnSuccessListener { info -> if (c.isActive) c.resume(info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE) }
                        .addOnFailureListener { if (c.isActive) c.resume(false) }
                }.onFailure { if (c.isActive) c.resume(false) }
            }
        } ?: false
    }

    /** The app's Play Store page, in the Play Store app when there is one. */
    fun open(ctx: Context) {
        val id = ctx.packageName
        runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            .onFailure { runCatching { ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } }
    }
}
