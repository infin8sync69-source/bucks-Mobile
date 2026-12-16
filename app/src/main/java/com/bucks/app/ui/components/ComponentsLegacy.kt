// Pre-redesign components, used while the glass UI switch is off (GlassUi, spec v1.1 §6c). Copied from 7d9d659.
// Delete with the old UI after one release.
package com.bucks.app.ui.components
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.annotation.StringRes
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.bucks.app.R
import com.bucks.app.data.Provider
import com.bucks.app.data.Str
import com.bucks.app.data.ProviderType
import com.bucks.app.data.Trust
import com.bucks.app.data.VehicleKind
import com.bucks.app.ui.theme.*

@Composable
internal fun BucksBottomBarLegacy(current: BottomTab, onSelect: (BottomTab) -> Unit) {
    // Plain equal-width items: Material's NavigationBarItem padding clips "Recommended" on phones.
    Column(Modifier.background(MaterialTheme.colorScheme.surface).navigationBarsPadding()) { HorizontalDivider(color = MaterialTheme.colorScheme.outline)
        Row(Modifier.fillMaxWidth().height(76.dp)) {
            BottomTab.entries.forEach { t -> val sel = t == current
                val c by animateColorAsState(if (sel) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant, tween(Motion.MEDIUM), label = "tabColor")
                // The newly selected icon hops up and settles; the others stay still.
                val lift by animateFloatAsState(if (sel) 1f else 0f, spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessLow), label = "tabLift")
                val tl = stringResource(t.labelRes)
                Column(Modifier.weight(1f).fillMaxHeight().clickable { onSelect(t) }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    Icon(t.icon, tl, Modifier.size(28.dp).graphicsLayer { translationY = -3.dp.toPx() * lift; val sc = 1f + 0.08f * lift; scaleX = sc; scaleY = sc }, tint = c)
                    Text(tl, style = MaterialTheme.typography.labelSmall.copy(fontSize = 11.sp, letterSpacing = 0.sp), color = c, maxLines = 1, softWrap = false, modifier = Modifier.padding(top = 4.dp))
                } }
        }
    }
}

@Composable
internal fun BucksRailLegacy(current: BottomTab, onSelect: (BottomTab) -> Unit) {
    NavigationRail(containerColor = MaterialTheme.colorScheme.surface, header = { Text("b", style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 12.dp)) }) {
        Spacer(Modifier.height(12.dp))
        BottomTab.entries.forEach { t -> NavigationRailItem(selected = t == current, onClick = { onSelect(t) }, icon = { Icon(t.icon, stringResource(t.labelRes)) }, label = { Text(stringResource(t.labelRes), style = MaterialTheme.typography.labelSmall) }) }
    }
}

/* ---------- buttons ---------- */

@Composable internal fun PrimaryButtonLegacy(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(withHaptic(onClick), modifier.fillMaxWidth().height(52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = MaterialTheme.shapes.medium) { Text(text, style = MaterialTheme.typography.labelLarge) } }

@Composable internal fun DarkButtonLegacy(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(withHaptic(onClick), modifier.fillMaxWidth().height(52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = MaterialTheme.shapes.medium, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.secondary, contentColor = MaterialTheme.colorScheme.onSecondary)) { Text(text, style = MaterialTheme.typography.labelLarge) } }

@Composable internal fun GhostButtonLegacy(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; OutlinedButton(onClick, modifier.fillMaxWidth().height(52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = MaterialTheme.shapes.medium, border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline)) { Text(text, style = MaterialTheme.typography.labelLarge) } }

@Composable internal fun TintButtonLegacy(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(onClick, modifier.fillMaxWidth().height(52.dp).pressScale(src), interactionSource = src, shape = MaterialTheme.shapes.medium, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primaryContainer, contentColor = MaterialTheme.colorScheme.onPrimaryContainer)) { Text(text, style = MaterialTheme.typography.labelLarge) } }

@Composable internal fun GoodButtonLegacy(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(onClick, modifier.fillMaxWidth().height(52.dp).pressScale(src), interactionSource = src, shape = MaterialTheme.shapes.medium, colors = ButtonDefaults.buttonColors(containerColor = Good, contentColor = Color.White)) { Text(text, style = MaterialTheme.typography.labelLarge) } }

@Composable internal fun BadButtonLegacy(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) = TextButton(onClick, modifier.fillMaxWidth().height(48.dp), enabled = enabled, shape = MaterialTheme.shapes.medium, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(text, style = MaterialTheme.typography.labelLarge) }

@Composable internal fun SmallButtonLegacy(text: String, modifier: Modifier = Modifier, tonal: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) =
    if (tonal) FilledTonalButton(onClick, modifier.height(38.dp), enabled = enabled, shape = MaterialTheme.shapes.small, contentPadding = PaddingValues(horizontal = 14.dp)) { Text(text, style = MaterialTheme.typography.labelMedium) }
    else Button(onClick, modifier.height(38.dp), enabled = enabled, shape = MaterialTheme.shapes.small, contentPadding = PaddingValues(horizontal = 14.dp)) { Text(text, style = MaterialTheme.typography.labelMedium) }

@Composable
internal fun SheetLegacy(modifier: Modifier = Modifier, scrollable: Boolean = false, pinned: @Composable ColumnScope.() -> Unit = {}, content: @Composable ColumnScope.() -> Unit) = Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp), color = MaterialTheme.colorScheme.surface, shadowElevation = 12.dp) {
    Column(Modifier.padding(horizontal = 20.dp, vertical = 16.dp)) {
        Box(Modifier.align(Alignment.CenterHorizontally).width(36.dp).height(4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.outline))
        Spacer(Modifier.height(14.dp))
        pinned()
        Column(Modifier.then(if (scrollable) Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()) else Modifier)) { content() }
    }
}

@Composable
internal fun TrustBadgeLegacy(t: Trust, compact: Boolean = false, onClick: (() -> Unit)? = null) {
    val pct = t.pct; val st = MaterialTheme.status
    val (fg, bg) = when { pct == null -> MaterialTheme.colorScheme.onSurfaceVariant to MaterialTheme.colorScheme.surfaceContainer; pct >= 85 -> st.good to st.goodTint; pct >= 60 -> st.warn to st.warnTint; else -> st.bad to st.badTint }
    // Recommendations read as votes everywhere: an up count and a down count, never stars or thumbs.
    Row((if (onClick != null) Modifier.minimumInteractiveComponentSize() else Modifier).clip(CircleShape).background(bg).then(if (onClick != null) Modifier.clickable(onClickLabel = stringResource(R.string.g4_trust_how_ranked), onClick = onClick) else Modifier).padding(horizontal = 10.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        val side = shownVote(t.up, t.down)
        if (side == null) Text(if (compact || pct == null) stringResource(R.string.g4_trust_new) else stringResource(R.string.g4_trust_new_so_far, t.total.toString()), style = MaterialTheme.typography.labelMedium, color = fg, maxLines = 1)
        else VoteMark(t.up, t.down, fg, side = side)
    }
}

@Composable
internal fun ChipLegacy(text: String, selected: Boolean = false, icon: ImageVector? = null, onClick: () -> Unit) {
    val bg = if (selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer
    val fg = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface
    // widthIn(48) on the visual so the 48dp touch slot never centres a short chip away from the row start (gutter).
    Row(Modifier.minimumInteractiveComponentSize().widthIn(min = 48.dp).clip(CircleShape).background(bg).clickable(onClick = onClick).padding(horizontal = 13.dp, vertical = 8.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, null, tint = fg, modifier = Modifier.size(15.dp)); Spacer(Modifier.width(6.dp)) }
        Text(text, style = MaterialTheme.typography.labelMedium, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun ListRowLegacy(title: String, subtitle: String? = null, leading: @Composable () -> Unit, trailing: @Composable (() -> Unit)? = null, onClick: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(horizontal = 20.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        leading()
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) { Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis); if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        trailing?.invoke()
    }
}
