package com.bucks.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Verified
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.ui.theme.GlassSpace
import com.bucks.app.ui.theme.accent
import com.bucks.app.ui.theme.status

/*
 * The ten Glass components (handoff section 2, "Components" board). Every Phase 1 screen builds from these plus Glass.kt:
 *  1 header (GlassLargeTitle, GlassBackHeader, GlassProgressHeader)   2 SegmentedControl   3 FilterChips   4 DropdownField (anchored menu)
 *  5 MoneyInput   6 ListRow (Components.kt, min 56)   7 buttons (PrimaryButton = theme colour, SecondaryButton, BadButton in Components.kt)
 *  8 PinnedActionBar   9 GlassSheet   10 VerifiedBadge (green only for verified)
 * Text rows have minimum heights, never fixed ones, so font scale can grow them; labels wrap to two lines.
 */

/* ---------- 1 · header ---------- */

/** A round 44 dp back button on Regular glass. */
@Composable
fun GlassBackButton(onBack: () -> Unit, source: GlassSource? = null) {
    val label = stringResource(R.string.g4_cd_back)
    // Glass switch off: the pre-redesign plain back arrow.
    if (!GlassUi.on) { androidx.compose.material3.IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, label) }; return }
    GlassSurface(Modifier.size(GlassSpace.tap).clip(CircleShape).clickable(role = Role.Button, onClickLabel = label, onClick = onBack).semantics { contentDescription = label },
        tier = GlassTier.REGULAR, shape = CircleShape, source = source) {
        Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, Modifier.align(Alignment.Center).size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
    }
}

/** Large title on a tab root (32). */
@Composable
fun GlassLargeTitle(title: String, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) =
    Row(modifier.fillMaxWidth().padding(horizontal = GlassSpace.edge).padding(top = GlassSpace.s, bottom = GlassSpace.m), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = MaterialTheme.typography.displaySmall, modifier = Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
        actions()
    }

/** Back + title, inside a tab. */
@Composable
fun GlassBackHeader(title: String, onBack: () -> Unit, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) =
    Row(modifier.fillMaxWidth().padding(horizontal = GlassSpace.edge, vertical = GlassSpace.s), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(GlassSpace.m)) {
        GlassBackButton(onBack)
        Text(title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
        actions()
    }

/** Back + progress, only in multi-step forms. */
@Composable
fun GlassProgressHeader(step: Int, of: Int, onBack: () -> Unit, modifier: Modifier = Modifier) =
    Row(modifier.fillMaxWidth().padding(horizontal = GlassSpace.edge, vertical = GlassSpace.s), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(GlassSpace.m)) {
        GlassBackButton(onBack)
        val frac = if (of <= 0) 0f else (step.coerceIn(0, of).toFloat() / of)
        Box(Modifier.weight(1f).height(6.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh)) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(frac).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface))
        }
        Text(stringResource(R.string.gl_step_of, step, of), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }

/* ---------- 2 · segmented control ---------- */

/** 2 to 4 exclusive views of the same list. The selected one is raised and bold, not only a different colour. */
@Composable
fun SegmentedControl(options: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    val track = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f)
    Row(modifier.fillMaxWidth().heightIn(min = GlassSpace.tap).clip(CircleShape).background(track).padding(3.dp).selectableGroup(), verticalAlignment = Alignment.CenterVertically) {
        options.forEachIndexed { i, o ->
            val on = i == selected
            Box(Modifier.weight(1f).heightIn(min = 38.dp).clip(CircleShape)
                .then(if (on) Modifier.background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape) else Modifier)
                .selectable(on, role = Role.Tab) { onSelect(i) }.padding(horizontal = GlassSpace.s, vertical = 6.dp), contentAlignment = Alignment.Center) {
                Text(o, style = MaterialTheme.typography.labelMedium.copy(fontWeight = if (on) FontWeight.ExtraBold else FontWeight.SemiBold),
                    color = if (on) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/* ---------- 3 · filter chips ---------- */

/** Narrow a list; several can be on. Wraps, never scrolls sideways. An on chip is filled ink and shows a tick. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FilterChips(items: List<String>, selected: Set<String>, onToggle: (String) -> Unit, modifier: Modifier = Modifier) =
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        items.forEach { item -> FilterChipPill(item, item in selected) { onToggle(item) } }
    }

@Composable
fun FilterChipPill(text: String, on: Boolean, onToggle: () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface
    Row(Modifier.heightIn(min = GlassSpace.tap).padding(vertical = 4.dp).clip(CircleShape)
        .then(if (on) Modifier.background(ink) else Modifier.background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape))
        .toggleable(on, role = Role.Checkbox) { onToggle() }.padding(horizontal = GlassSpace.m, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (on) { Icon(Icons.Rounded.Check, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.surface); Spacer(Modifier.width(4.dp)) }
        Text(text, style = MaterialTheme.typography.labelMedium, color = if (on) MaterialTheme.colorScheme.surface else ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/* ---------- 4 · dropdown field ---------- */

/** A labelled field that opens an anchored Material menu (Android; iOS uses a bottom sheet). */
@Composable
fun <T> DropdownField(label: String, value: T?, options: List<T>, optionLabel: (T) -> String, onPick: (T) -> Unit, modifier: Modifier = Modifier, placeholder: String = "") {
    var open by remember { mutableStateOf(false) }
    val shown = value?.let(optionLabel)
    Column(modifier.fillMaxWidth().padding(bottom = GlassSpace.m)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(bottom = 6.dp))
        Box {
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surface)
                .border(1.dp, if (open) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline, MaterialTheme.shapes.medium)
                .clickable(role = Role.DropdownList, onClickLabel = label) { open = true }.semantics { stateDescription = shown ?: placeholder }
                .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(shown ?: placeholder, style = MaterialTheme.typography.titleMedium, color = if (shown == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface, modifier = Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
                Icon(Icons.Rounded.KeyboardArrowDown, null, tint = MaterialTheme.colorScheme.onSurface)
            }
            DropdownMenu(open, onDismissRequest = { open = false }, shape = MaterialTheme.shapes.medium, containerColor = MaterialTheme.colorScheme.surface) {
                options.forEach { o ->
                    val on = o == value
                    DropdownMenuItem(text = { Text(optionLabel(o), style = MaterialTheme.typography.bodyLarge.copy(fontWeight = if (on) FontWeight.Bold else FontWeight.Medium)) },
                        trailingIcon = { if (on) Icon(Icons.Rounded.Check, null) },
                        onClick = { open = false; onPick(o) }, modifier = Modifier.heightIn(min = GlassSpace.tap))
                }
            }
        }
    }
}

/* ---------- 5 · money input ---------- */

/**
 * An amount with its currency shown before it. [currency] comes from the area being priced (the listing's country, or the phone's area
 * through Money.symbol); never hard-code one. Decimal keypad.
 */
@Composable
fun MoneyInput(label: String, value: String, onChange: (String) -> Unit, currency: String = com.bucks.app.data.Money.symbol, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(bottom = GlassSpace.m)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surface)
            .border(1.dp, MaterialTheme.colorScheme.outline, MaterialTheme.shapes.medium).padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("$label $currency", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(GlassSpace.s))
            BasicTextField(value, { v -> onChange(v.filter { it.isDigit() || it == '.' || it == ',' }) }, Modifier.weight(1f).semantics { contentDescription = label },
                singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                textStyle = MaterialTheme.typography.headlineSmall.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.onSurface))
        }
    }
}

/* ---------- 7 · buttons (the rest are in Components.kt) ---------- */

/** Secondary action: a neutral pill. Never the theme colour. */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) =
    Box(modifier.fillMaxWidth().heightIn(min = GlassSpace.tap).clip(CircleShape).background(MaterialTheme.colorScheme.secondaryContainer.copy(alpha = if (enabled) 1f else 0.5f))
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = GlassSpace.l, vertical = 10.dp), contentAlignment = Alignment.Center) {
        Text(text, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSecondaryContainer.copy(alpha = if (enabled) 1f else 0.5f), maxLines = 2, overflow = TextOverflow.Ellipsis)
    }

/* ---------- 8 · pinned action bar ---------- */

/** Long forms and lists: the primary button stays fixed on Regular glass; content scrolls under it. Put it last in a Box, aligned bottom. */
@Composable
fun PinnedActionBar(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) =
    Box(modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = GlassSpace.edge, vertical = GlassSpace.s)) {
        GlassSurface(Modifier.fillMaxWidth(), tier = GlassTier.REGULAR, shape = RoundedCornerShape(24.dp)) {
            Row(Modifier.fillMaxWidth().padding(10.dp), horizontalArrangement = Arrangement.spacedBy(GlassSpace.s), verticalAlignment = Alignment.CenterVertically, content = content)
        }
    }

/* ---------- 9 · sheet ---------- */

enum class SheetSize { S, M, L }

/**
 * A Thick glass sheet over a map or picker. The handle row is the full width. [size] caps the height (S 30%, M 55%, L 90% of the screen);
 * taller content scrolls.
 */
@Composable
fun GlassSheet(modifier: Modifier = Modifier, size: SheetSize? = null, source: GlassSource? = null, content: @Composable ColumnScope.() -> Unit) {
    val screen = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp
    val cap = when (size) { SheetSize.S -> screen * 0.30f; SheetSize.M -> screen * 0.55f; SheetSize.L -> screen * 0.90f; null -> null }
    val shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)
    GlassSurface(modifier.fillMaxWidth().then(if (cap != null) Modifier.heightIn(max = cap.dp) else Modifier), tier = GlassTier.THICK, shape = shape, source = source) {
        Column(Modifier.fillMaxWidth().then(if (cap != null) Modifier.verticalScroll(androidx.compose.foundation.rememberScrollState()) else Modifier).padding(horizontal = GlassSpace.edge).padding(top = GlassSpace.m, bottom = GlassSpace.l)) {
            Box(Modifier.fillMaxWidth().heightIn(min = 12.dp), contentAlignment = Alignment.Center) {
                Box(Modifier.width(32.dp).height(4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.2f)))
            }
            Spacer(Modifier.height(GlassSpace.m))
            content()
        }
    }
}

/* ---------- 10 · trust badge ---------- */

/** Verified only: the one place green appears. (No Bucks Protect / held-payment style this release, spec v1.2.) Not used by a screen yet. */
@Composable
fun VerifiedBadge(text: String) {
    val st = MaterialTheme.status
    Row(Modifier.heightIn(min = 30.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)
        .padding(horizontal = 10.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Verified, null, Modifier.size(14.dp), tint = st.good); Spacer(Modifier.width(6.dp))
        Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurface, maxLines = 2)
    }
}

/** The theme colour pair, for the three places allowed to use it (selected tab, commit button, my map pin). */
@Composable
fun themeColour(): Color = MaterialTheme.accent.colour

/** The Search board's field: white pill with a 2 dp ink ring (it is the screen's focus), growing with text size. */
@Composable
fun Modifier.glassSearchField(): Modifier = this.heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp)).background(MaterialTheme.colorScheme.surface)
    .border(2.dp, MaterialTheme.colorScheme.onSurface, RoundedCornerShape(26.dp))

/* ---------- Profiles and pages (boards "You tab = public social profile", "Business page…", "Skill page…") ---------- */

/** A 44 dp Regular glass circle with one icon, for buttons that sit over a cover photo or the map. [label] is spoken. */
@Composable
fun GlassIconButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, source: GlassSource? = null, onClick: () -> Unit) {
    GlassSurface(Modifier.size(GlassSpace.tap).clip(CircleShape).clickable(role = Role.Button, onClickLabel = label, onClick = onClick).semantics { contentDescription = label },
        tier = GlassTier.REGULAR, shape = CircleShape, source = source) {
        Icon(icon, null, Modifier.align(Alignment.Center).size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
    }
}

/** Equal-width tabs with an ink underline under the chosen one (profile tabs). The chosen tab is also bold, never colour alone. */
@Composable
fun UnderlineTabs(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    val ink = MaterialTheme.colorScheme.onSurface
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().selectableGroup()) {
            labels.forEachIndexed { i, l ->
                val on = i == selected
                Box(Modifier.weight(1f).heightIn(min = GlassSpace.tap).selectable(on, role = Role.Tab) { onSelect(i) }, contentAlignment = Alignment.Center) {
                    Text(l, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = if (on) FontWeight.ExtraBold else FontWeight.SemiBold),
                        color = if (on) ink else MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 10.dp))
                    if (on) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp).background(ink))
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(MaterialTheme.colorScheme.outline))
    }
}

/**
 * One ↑ or ↓ vote with its count (owner decision 2026-12-01: arrows only, no big Recommend buttons, no stars, hearts or likes).
 * Used for a page (rate_listing), a product or service (rate_product) and a post. My vote is filled ink and announced as selected,
 * so it never rests on colour alone. [count] null shows the arrow only. [name] makes the spoken label "Recommend Veg thali".
 */
@Composable
fun VoteMini(up: Boolean, on: Boolean, count: Int?, modifier: Modifier = Modifier, name: String? = null, enabled: Boolean = true, onClick: () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface; val bg = MaterialTheme.colorScheme.surface
    val label = if (name != null) stringResource(if (up) R.string.gl_cd_rec_item else R.string.gl_cd_notrec_item, name) else stringResource(if (up) R.string.gl_recommend else R.string.gl_not_recommend)
    val spoken = if (count != null) "$label, $count" else label
    Row(modifier.heightIn(min = GlassSpace.tap).widthIn(min = GlassSpace.tap).clip(CircleShape).background(if (on) ink else MaterialTheme.colorScheme.surfaceContainerHigh)
        .toggleable(on, enabled = enabled, role = Role.Button) { onClick() }.semantics { contentDescription = spoken }.padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(if (up) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, null, Modifier.size(16.dp), tint = if (on) bg else ink)
        if (count != null) Text("%,d".format(count), style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold), color = if (on) bg else ink, maxLines = 1, modifier = Modifier.padding(start = 4.dp))
    }
}

/**
 * A page's recommendations line: the "N% recommend" badge, then the compact ↑ n / ↓ n pair (board "Business page with recommend").
 * Neutral ink, because green is reserved for verified and protected; below 60% / 40% the badge warns. [mine] is my vote (1, -1 or null);
 * [onVote] null shows the counts without letting me vote (my own page, signed out).
 */
@Composable
fun RecommendLine(up: Int, down: Int, mine: Int?, modifier: Modifier = Modifier, onVote: ((Int) -> Unit)? = null) {
    val total = up + down; val pct = if (total == 0) null else up * 100 / total; val st = MaterialTheme.status
    val (fg, bg) = when { pct == null || pct >= 60 -> MaterialTheme.colorScheme.onSurface to MaterialTheme.colorScheme.surfaceContainerHigh; pct >= 40 -> st.warn to st.warnTint; else -> st.bad to st.badTint }
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.heightIn(min = 32.dp).clip(CircleShape).background(bg).padding(horizontal = 12.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
            Text(if (pct == null) stringResource(R.string.gl_rec_new) else stringResource(R.string.gl_rec_pct, pct), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold), color = fg, maxLines = 1)
        }
        Spacer(Modifier.weight(1f))
        VoteMini(true, mine == 1, up, enabled = onVote != null) { onVote?.invoke(1) }
        Spacer(Modifier.width(6.dp))
        VoteMini(false, mine == -1, down, enabled = onVote != null) { onVote?.invoke(-1) }
    }
}

/** One of the page's action tiles (Message, Directions, Share, Cart): icon over a two-line label, min 56 high, 16 corners. */
@Composable
fun ActionTile(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, modifier: Modifier = Modifier, on: Boolean = false, busy: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val shape = RoundedCornerShape(16.dp); val ink = MaterialTheme.colorScheme.onSurface
    Column(modifier.heightIn(min = 56.dp).clip(shape).background(if (on) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface)
        .border(1.dp, MaterialTheme.colorScheme.outline, shape).clickable(enabled = enabled && !busy, role = Role.Button, onClick = onClick).padding(horizontal = 4.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        if (busy) androidx.compose.material3.CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = ink) else Icon(icon, null, Modifier.size(18.dp), tint = ink)
        Text(label, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Bold), color = ink, maxLines = 2, textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.padding(top = 2.dp))
    }
}


/* ---------- Screen states (board "Screen states": loading, location off, nothing found, no connection) ---------- */

/** True while the phone has a network that can reach the internet; follows changes live. */
@Composable
fun rememberOnline(): Boolean {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val cm = remember { ctx.getSystemService(android.content.Context.CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager }
    fun now() = runCatching { cm?.getNetworkCapabilities(cm.activeNetwork)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) }.getOrNull() ?: true
    var online by remember { mutableStateOf(now()) }
    androidx.compose.runtime.DisposableEffect(cm) {
        val cb = object : android.net.ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: android.net.Network) { online = true }
            override fun onLost(network: android.net.Network) { online = now() }
        }
        runCatching { cm?.registerDefaultNetworkCallback(cb) }
        onDispose { runCatching { cm?.unregisterNetworkCallback(cb) } }
    }
    return online
}

/** One state card: icon in a soft square, a title, a line, then one primary and an optional secondary action. */
@Composable
fun StateCard(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, body: String, modifier: Modifier = Modifier,
              primary: String? = null, onPrimary: () -> Unit = {}, secondary: String? = null, onSecondary: () -> Unit = {}) {
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(MaterialTheme.colorScheme.surface).border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(28.dp)).padding(22.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(64.dp).clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(28.dp), tint = MaterialTheme.colorScheme.onSurface) }
        Text(title, style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.ExtraBold))
        Text(body, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (primary != null) PrimaryButton(primary, onClick = onPrimary)
        if (secondary != null) SecondaryButton(secondary, onClick = onSecondary)
    }
}

/** "You're offline": shown in place of a list that can't load. [onRetry] reloads. */
@Composable
fun OfflineCard(modifier: Modifier = Modifier, onRetry: () -> Unit) = StateCard(androidx.compose.material.icons.Icons.Rounded.WifiOff, stringResource(R.string.gl_offline_title),
    stringResource(R.string.gl_offline_body), modifier, primary = stringResource(R.string.gl_try_again), onPrimary = onRetry)
