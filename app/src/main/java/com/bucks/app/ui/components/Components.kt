package com.bucks.app.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.animation.core.animateFloat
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
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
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

/** Screen gutter; card interiors use 12dp. */
/** The screen edge (Glass token: 16). */
val Gutter: androidx.compose.ui.unit.Dp get() = if (GlassUi.on) 16.dp else 20.dp

/** Up to two initials from the words that start with a letter or digit: "TEST - Bucks QA Shop" gives "TB", never "T-" (QA BUG-018). */
fun initials(n: String) = n.split(Regex("\\s+")).mapNotNull { w -> w.firstOrNull { it.isLetterOrDigit() } }.take(2).joinToString("") { it.uppercase() }

/* ---------- icons for domain objects (no emojis anywhere) ---------- */
val VehicleKind.icon: ImageVector get() = when (this) { VehicleKind.BIKE -> Icons.Rounded.TwoWheeler; VehicleKind.AUTO -> Icons.Rounded.ElectricRickshaw; VehicleKind.CAB -> Icons.Rounded.LocalTaxi }
val Provider.icon: ImageVector get() = if (type == ProviderType.BUSINESS) Icons.Rounded.Storefront else Icons.Rounded.Handyman
fun categoryIcon(c: String): ImageVector = when (c.lowercase()) {
    "restaurant", "bakery" -> Icons.Rounded.Restaurant; "grocery" -> Icons.Rounded.ShoppingBasket; "vegetables" -> Icons.Rounded.Eco
    "plumber" -> Icons.Rounded.Plumbing; "electrician" -> Icons.Rounded.ElectricalServices; "doctor", "nurse", "pharmacy" -> Icons.Rounded.MedicalServices
    "gym trainer", "yoga instructor" -> Icons.Rounded.FitnessCenter; "photographer", "videographer" -> Icons.Rounded.PhotoCamera; "software developer", "data analyst" -> Icons.Rounded.Code
    "it firm", "design agency", "ux designer" -> Icons.Rounded.DesignServices; "taxi" -> Icons.Rounded.LocalTaxi; "electronics", "mobile repair" -> Icons.Rounded.Devices
    "furniture", "hardware" -> Icons.Rounded.Chair; "clothing", "tailor" -> Icons.Rounded.Checkroom; "salon", "beautician" -> Icons.Rounded.ContentCut
    else -> Icons.Rounded.Handyman
}

/* ---------- layout helpers for phones, tablets and foldables ---------- */
enum class Width { COMPACT, MEDIUM, EXPANDED }
@Composable fun windowWidth(): Width { val w = LocalConfiguration.current.screenWidthDp; return when { w < 600 -> Width.COMPACT; w < 840 -> Width.MEDIUM; else -> Width.EXPANDED } }
/** Keeps reading width comfortable on wide screens. */
@Composable fun ContentColumn(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) = Box(modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) { Column(Modifier.widthIn(max = 720.dp).fillMaxWidth(), content = content) }

/* ---------- top bar ---------- */
/** The cart shortcut shown next to Messages in every top bar that has it: the piece count for the badge and what a tap does. Null hides it. */
class CartAction(val count: Int, val open: () -> Unit)
val LocalCartAction = androidx.compose.runtime.compositionLocalOf<CartAction?> { null }

@Composable
fun BucksTopBar(title: String? = null, onMenu: (() -> Unit)? = null, onBack: (() -> Unit)? = null, unread: Int = 0, onChat: (() -> Unit)? = null, actions: @Composable RowScope.() -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        when {
            onBack != null -> Box(Modifier.padding(start = 8.dp, end = 4.dp)) { GlassBackButton(onBack) }
            onMenu != null -> IconButton(onClick = onMenu) { Icon(Icons.Rounded.Menu, stringResource(R.string.g4_cd_menu), Modifier.size(28.dp)) }
            else -> Spacer(Modifier.width(48.dp))
        }
        if (title == null) Box(Modifier.weight(1f).padding(start = 8.dp)) { BucksWordmark(height = 26.dp) }
        else Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f).padding(start = 4.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
        actions()
        if (onChat != null) LocalCartAction.current?.let { c ->
            IconButton(onClick = c.open) { BadgedIcon(Icons.Rounded.ShoppingCart, if (c.count > 0) pluralStringResource(R.plurals.g4_cd_cart_items, c.count, c.count) else stringResource(R.string.g4_cd_cart), c.count) }
        }
        // Notifications (sync requests, invites, orders...) have their own bell, so a waiting request is never hidden inside the chat count.
        if (onChat != null) LocalNotifAction.current?.let { n ->
            IconButton(onClick = n.open) { BadgedIcon(Icons.Rounded.NotificationsNone, if (n.count > 0) pluralStringResource(R.plurals.r1_cd_notifications_new, n.count, n.count) else stringResource(R.string.r1_cd_notifications), n.count, ring = true) }
        }
        if (onChat != null) IconButton(onClick = onChat) { BadgedIcon(Icons.Rounded.Sms, if (unread > 0) pluralStringResource(R.plurals.r1_cd_messages_unread, unread, unread) else stringResource(R.string.g4_cd_messages), unread) }
    }
}

/**
 * Makes a name or picture open that person's profile (my own opens Profile), through LocalOpenPerson. [before] runs first, for a sheet or
 * dialog that has to close. A blank [id] leaves it as it is.
 */
@Composable
fun Modifier.opensProfile(id: String?, name: String = "", before: (() -> Unit)? = null): Modifier {
    if (id.isNullOrBlank()) return this
    val open = com.bucks.app.ui.social.LocalOpenPerson.current
    val label = if (name.isBlank()) stringResource(R.string.g1_cd_open_profile) else stringResource(R.string.g1_cd_open_profile_of, name)
    return this.clip(MaterialTheme.shapes.small).clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = label) { before?.invoke(); open(id) }
}

/**
 * Makes a business/page name or picture open that listing's universal profile through LocalOpenListing.
 */
@Composable
fun Modifier.opensListing(id: String?, title: String = "", before: (() -> Unit)? = null): Modifier {
    if (id.isNullOrBlank()) return this
    val open = com.bucks.app.ui.social.LocalOpenListing.current
    val label = if (title.isBlank()) "Open page" else "Open $title"
    return this.clip(MaterialTheme.shapes.small).clickable(role = androidx.compose.ui.semantics.Role.Button, onClickLabel = label) { before?.invoke(); open(id) }
}

/** The bell in every top bar that has Messages: how many notifications are unread and what a tap does. Null hides it. */
class NotifAction(val count: Int, val open: () -> Unit)
val LocalNotifAction = androidx.compose.runtime.compositionLocalOf<NotifAction?> { null }

/**
 * The one count badge: a small red pill, "99+" at most. [ringed] gives it a ring in the surface colour so it stays clear of the icon
 * (or the map) it sits on; without the ring it sits inline, next to a tab label or at the end of a row. Draws nothing for zero.
 */
@Composable
fun CountBadge(count: Int, modifier: Modifier = Modifier, ringed: Boolean = false) {
    val bump = Modifier.bumpOnIncrease(count)   // before the early return, so 0 → 1 pops too
    if (count <= 0) return
    Box(modifier.then(bump).then(if (ringed) Modifier.background(MaterialTheme.colorScheme.surface, CircleShape).padding(1.5.dp) else Modifier)
        .defaultMinSize(minWidth = 17.dp, minHeight = 17.dp).background(MaterialTheme.colorScheme.error, CircleShape).padding(horizontal = 4.5.dp), contentAlignment = Alignment.Center) {
        Text(if (count > 99) "99+" else "$count", color = MaterialTheme.colorScheme.onError, maxLines = 1, softWrap = false,
            style = MaterialTheme.typography.labelSmall.copy(fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.sp, platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false)))
    }
}

/** A top-bar icon with its count riding on the top corner. The count is part of [description], so the badge itself is silent to TalkBack. */
@Composable
fun BadgedIcon(icon: ImageVector, description: String, count: Int, size: Int = 26, ring: Boolean = false) = Box {
    Icon(icon, description, Modifier.size(size.dp).then(if (ring) Modifier.ringOnIncrease(count) else Modifier))
    CountBadge(count, Modifier.align(Alignment.TopEnd).offset(x = 8.dp, y = (-6).dp), ringed = true)
}

/** The five tabs (handoff 1.5): Home, Feed, Services, Explore, You. Outline icons, as for all navigation. */
enum class BottomTab(@StringRes val labelRes: Int, val icon: ImageVector) {
    HOME(R.string.g4_tab_home, Icons.Outlined.Home), FEED(R.string.g4_tab_feed, Icons.Outlined.VideoLibrary), SERVICES(R.string.g4_tab_services, Icons.Outlined.GridView), RECOMMENDED(R.string.g4_tab_for_you, Icons.Outlined.Explore), ACCOUNT(R.string.g4_tab_profile, Icons.Outlined.Person);
    val label: String get() = Str.get(labelRes)
}
/**
 * The floating glass tab bar (Android Home board): a Regular glass pill 16 from the edges. The selected tab is a raised pill with its label
 * in the theme colour (one of the three places the theme colour appears); the others are icons with spoken labels. Selection is shape and
 * label, not colour alone. [source]: the map, when the bar floats over it.
 */
@Composable
private fun BucksBottomBarGlass(current: BottomTab, modifier: Modifier = Modifier, source: GlassSource? = null, onSelect: (BottomTab) -> Unit) {
    val accent = MaterialTheme.accent.colour
    val dark = MaterialTheme.colorScheme.background.let { (it.red + it.green + it.blue) / 3f < 0.5f }
    val selBg = if (dark) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface
    Box(modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp).padding(top = 6.dp, bottom = 12.dp), contentAlignment = Alignment.Center) {
        GlassSurface(Modifier.widthIn(max = 520.dp).fillMaxWidth(), tier = GlassTier.REGULAR, shape = RoundedCornerShape(32.dp), source = source) {
            Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(6.dp).selectableGroup(), verticalAlignment = Alignment.CenterVertically) {
                BottomTab.entries.forEach { t -> val sel = t == current; val tl = stringResource(t.labelRes)
                    val w by animateFloatAsState(if (sel) 2f else 1f, spring(Spring.DampingRatioNoBouncy, Spring.StiffnessMediumLow), label = "tabWidth")
                    Row(Modifier.weight(w).heightIn(min = 52.dp).clip(CircleShape)
                        .then(if (sel) Modifier.background(selBg).border(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.6f), CircleShape) else Modifier)
                        .selectable(sel, role = androidx.compose.ui.semantics.Role.Tab) { onSelect(t) }.padding(horizontal = 6.dp),
                        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                        Icon(t.icon, if (sel) null else tl, Modifier.size(22.dp), tint = if (sel) accent else MaterialTheme.colorScheme.onSurfaceVariant)
                        if (sel) { Spacer(Modifier.width(6.dp)); Text(tl, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold), color = accent, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                    }
                }
            }
        }
    }
}
@Composable
private fun BucksRailGlass(current: BottomTab, onSelect: (BottomTab) -> Unit) {
    NavigationRail(containerColor = MaterialTheme.colorScheme.surface, header = { Text("b", style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.padding(top = 12.dp)) }) {
        Spacer(Modifier.height(12.dp))
        BottomTab.entries.forEach { t -> NavigationRailItem(selected = t == current, onClick = { onSelect(t) }, icon = { Icon(t.icon, stringResource(t.labelRes)) }, label = { Text(stringResource(t.labelRes), style = MaterialTheme.typography.labelSmall) }, colors = NavigationRailItemDefaults.colors(selectedIconColor = MaterialTheme.accent.colour, selectedTextColor = MaterialTheme.accent.colour)) }
    }
}

/* ---------- buttons ---------- */
/** A short tick on confirming actions; wraps a click so the feedback and the action always go together. */
@Composable fun withHaptic(onClick: () -> Unit): () -> Unit { val h = LocalHapticFeedback.current; return { h.performHapticFeedback(HapticFeedbackType.LongPress); onClick() } }
/** The one commit button per screen (Book, Accept, Pay, Send): a pill in the theme colour, ink for Glass. */
@Composable private fun PrimaryButtonGlass(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; val a = MaterialTheme.accent
    Button(withHaptic(onClick), modifier.fillMaxWidth().heightIn(min = 52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = CircleShape, colors = ButtonDefaults.buttonColors(containerColor = a.colour, contentColor = a.on)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) } }
/** Ink fill: secondary actions that still need weight (Choose a ride, Call, Try again). */
@Composable private fun DarkButtonGlass(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(withHaptic(onClick), modifier.fillMaxWidth().heightIn(min = 52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = CircleShape, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.onSurface, contentColor = MaterialTheme.colorScheme.surface)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) } }
@Composable private fun GhostButtonGlass(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; OutlinedButton(onClick, modifier.fillMaxWidth().heightIn(min = 52.dp).pressScale(src), interactionSource = src, enabled = enabled, shape = CircleShape, border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline), colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.onSurface)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) } }
@Composable private fun TintButtonGlass(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(onClick, modifier.fillMaxWidth().heightIn(min = 52.dp).pressScale(src), interactionSource = src, shape = CircleShape, colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.secondaryContainer, contentColor = MaterialTheme.colorScheme.onSecondaryContainer)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) } }
@Composable private fun GoodButtonGlass(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { val src = remember { MutableInteractionSource() }; Button(onClick, modifier.fillMaxWidth().heightIn(min = 52.dp).pressScale(src), interactionSource = src, shape = CircleShape, colors = ButtonDefaults.buttonColors(containerColor = Good, contentColor = Color.White)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) } }
@Composable private fun BadButtonGlass(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) = TextButton(onClick, modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled, shape = CircleShape, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }
@Composable private fun SmallButtonGlass(text: String, modifier: Modifier = Modifier, tonal: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) =
    if (tonal) FilledTonalButton(onClick, modifier.heightIn(min = 40.dp), enabled = enabled, shape = CircleShape, contentPadding = PaddingValues(horizontal = 14.dp), colors = ButtonDefaults.filledTonalButtonColors(containerColor = MaterialTheme.colorScheme.secondaryContainer, contentColor = MaterialTheme.colorScheme.onSecondaryContainer)) { Text(text, style = MaterialTheme.typography.labelMedium) }
    else Button(onClick, modifier.heightIn(min = 40.dp), enabled = enabled, shape = CircleShape, contentPadding = PaddingValues(horizontal = 14.dp), colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.onSurface, contentColor = MaterialTheme.colorScheme.surface)) { Text(text, style = MaterialTheme.typography.labelMedium) }
/** Add, then a -/qty/+ stepper once the item is in the cart; search results and provider products share it.
 *  Add is solid, in the stepper's own colour with a plus, so it stands out on a product card (QA BUG-066). */
@Composable
fun AddStepper(qty: Int, onAdd: (Int) -> Unit) =
    if (qty == 0) Button({ onAdd(1) }, Modifier.heightIn(min = 38.dp), shape = MaterialTheme.shapes.small, contentPadding = PaddingValues(start = 10.dp, end = 14.dp),
        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary)) {
        Icon(Icons.Rounded.Add, null, Modifier.size(18.dp)); Text(stringResource(R.string.g4_add), Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold)) }
    else Row(Modifier.height(38.dp).clip(MaterialTheme.shapes.small).background(MaterialTheme.colorScheme.primary), verticalAlignment = Alignment.CenterVertically) {
        val c = MaterialTheme.colorScheme.onPrimary
        Icon(Icons.Rounded.Remove, stringResource(R.string.g4_cd_remove_one), Modifier.minimumInteractiveComponentSize().clickable { onAdd(-1) }.padding(10.dp).size(18.dp), tint = c); Text("$qty", style = MaterialTheme.typography.labelMedium, color = c); Icon(Icons.Rounded.Add, stringResource(R.string.g4_cd_add_one), Modifier.minimumInteractiveComponentSize().clickable { onAdd(1) }.padding(10.dp).size(18.dp), tint = c) }
@Composable fun IconAction(icon: ImageVector, label: String, onClick: () -> Unit) = Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.clickable(onClick = onClick).padding(6.dp)) {
    Box(Modifier.size(46.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) { Icon(icon, label, tint = MaterialTheme.colorScheme.onSurface) }
    Text(label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
}

/* ---------- inputs ---------- */
@Composable
fun BucksField(value: String, onChange: (String) -> Unit, label: String? = null, placeholder: String = "", modifier: Modifier = Modifier, singleLine: Boolean = true, minLines: Int = 1, readOnly: Boolean = false, keyboard: androidx.compose.foundation.text.KeyboardOptions = androidx.compose.foundation.text.KeyboardOptions.Default, trailing: @Composable (() -> Unit)? = null) {
    Column(modifier.fillMaxWidth().padding(bottom = 14.dp)) {
        if (label != null) Label(label)
        OutlinedTextField(value = value, onValueChange = onChange, placeholder = { Text(placeholder, color = MaterialTheme.colorScheme.onSurfaceVariant) }, singleLine = singleLine, minLines = minLines, readOnly = readOnly, shape = MaterialTheme.shapes.medium, modifier = Modifier.fillMaxWidth(), keyboardOptions = keyboard, trailingIcon = trailing,
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = MaterialTheme.colorScheme.outline, focusedBorderColor = MaterialTheme.colorScheme.primary, unfocusedContainerColor = MaterialTheme.colorScheme.surface, focusedContainerColor = MaterialTheme.colorScheme.surface))
    }
}
@Composable fun Label(text: String) = Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(bottom = 6.dp))

/* ---------- surfaces ---------- */
@Composable
fun BucksCard(modifier: Modifier = Modifier, tint: Boolean = false, onClick: (() -> Unit)? = null, padding: Int = 16, content: @Composable ColumnScope.() -> Unit) {
    val shape = MaterialTheme.shapes.large
    val bg = if (tint) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainer
    var m = modifier.fillMaxWidth().clip(shape).background(bg)
    if (onClick != null) m = m.clickable(onClick = onClick)
    Column(m.padding(padding.dp), content = content)
}
/**
 * A bottom panel floating over a map: Thick glass (component 9). [scrollable]: give it a bounded height (weight or heightIn) and a panel
 * taller than that scrolls instead of pushing off screen. [source]: the map, when this sheet is one of the screen's two blurred surfaces.
 */
@Composable
private fun SheetGlass(modifier: Modifier = Modifier, scrollable: Boolean = false, source: GlassSource? = null, pinned: @Composable ColumnScope.() -> Unit = {}, content: @Composable ColumnScope.() -> Unit) =
    GlassSurface(modifier.fillMaxWidth(), tier = GlassTier.THICK, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp), source = source) {
        Column(Modifier.padding(horizontal = Gutter, vertical = 12.dp)) {
            Box(Modifier.fillMaxWidth().heightIn(min = 12.dp), contentAlignment = Alignment.Center) { Box(Modifier.width(32.dp).height(4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.2f))) }
            Spacer(Modifier.height(12.dp))
            pinned()
            Column(Modifier.then(if (scrollable) Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()) else Modifier)) { content() }
        }
    }
@Composable fun Divider() = HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

@Composable
fun Avatar(text: String? = null, icon: ImageVector? = null, size: Int = 44, tinted: Boolean = true, photoUrl: String? = null) {
    Box(Modifier.size(size.dp).clip(CircleShape).background(if (tinted) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
        // The initials stay underneath while the photo loads (and if it can't), so the circle is never blank.
        if (icon != null) Icon(icon, null, tint = if (tinted) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size((size * 0.5).dp))
        else Text(text ?: "?", color = if (tinted) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface, style = if (size >= 64) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.titleSmall)
        if (!photoUrl.isNullOrBlank()) coil.compose.AsyncImage(photoUrl, null, Modifier.fillMaxSize(), contentScale = androidx.compose.ui.layout.ContentScale.Crop)
    }
}

/** The one trust number shown everywhere: a single pill coloured by the recommend rate. With [onClick] it opens the ranking explainer. */
@Composable
private fun TrustBadgeGlass(t: Trust, compact: Boolean = false, onClick: (() -> Unit)? = null) {
    val pct = t.pct; val st = MaterialTheme.status
    // Green is reserved for verified and protected (Glass rule), so a well-recommended pill is neutral ink; low rates still warn.
    val (fg, bg) = when { pct == null -> MaterialTheme.colorScheme.onSurfaceVariant to MaterialTheme.colorScheme.surfaceContainer; pct >= 60 -> MaterialTheme.colorScheme.onSurface to MaterialTheme.colorScheme.surfaceContainerHigh; pct >= 40 -> st.warn to st.warnTint; else -> st.bad to st.badTint }
    // Recommendations read as votes everywhere: an up count and a down count, never stars or thumbs.
    Row((if (onClick != null) Modifier.minimumInteractiveComponentSize() else Modifier).clip(CircleShape).background(bg).then(if (onClick != null) Modifier.clickable(onClickLabel = stringResource(R.string.g4_trust_how_ranked), onClick = onClick) else Modifier).padding(horizontal = 10.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        val side = shownVote(t.up, t.down)
        if (side == null) Text(if (compact || pct == null) stringResource(R.string.g4_trust_new) else stringResource(R.string.g4_trust_new_so_far, t.total.toString()), style = MaterialTheme.typography.labelMedium, color = fg, maxLines = 1)
        else VoteMark(t.up, t.down, fg, side = side)
    }
}

@Composable
fun Pill(text: String, bg: Color, fg: Color) = Box(Modifier.clip(CircleShape).background(bg).padding(horizontal = 9.dp, vertical = 3.dp)) { Text(text, style = MaterialTheme.typography.labelSmall, color = fg) }
@Composable fun PillPurple(text: String) = Pill(text, MaterialTheme.colorScheme.primaryContainer, MaterialTheme.colorScheme.onPrimaryContainer)
@Composable fun PillGrey(text: String) = Pill(text, MaterialTheme.colorScheme.surfaceContainerHigh, MaterialTheme.colorScheme.onSurfaceVariant)
@Composable fun PillGood(text: String) = MaterialTheme.status.let { Pill(text, it.goodTint, it.good) }
@Composable fun PillBad(text: String) = MaterialTheme.status.let { Pill(text, it.badTint, it.bad) }
@Composable fun PillWarn(text: String) = MaterialTheme.status.let { Pill(text, it.warnTint, it.warn) }

@Composable
private fun ChipGlass(text: String, selected: Boolean = false, icon: ImageVector? = null, onClick: () -> Unit) {
    // Glass chip: an on chip is filled ink, an off chip is outlined, so the state is not colour alone.
    val bg = if (selected) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.surface
    val fg = if (selected) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.onSurface
    // widthIn(48) on the visual so the 48dp touch slot never centres a short chip away from the row start (gutter).
    Row(Modifier.minimumInteractiveComponentSize().widthIn(min = 48.dp).clip(CircleShape).background(bg).then(if (selected) Modifier else Modifier.border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)).clickable(onClick = onClick).padding(horizontal = 13.dp, vertical = 8.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, null, tint = fg, modifier = Modifier.size(15.dp)); Spacer(Modifier.width(6.dp)) }
        Text(text, style = MaterialTheme.typography.labelMedium, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
@Composable
fun ChipRow(items: List<String>, selected: String? = null, modifier: Modifier = Modifier, onClick: (String) -> Unit) = Row(modifier.horizontalScrollIfNeeded(), horizontalArrangement = Arrangement.spacedBy(8.dp)) { items.forEach { Chip(it, selected = it == selected) { onClick(it) } } }
@Composable fun Modifier.horizontalScrollIfNeeded(): Modifier = this.then(Modifier.horizontalScroll(rememberScrollState()))
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FlowChips(items: List<String>, selected: Set<String> = emptySet(), onClick: (String) -> Unit) =
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { items.forEach { Chip(it, selected = it in selected) { onClick(it) } } }

@Composable
fun Notice(text: String, modifier: Modifier = Modifier) = Row(modifier.fillMaxWidth().clip(MaterialTheme.shapes.small).background(MaterialTheme.colorScheme.primaryContainer).padding(12.dp), verticalAlignment = Alignment.Top) {
    Icon(Icons.Rounded.Info, null, tint = MaterialTheme.colorScheme.onPrimaryContainer, modifier = Modifier.size(16.dp).padding(top = 1.dp)); Spacer(Modifier.width(8.dp))
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onPrimaryContainer)
}

@Composable
fun VoteButton(text: String, active: Boolean, up: Boolean, icon: ImageVector? = if (up) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, onClick: () -> Unit) {
    val st = MaterialTheme.status
    val bg = if (!active) MaterialTheme.colorScheme.surfaceContainer else if (up) st.goodTint else st.badTint
    val fg = if (!active) MaterialTheme.colorScheme.onSurface else if (up) st.good else st.bad
    Row(Modifier.clip(CircleShape).background(bg).clickable(onClick = withHaptic(onClick)).padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { if (icon != null) { Icon(icon, null, tint = fg, modifier = Modifier.size(15.dp)); Spacer(Modifier.width(6.dp)) }; Text(text, color = fg, style = MaterialTheme.typography.labelMedium) }
}

@Composable
fun StatusLine(text: String, detail: String? = null, done: Boolean, now: Boolean, last: Boolean = false) {
    Row(verticalAlignment = Alignment.Top) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(12.dp).clip(CircleShape).background(if (done) Good else if (now) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline))
            if (!last) Box(Modifier.width(2.dp).height(30.dp).background(if (done) Good else MaterialTheme.colorScheme.outlineVariant))
        }
        Column(Modifier.padding(start = 14.dp).offset(y = (-3).dp)) {
            Text(text, style = MaterialTheme.typography.titleSmall, color = if (done || now) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
            if (now && detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ListRowGlass(title: String, subtitle: String? = null, leading: @Composable () -> Unit, trailing: @Composable (() -> Unit)? = null, onClick: (() -> Unit)? = null) {
    // Glass list row (component 6): at least 56 high and grows with text size; title and subtitle wrap to two lines before they cut off.
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(horizontal = Gutter, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        leading()
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) { Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis); if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        trailing?.invoke()
    }
}

/**
 * A point on [BucksMap]. A pin with an [id] can be tapped (BucksMap's onPinTap) and gets a 48 dp touch area. A pin with a [badge] is drawn as
 * a small rounded label with that text (a place's rank and recommend count) instead of a dot; [selected] draws it filled.
 */
data class MapPin(val x: Float, val y: Float, val label: String, val color: Color, val big: Boolean = false, val at: com.bucks.app.data.LatLng? = null,
    val id: String? = null, val badge: String? = null, val selected: Boolean = false)
fun pinAt(at: com.bucks.app.data.LatLng, label: String, color: Color, big: Boolean = false) = com.bucks.app.data.Geo.toPercent(at).let { (x, y) -> MapPin(x, y, label, color, big, at) }

/** Simulated map. Swap for Google Maps Compose once an API key exists; pins use 0–100 percent coordinates. */
@Composable
fun SimMap(modifier: Modifier = Modifier, pins: List<MapPin>, radiusAt: Offset? = null, route: Pair<Offset, Offset>? = null) {
    val dark = MaterialTheme.colorScheme.background.luminance() < 0.5f
    val bg = if (dark) Color(0xFF1A1622) else Color(0xFFEFEFF3); val road = if (dark) Color(0xFF262130) else Color.White
    val water = if (dark) Color(0xFF1E2836) else Color(0xFFD6E4F3); val park = if (dark) Color(0xFF1E281F) else Color(0xFFDDEBD5)
    val primary = MaterialTheme.colorScheme.primary
    Box(modifier.background(bg)) {
        Canvas(Modifier.fillMaxSize()) {
            val w = size.width; val h = size.height
            fun px(x: Float): Float = w * x / 100f
            fun py(y: Float): Float = h * y / 100f
            drawOval(water, topLeft = Offset(px(6f), py(13f)), size = Size(px(24f), py(14f)))
            drawOval(water, topLeft = Offset(px(75f), py(72f)), size = Size(px(20f), py(12f)))
            drawRoundRect(park, topLeft = Offset(px(62f), py(6f)), size = Size(px(22f), py(14f)), cornerRadius = CornerRadius(12f))
            drawRoundRect(park, topLeft = Offset(px(8f), py(72f)), size = Size(px(18f), py(16f)), cornerRadius = CornerRadius(12f))
            listOf(35f, 68f).forEach { y -> drawLine(road, Offset(0f, py(y)), Offset(w, py(y)), strokeWidth = 10f) }
            listOf(30f, 58f).forEach { x -> drawLine(road, Offset(px(x), 0f), Offset(px(x), h), strokeWidth = 10f) }
            drawLine(road, Offset(0f, py(10f)), Offset(w, py(30f)), strokeWidth = 10f)
            drawLine(road, Offset(px(75f), 0f), Offset(px(60f), h), strokeWidth = 10f)
            listOf(50f, 85f).forEach { y -> drawLine(road, Offset(0f, py(y)), Offset(w, py(y)), strokeWidth = 4f) }
            listOf(15f, 45f, 88f).forEach { x -> drawLine(road, Offset(px(x), 0f), Offset(px(x), h), strokeWidth = 4f) }
            radiusAt?.let { c -> drawCircle(primary.copy(alpha = 0.07f), radius = px(30f), center = Offset(px(c.x), py(c.y))); drawCircle(primary.copy(alpha = 0.6f), radius = px(30f), center = Offset(px(c.x), py(c.y)), style = Stroke(width = 3f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(14f, 10f)))) }
            route?.let { (a, b) -> val p = Path(); p.moveTo(px(a.x), py(a.y)); p.quadraticBezierTo(px((a.x + b.x) / 2 + 8), py((a.y + b.y) / 2 - 10), px(b.x), py(b.y)); drawPath(p, primary, style = Stroke(width = 7f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(18f, 12f)))) }
            pins.forEach { pin -> val c = Offset(px(pin.x), py(pin.y)); val r = if (pin.big) 20f else 13f
                drawCircle(pin.color.copy(alpha = 0.18f), radius = r + 14f, center = c); drawCircle(Color.White, radius = r + 4f, center = c); drawCircle(pin.color, radius = r, center = c) }
        }
        BoxWithConstraints(Modifier.fillMaxSize()) {
            pins.filter { it.label.isNotBlank() }.forEach { pin ->
                Surface(Modifier.offset(x = maxWidth * (pin.x / 100f) - 28.dp, y = maxHeight * (pin.y / 100f) + 12.dp), shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.surface, shadowElevation = 2.dp) { Text(pin.label, style = MaterialTheme.typography.labelSmall, maxLines = 1, modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)) }
            }
        }
    }
}
private fun Color.luminance(): Float = 0.2126f * red + 0.7152f * green + 0.0722f * blue

@Composable fun SectionTitle(text: String, modifier: Modifier = Modifier, action: String? = null, onAction: (() -> Unit)? = null) = Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) { Text(text, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f)); if (action != null && onAction != null) TextButton(onClick = onAction, contentPadding = PaddingValues(0.dp)) { Text(action, style = MaterialTheme.typography.labelMedium) } }
@Composable fun Muted(text: String, modifier: Modifier = Modifier, align: TextAlign? = null, maxLines: Int = Int.MAX_VALUE, minLines: Int = 1) = Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = modifier, textAlign = align, maxLines = maxLines, minLines = minLines, overflow = TextOverflow.Ellipsis)
@Composable fun Headline(text: String, modifier: Modifier = Modifier) = Text(text, style = MaterialTheme.typography.headlineMedium, modifier = modifier)

/*
 * Recommendations are arrows everywhere: up = recommended, down = not recommended. No words, no thumbs, no stars.
 * The one number shown is the larger side: a thing with more downs than ups shows the down arrow and the down count.
 */

/** Fewer people than this and a business, product or driver shows "New" rather than an arrow. */
const val VOTES_TO_SHOW = 3

/**
 * Which side a business, product or driver shows: null ("New") until [VOTES_TO_SHOW] people voted; the down side only once
 * at least [VOTES_TO_SHOW] different people voted down and they outnumber the ups, so one rival can't turn a new shop red.
 */
fun shownVote(up: Int, down: Int): Int? = when { up + down < VOTES_TO_SHOW -> null; down > up && down >= VOTES_TO_SHOW -> -1; else -> 1 }

/**
 * The counts a post's ↑ and ↓ carry, as (up, down); null hides that number. Before I vote, only the larger side shows (ties show the
 * ups, nothing while nobody voted). Once I've voted, the whole breakdown shows, both numbers, for every post I've voted on.
 */
fun postCountsShown(up: Int, down: Int, my: Int): Pair<Int?, Int?> = when {
    my != 0 -> up to down
    up >= down -> up.takeIf { it > 0 } to null
    else -> null to down
}

/**
 * The small comment box under a post, wherever a post shows: one quiet line until someone types, then a send arrow. Voting is one tap
 * on an arrow; saying why is this box, never a sheet in the way.
 */
@Composable
fun InlineCommentBox(modifier: Modifier = Modifier, onSend: (String) -> Unit) {
    var text by remember { mutableStateOf("") }; val focus = androidx.compose.ui.platform.LocalFocusManager.current
    val send = { val t = text.trim(); if (t.isNotEmpty()) { onSend(t); text = ""; focus.clearFocus() } }
    val small = MaterialTheme.typography.bodySmall
    Row(modifier.fillMaxWidth().heightIn(min = 36.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 14.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.foundation.text.BasicTextField(text, { text = it.take(1000) }, Modifier.weight(1f).padding(vertical = 9.dp), singleLine = true, textStyle = small.copy(color = MaterialTheme.colorScheme.onSurface),
            cursorBrush = androidx.compose.ui.graphics.SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(imeAction = androidx.compose.ui.text.input.ImeAction.Send, capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.Sentences),
            keyboardActions = androidx.compose.foundation.text.KeyboardActions(onSend = { send() }),
            decorationBox = { inner -> Box { if (text.isEmpty()) Text(stringResource(R.string.g1_home_add_comment), style = small, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1); inner() } })
        if (text.isNotBlank()) Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.g1_cd_send_comment), Modifier.clip(CircleShape).clickable(onClick = send).padding(7.dp).size(18.dp), tint = MaterialTheme.colorScheme.primary)
    }
}

/** Why a down was given; the server takes the same codes (reviews.reason, profile_votes.reason). */
val VOTE_REASONS: List<Pair<String, String>> get() = listOf("LATE" to Str.get(R.string.g4_reason_late), "QUALITY" to Str.get(R.string.g4_reason_quality), "PRICE" to Str.get(R.string.g4_reason_price),
    "BEHAVIOUR" to Str.get(R.string.g4_reason_behaviour), "SAFETY" to Str.get(R.string.g4_reason_safety), "OTHER" to Str.get(R.string.g4_reason_other))

/** The larger side of a vote (or [side] when given): the arrow and its count, tinted [tint] (or green / red by the side when null). Ties show up. */
@Composable
fun VoteMark(up: Int, down: Int, tint: Color? = null, size: Int = 13, side: Int? = null) {
    val upWins = side?.let { it > 0 } ?: (up >= down)
    val c = tint ?: if (upWins) MaterialTheme.status.good else MaterialTheme.status.bad
    Icon(if (upWins) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, if (upWins) pluralStringResource(R.plurals.g4_cd_recommended_by, up, up) else pluralStringResource(R.plurals.g4_cd_not_recommended_by, down, down), tint = c, modifier = Modifier.size(size.dp))
    Text(" ${if (upWins) up else down}", style = MaterialTheme.typography.labelMedium, color = c, maxLines = 1)
}

/** An up or a down arrow on its own, as a 48dp button; [on] fills it with its colour. */
@Composable
fun VoteArrow(up: Boolean, on: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val st = MaterialTheme.status; val c = if (up) st.good else st.bad
    Box(modifier.minimumInteractiveComponentSize().heightIn(min = 44.dp).clip(MaterialTheme.shapes.small).background(if (on) c.copy(alpha = 0.15f) else Color.Transparent)
        .border(if (on) 2.dp else 1.dp, if (on) c else MaterialTheme.colorScheme.outline, MaterialTheme.shapes.small)
        .clickable(onClickLabel = if (up) stringResource(R.string.g4_vote_recommend) else stringResource(R.string.g4_vote_not_recommend), onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp), contentAlignment = Alignment.Center) {
        Icon(if (up) Icons.Rounded.ArrowUpward else Icons.Rounded.ArrowDownward, if (up) stringResource(R.string.g4_vote_recommend) else stringResource(R.string.g4_vote_not_recommend), Modifier.size(22.dp), tint = if (on) c else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * The box that opens on every arrow tap: the two arrows (the tapped one selected) and a feedback field. [onSubmit] gets the vote
 * and the trimmed text; the text is optional, so a quick vote is still one more tap.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VoteFeedbackSheet(title: String, initial: Int, initialText: String = "", busy: Boolean = false, askReason: Boolean = false, onSubmit: (Int, String, String?) -> Unit, onDismiss: () -> Unit) {
    var vote by remember { mutableIntStateOf(initial) }; var text by remember { mutableStateOf(initialText) }; var reason by remember { mutableStateOf<String?>(null) }
    ModalBottomSheet(onDismissRequest = onDismiss, dragHandle = { SheetCloseHandle(onDismiss) }) {
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            Text(title, style = MaterialTheme.typography.titleLarge)
            Row(Modifier.padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                VoteArrow(true, vote == 1, Modifier.weight(1f)) { vote = 1 }
                VoteArrow(false, vote == -1, Modifier.weight(1f)) { vote = -1 }
            }
            // After a real order or trip, a down needs a reason: it is what the owner can act on.
            if (askReason && vote < 0) { Text(stringResource(R.string.g4_vote_what_wrong), style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(top = 14.dp, bottom = 6.dp)); ReasonChips(reason) { reason = it } }
            OutlinedTextField(text, { text = it.take(500) }, Modifier.padding(top = 12.dp).fillMaxWidth(),
                placeholder = { Text(if (vote > 0) stringResource(R.string.g4_vote_good_hint) else stringResource(R.string.g4_vote_more_hint)) }, minLines = 3, maxLines = 6, supportingText = { Text("${text.length}/500") })
            Button({ onSubmit(vote, text.trim(), if (vote < 0) reason else null) }, Modifier.padding(top = 8.dp).fillMaxWidth().heightIn(min = 48.dp), enabled = !busy && !(askReason && vote < 0 && reason == null)) { Text(if (busy) stringResource(R.string.g4_vote_sending) else stringResource(R.string.g4_fb_post)) }
        }
    }
}

/** One of [VOTE_REASONS], as chips; tapping the chosen one again clears it. */
@Composable
fun ReasonChips(selected: String?, onPick: (String?) -> Unit) { val reasons = VOTE_REASONS
    FlowChips(reasons.map { it.second }, setOfNotNull(reasons.firstOrNull { it.first == selected }?.second)) { label ->
        val code = reasons.first { it.second == label }.first; onPick(if (code == selected) null else code) } }


/** One sign-up progress bar used by every setup step: [step] of [of] segments filled, so the steps read as one journey. */
@Composable fun SetupProgress(step: Int, of: Int, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        (1..of).forEach { i -> Box(Modifier.weight(1f).height(4.dp).clip(CircleShape).background(if (i <= step) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHigh)) }
    }
}

/** A bottom sheet's top bar: the drag handle, plus a visible 48 dp close button (swiping down is easy to miss, and some can't). */
@Composable fun SheetCloseHandle(onClose: () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(top = 6.dp)) {
        Box(Modifier.align(Alignment.TopCenter).padding(top = 8.dp).width(36.dp).height(4.dp).clip(CircleShape).background(MaterialTheme.colorScheme.outline))
        IconButton(onClose, Modifier.align(Alignment.CenterEnd).padding(end = 4.dp).size(48.dp)) { Icon(Icons.Rounded.Close, stringResource(R.string.g4_cd_close), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun BucksBottomBar(current: BottomTab, modifier: Modifier = Modifier, source: GlassSource? = null, onSelect: (BottomTab) -> Unit) { if (GlassUi.on) BucksBottomBarGlass(current = current, modifier = modifier, source = source, onSelect = onSelect) else BucksBottomBarLegacy(current = current, onSelect = onSelect) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun BucksRail(current: BottomTab, onSelect: (BottomTab) -> Unit) { if (GlassUi.on) BucksRailGlass(current = current, onSelect = onSelect) else BucksRailLegacy(current = current, onSelect = onSelect) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { if (GlassUi.on) PrimaryButtonGlass(text = text, modifier = modifier, enabled = enabled, onClick = onClick) else PrimaryButtonLegacy(text = text, modifier = modifier, enabled = enabled, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun DarkButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { if (GlassUi.on) DarkButtonGlass(text = text, modifier = modifier, enabled = enabled, onClick = onClick) else DarkButtonLegacy(text = text, modifier = modifier, enabled = enabled, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun GhostButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { if (GlassUi.on) GhostButtonGlass(text = text, modifier = modifier, enabled = enabled, onClick = onClick) else GhostButtonLegacy(text = text, modifier = modifier, enabled = enabled, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun TintButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { if (GlassUi.on) TintButtonGlass(text = text, modifier = modifier, onClick = onClick) else TintButtonLegacy(text = text, modifier = modifier, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun GoodButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) { if (GlassUi.on) GoodButtonGlass(text = text, modifier = modifier, onClick = onClick) else GoodButtonLegacy(text = text, modifier = modifier, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun BadButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) { if (GlassUi.on) BadButtonGlass(text = text, modifier = modifier, enabled = enabled, onClick = onClick) else BadButtonLegacy(text = text, modifier = modifier, enabled = enabled, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun SmallButton(text: String, modifier: Modifier = Modifier, tonal: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) { if (GlassUi.on) SmallButtonGlass(text = text, modifier = modifier, tonal = tonal, enabled = enabled, onClick = onClick) else SmallButtonLegacy(text = text, modifier = modifier, tonal = tonal, enabled = enabled, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun Sheet(modifier: Modifier = Modifier, scrollable: Boolean = false, source: GlassSource? = null, pinned: @Composable ColumnScope.() -> Unit = {}, content: @Composable ColumnScope.() -> Unit) { if (GlassUi.on) SheetGlass(modifier = modifier, scrollable = scrollable, source = source, pinned = pinned, content = content) else SheetLegacy(modifier = modifier, scrollable = scrollable, pinned = pinned, content = content) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun TrustBadge(t: Trust, compact: Boolean = false, onClick: (() -> Unit)? = null) { if (GlassUi.on) TrustBadgeGlass(t = t, compact = compact, onClick = onClick) else TrustBadgeLegacy(t = t, compact = compact, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun Chip(text: String, selected: Boolean = false, icon: ImageVector? = null, onClick: () -> Unit) { if (GlassUi.on) ChipGlass(text = text, selected = selected, icon = icon, onClick = onClick) else ChipLegacy(text = text, selected = selected, icon = icon, onClick = onClick) }

/** Glass switch (GlassUi): the glass body when on, the pre-redesign one when off. */
@Composable
fun ListRow(title: String, subtitle: String? = null, leading: @Composable () -> Unit, trailing: @Composable (() -> Unit)? = null, onClick: (() -> Unit)? = null) { if (GlassUi.on) ListRowGlass(title = title, subtitle = subtitle, leading = leading, trailing = trailing, onClick = onClick) else ListRowLegacy(title = title, subtitle = subtitle, leading = leading, trailing = trailing, onClick = onClick) }

/** While the mic listens: the waveform with a ring that grows and fades on repeat behind it, so it is clear the phone is hearing (QA BUG-045). */
@Composable
fun ListeningIcon(description: String, tint: Color = MaterialTheme.colorScheme.primary) = Box(contentAlignment = Alignment.Center) {
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "listening")
    val p by t.animateFloat(0f, 1f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1100, easing = androidx.compose.animation.core.LinearOutSlowInEasing)), label = "pulse")
    Box(Modifier.size(36.dp).clip(CircleShape).background(tint.copy(alpha = 0.12f)))
    Box(Modifier.size(36.dp).graphicsLayer { scaleX = 0.85f + 0.5f * p; scaleY = 0.85f + 0.5f * p; alpha = 1f - p }.border(2.dp, tint.copy(alpha = 0.45f), CircleShape))
    Icon(Icons.Rounded.GraphicEq, description, Modifier.size(22.dp).graphicsLayer { val s = 0.9f + 0.15f * kotlin.math.sin(p * 2 * Math.PI).toFloat(); scaleY = s }, tint = tint)
}
