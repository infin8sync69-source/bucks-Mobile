package com.bucks.app.ui.components

import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.bucks.app.data.settingValue
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import dev.chrisbanes.haze.hazeSource

/*
 * Glass (handoff section 2, "Glass system spec" board). Three tiers: CLEAR (map buttons, never text), REGULAR (tab bar, top capsules,
 * labels), THICK (sheets, dialogs, any body text).
 *
 * Real blur only where it is safe: API 31+ (RenderEffect), not a low-RAM phone, not in Battery Saver, and only over a screen that marks its
 * map as the blur source (rememberGlassSource + Modifier.glassSource). Everywhere else, and always on API 26-30, a glass surface is the
 * spec's solid fallback: the surface colour at 92% with a 1 px top highlight. At most two blurred surfaces per screen: a screen passes its
 * [GlassSource] to at most two surfaces, the rest get null and draw the fallback.
 *
 * Spike (docs/design/ANDROID_GLASS_SPIKE.md): whether Haze can blur the osmdroid map inside AndroidView on a low-end phone has NOT been
 * measured on a device, so it ships OFF: every surface draws the solid fallback until [BLUR_OVER_MAP] is turned on after a phone test.
 */

/**
 * Haze blur over the map. OFF until the device spike passes (docs/design/ANDROID_GLASS_SPIKE.md); while off, every glass surface is the
 * solid 92% fallback on every phone. Turn on only after testing on the slowest supported Android 12+ phone.
 */
const val BLUR_OVER_MAP = false

enum class GlassTier(val lightAlpha: Float, val darkAlpha: Float, val blur: Dp) {
    CLEAR(0.50f, 0.55f, 14.dp), REGULAR(0.66f, 0.62f, 22.dp), THICK(0.80f, 0.78f, 32.dp)
}

/** A screen's blur source (the map). Null when this device should not blur. */
class GlassSource internal constructor(internal val haze: HazeState)

/** True when this phone should draw real blur: API 31+, not low-RAM, not in Battery Saver. Battery Saver is followed live. */
@Composable
fun glassBlurAllowed(): Boolean {
    if (!BLUR_OVER_MAP || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
    val ctx = LocalContext.current
    val lowRam = remember { (ctx.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.isLowRamDevice ?: true }
    if (lowRam) return false
    val pm = remember { ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager }
    var saver by remember { mutableStateOf(pm?.isPowerSaveMode ?: true) }
    DisposableEffect(pm) {
        val r = object : BroadcastReceiver() { override fun onReceive(c: Context?, i: Intent?) { saver = pm?.isPowerSaveMode ?: true } }
        runCatching { androidx.core.content.ContextCompat.registerReceiver(ctx, r, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED), androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED) }
        onDispose { runCatching { ctx.unregisterReceiver(r) } }
    }
    return !saver
}

/** The blur source for one screen, or null when this phone gets the solid fallback. */
@Composable
fun rememberGlassSource(): GlassSource? {
    val allowed = glassBlurAllowed()
    val state = remember { HazeState() }
    return if (allowed) remember(state) { GlassSource(state) } else null
}

/** Marks the content behind the glass (the map). Glass surfaces must not be inside it. */
fun Modifier.glassSource(source: GlassSource?): Modifier = if (source == null) this else this.hazeSource(source.haze)

/** Provided by map screens so shared pieces (the tab bar) can opt in; most screens leave it null. */
val LocalGlassSource = staticCompositionLocalOf<GlassSource?> { null }

/** The base colour glass is made of: white over light content, the dark surface over dark content. */
@Composable
private fun glassBase(): Color = MaterialTheme.colorScheme.surface

@Composable
private fun isDarkScheme(): Boolean = MaterialTheme.colorScheme.background.let { (it.red + it.green + it.blue) / 3f < 0.5f }

/**
 * Glass on any shape. [source] non-null and allowed = real blur at the tier's opacity; otherwise the 92% solid fallback.
 * [elevated] adds the floating shadow (bars, capsules, map buttons); sheets pass false and get their own.
 */
@Composable
fun Modifier.glass(tier: GlassTier, shape: Shape, source: GlassSource? = null, elevated: Boolean = true): Modifier {
    // Glass switch off: a plain surface, as before the redesign.
    if (!GlassUi.on) return (if (elevated) this.shadow(4.dp, shape, clip = false) else this).clip(shape).background(MaterialTheme.colorScheme.surface)
    val dark = isDarkScheme()
    val base = glassBase()
    val highlight = if (dark) Color.White.copy(alpha = 0.10f) else Color.White.copy(alpha = 0.90f)
    val edge = if (dark) Color.White.copy(alpha = 0.08f) else Color(0xFF15111C).copy(alpha = 0.06f)
    // The 1 px top highlight: a hairline border that is bright at the top and fades to a faint edge below.
    val rim = Brush.verticalGradient(0f to highlight, 0.35f to edge, 1f to edge)
    val lifted = if (elevated) this.shadow(if (tier == GlassTier.THICK) 16.dp else 10.dp, shape, clip = false,
        ambientColor = Color.Black.copy(alpha = if (dark) 0.45f else 0.14f), spotColor = Color.Black.copy(alpha = if (dark) 0.45f else 0.14f)) else this
    val body = if (source != null) {
        val alpha = if (dark) tier.darkAlpha else tier.lightAlpha
        lifted.clip(shape).hazeEffect(source.haze) {
            blurRadius = tier.blur
            backgroundColor = base
            tints = listOf(HazeTint(base.copy(alpha = alpha)))
            noiseFactor = 0f
        }
    } else lifted.clip(shape).background(base.copy(alpha = 0.92f))
    return body.border(1.dp, rim, shape)
}

/** A glass box: the surface plus its content. */
@Composable
fun GlassSurface(modifier: Modifier = Modifier, tier: GlassTier, shape: Shape, source: GlassSource? = null, elevated: Boolean = true, content: @Composable BoxScope.() -> Unit) =
    Box(modifier.glass(tier, shape, source, elevated), content = content)

/**
 * The remote switch for the whole glass UI (spec v1.1 §6c): off by default, the pre-redesign UI is the fallback.
 * Server: `settings` row `glass_ui_android` = rollout percent 0..100 (no row = 0 = off). A signed-in person is in the rollout when
 * a stable bucket of their profile id (0..99) is below the percent, so 10 → 10% of people, 100 → everyone, and raising it only adds people.
 * The value read from the server is cached and applied at the next app start, so a screen never changes style while it is open.
 * Test builds (sideloaded, AppUpdate.enabled) can force it on for one phone from Settings > App versions; Play builds only follow the server.
 */
object GlassUi {
    /** Fixed for this process: what the last start found (false on a fresh install). */
    val on: Boolean = com.bucks.app.data.Prefs.glassUi || forceOn
    /** Local override on a test build (never on a Play build). */
    private val forceOn: Boolean get() = com.bucks.app.data.AppUpdate.enabled && com.bucks.app.data.Prefs.glassUiForced

    /** Reads the switch for [profileId] and caches it for the next start. Failures keep the cached value. */
    suspend fun refresh(profileId: String?) {
        val pct = runCatching { com.bucks.app.data.Backend.settingValue("glass_ui_android") }.getOrNull() ?: return
        com.bucks.app.data.Prefs.glassUi = inRollout(pct, profileId)
    }

    fun inRollout(percent: Double, profileId: String?): Boolean {
        val p = percent.coerceIn(0.0, 100.0)
        if (p >= 100.0) return true
        if (p <= 0.0 || profileId == null) return false
        // Stable per person: the same id always lands in the same bucket.
        val bucket = (profileId.hashCode().toLong() and 0x7fffffffL) % 100
        return bucket < p
    }
}

/** True when the signed-in person is under 18 (Safety band TEEN or CHILD); social proof hides names from them. */
val LocalViewerIsMinor = staticCompositionLocalOf { false }

/** How much of the bottom the floating tab bar covers on screens it floats over (Home), so a sheet can leave room; 0 elsewhere. */
val LocalTabBarInset = staticCompositionLocalOf { 0.dp }

/** Lets a full-screen layer on a tab (Home's Search) hide the floating tab bar while it is open. */
class TabBarState { var hidden by mutableStateOf(false) }
val LocalTabBar = staticCompositionLocalOf { TabBarState() }
