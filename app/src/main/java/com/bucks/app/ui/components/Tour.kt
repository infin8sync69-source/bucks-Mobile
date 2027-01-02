package com.bucks.app.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.bucks.app.R

/** Where the things the Home tour points at are on screen, reported by [tourTarget]. */
object TourTargets {
    const val SEARCH = "search"; const val MAP = "map"; const val SERVICES = "services"; const val HUB = "hub"
    val bounds = mutableStateMapOf<String, Rect>()
}

/** Marks what a tour step points at (its bounds in the window). */
fun Modifier.tourTarget(id: String): Modifier = onGloballyPositioned { TourTargets.bounds[id] = it.boundsInRoot() }

private data class TourStep(val target: String, val text: Int)

private val STEPS = listOf(
    TourStep(TourTargets.SEARCH, R.string.fr_tour_search),
    TourStep(TourTargets.MAP, R.string.fr_tour_pin),
    TourStep(TourTargets.SERVICES, R.string.fr_tour_services),
    TourStep(TourTargets.HUB, R.string.fr_tour_hub),
)

/**
 * The Home tour (pilot feedback 2 and 3): four steps over the real screen, each a spotlight on one thing and one sentence about it.
 * Skip at any step; Next, then Done. The map step has no spotlight (the whole screen is the map), only its sentence in the middle.
 * A step whose target isn't on screen is passed over. [onDone] runs on Skip and on Done. iOS: Design/Tour.swift.
 */
@Composable
fun HomeTour(onDone: () -> Unit) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    val steps = STEPS.filter { it.target == TourTargets.MAP || TourTargets.bounds[it.target]?.let { r -> r.width > 0 && r.height > 0 } == true }
    if (steps.isEmpty()) { LaunchedEffect(Unit) { onDone() }; return }
    val s = steps[step.coerceIn(0, steps.lastIndex)]
    val density = LocalDensity.current
    val hole = if (s.target == TourTargets.MAP) null else TourTargets.bounds[s.target]?.let { r ->
        val pad = with(density) { 8.dp.toPx() }; Rect(r.left - pad, r.top - pad, r.right + pad, r.bottom + pad)
    }
    val scrim = Color.Black.copy(alpha = 0.62f)
    // Drawn last in the app's root box (BucksAppUi), so it sits over the tab bar and takes every touch while it is open; Back skips.
    androidx.activity.compose.BackHandler(onBack = onDone)
    run {
        BoxWithConstraints(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { } }) {
            Canvas(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }) {
                drawRect(scrim)
                hole?.let { h ->
                    val r = with(density) { 16.dp.toPx() }
                    drawRoundRect(Color.Black, topLeft = Offset(h.left, h.top), size = Size(h.width, h.height), cornerRadius = CornerRadius(r, r), blendMode = BlendMode.Clear)
                }
            }
            val screenH = with(density) { maxHeight.toPx() }
            val below = hole == null || hole.center.y < screenH / 2
            val cardY = when {
                hole == null -> null
                below -> hole.bottom + with(density) { 12.dp.toPx() }
                else -> hole.top - with(density) { 12.dp.toPx() }
            }
            var cardH by remember { mutableIntStateOf(0) }
            Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surface, tonalElevation = 2.dp, shadowElevation = 8.dp,
                modifier = Modifier.padding(horizontal = Gutter).fillMaxWidth()
                    .then(if (cardY == null) Modifier.align(Alignment.Center) else Modifier.offset { IntOffset(0, (if (below) cardY else cardY - cardH).toInt()) })
                    .onGloballyPositioned { cardH = it.size.height }
                    .semantics { liveRegion = LiveRegionMode.Polite }) {
                Column(Modifier.padding(start = 18.dp, end = 8.dp, top = 16.dp, bottom = 6.dp)) {
                    Text(stringResource(s.text), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(end = 10.dp))
                    Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.fr_tour_step, step + 1, steps.size), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.weight(1f))
                        if (step < steps.lastIndex) TextButton(onDone) { Text(stringResource(R.string.fr_skip)) }
                        TextButton({ if (step < steps.lastIndex) step++ else onDone() }) {
                            Text(stringResource(if (step < steps.lastIndex) R.string.fr_next else R.string.fr_done))
                        }
                    }
                }
            }
        }
    }
}
