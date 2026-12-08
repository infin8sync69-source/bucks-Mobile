package com.bucks.app.ui.components

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.app.ActivityCompat
import androidx.core.location.LocationManagerCompat
import com.bucks.app.R
import com.bucks.app.data.Here
import com.bucks.app.data.Str
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.findActivity
import kotlinx.coroutines.launch

/**
 * The "Turn on location" action (QA BUG-014, BUG-027, BUG-028: screens said "turn on location" and offered nothing to tap). It asks
 * for the permission; when Android won't ask again it opens the app's settings; when the phone's location is switched off it opens the
 * location settings; and when location is allowed it takes a fix now. [busy] is true while a fix is being taken.
 */
class LocationFixer internal constructor(val busy: Boolean, val turnOn: () -> Unit)

@Composable
fun rememberLocationFixer(vm: BucksViewModel): LocationFixer {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    fun fixNow() { busy = true; scope.launch { val ok = vm.refreshLocation(ctx); busy = false; if (!ok) vm.toast(Str.get(R.string.g8_no_fix)) } }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { g ->
        if (g.values.any { it }) fixNow()
        else {
            vm.onLocationDenied()
            val a = ctx.findActivity()
            // Asked twice and still refused, Android stops showing the prompt: the app's own settings page is the only way left.
            if (a != null && !ActivityCompat.shouldShowRequestPermissionRationale(a, Manifest.permission.ACCESS_FINE_LOCATION)) {
                vm.toast(Str.get(R.string.g3_loc_blocked))
                runCatching { ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", ctx.packageName, null))) }
            }
        }
    }
    return LocationFixer(busy) {
        val lm = ctx.getSystemService(android.content.Context.LOCATION_SERVICE) as android.location.LocationManager
        when {
            !Here.hasPermission(ctx) -> ask.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            !LocationManagerCompat.isLocationEnabled(lm) -> runCatching { ctx.startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)) }
            else -> fixNow()
        }
    }
}

/** Why something needs location, with the button that turns it on ([rememberLocationFixer]). */
@Composable
fun LocationNeeded(vm: BucksViewModel, text: String, modifier: Modifier = Modifier) {
    val fixer = rememberLocationFixer(vm)
    Column(modifier) {
        Notice(text)
        SmallButton(stringResource(R.string.g4_ride_turn_on_location), Modifier.padding(top = 8.dp), tonal = true, enabled = !fixer.busy) { fixer.turnOn() }
    }
}
