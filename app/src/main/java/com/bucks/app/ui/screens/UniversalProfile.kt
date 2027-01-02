package com.bucks.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Badge
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.listingPhoto
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes

/*
 * Universal profile (board "Universal profile system", spec v1.1 §6a): one set of pieces for a person, a business page and a skill page.
 *   Header: cover + photo (ProfileMediaHeader; round for people and skills, rounded square for businesses), name + one line, the
 *           "% recommend" line with ↑ n / ↓ n (pages only; no person % until person trust exists), stats (synced · posts · one type stat),
 *           actions (Sync · Message · Share + one type action), and for a person the "My pages" row.
 *   Tabs:   always Feed · About · Media · Files first and Recommendations last; the middle is the type's: business Products · Services · Jobs,
 *           skill Services · Jobs, person none. A type tab with nothing in it is hidden.
 *   Recommendations: on a person, what they recommended; on a page, what others say about it (↑ / ↓ with comments).
 */

object ProfileTab { const val FEED = "feed"; const val ABOUT = "about"; const val MEDIA = "media"; const val FILES = "files"; const val PRODUCTS = "products"; const val SERVICES = "services"
    const val JOBS = "jobs"; const val MORE = "more"; const val RECS = "recs" }

enum class ProfileKind { PERSON, BUSINESS, SKILL, OTHER }

/**
 * The tab list in the fixed order. [more] is a page's other catalogue (programs, events, a driver's fare, a space's terms) under its own
 * label; it sits after the type tabs and is never one of the shared four.
 */
@Composable
fun universalTabs(kind: ProfileKind, products: Boolean = false, services: Boolean = false, jobs: Boolean = false, more: String? = null): List<Pair<String, String>> {
    if (kind == ProfileKind.BUSINESS) {
        val tabs = mutableListOf(
            // Locked order (SOCIAL_AND_ALGORITHMS_AUDIT §6 #8): Feed · About · Media · Products · Services · Jobs · Recommendations.
            // A page's documents live in Media, after the gallery ("Media on pages = gallery + showcase files").
            ProfileTab.FEED to stringResource(R.string.gl_tab_feed),
            ProfileTab.ABOUT to stringResource(R.string.gl_tab_about),
            ProfileTab.MEDIA to stringResource(R.string.gl_tab_media),
        )
        if (products) tabs += ProfileTab.PRODUCTS to stringResource(R.string.gl_tab_products)
        if (services) tabs += ProfileTab.SERVICES to stringResource(R.string.gl_tab_services)
        if (jobs) tabs += ProfileTab.JOBS to stringResource(R.string.gl_tab_jobs)
        if (more != null) tabs += ProfileTab.MORE to more
        tabs += ProfileTab.RECS to stringResource(R.string.gl_tab_recs)
        return tabs
    }
    val tabs = mutableListOf(
        ProfileTab.FEED to stringResource(R.string.gl_tab_feed),
        ProfileTab.ABOUT to stringResource(R.string.gl_tab_about),
        ProfileTab.MEDIA to stringResource(R.string.gl_tab_media),
        ProfileTab.FILES to stringResource(R.string.gl_tab_files),
    )
    if (kind == ProfileKind.SKILL) return tabs + listOf(ProfileTab.SERVICES to stringResource(R.string.gl_tab_services), ProfileTab.JOBS to stringResource(R.string.gl_tab_jobs), ProfileTab.RECS to stringResource(R.string.gl_tab_recs))
    if (more != null) tabs += ProfileTab.MORE to more
    tabs += ProfileTab.RECS to stringResource(R.string.gl_tab_recs)
    return tabs
}

/** Scrolling underline tabs (up to seven): ink underline and bold on the chosen one, never colour alone. */
@Composable
fun ProfileTabRow(tabs: List<Pair<String, String>>, selected: String, onSelect: (String) -> Unit, modifier: Modifier = Modifier) {
    val ink = MaterialTheme.colorScheme.onSurface
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = Gutter).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            tabs.forEach { (k, label) ->
                val on = k == selected
                Box(Modifier.heightIn(min = GlassSpace_tap).selectable(on, role = Role.Tab) { onSelect(k) }, contentAlignment = Alignment.Center) {
                    Text(label, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = if (on) FontWeight.ExtraBold else FontWeight.SemiBold),
                        color = if (on) ink else MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, modifier = Modifier.padding(vertical = 12.dp))
                    if (on) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp).background(ink))
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(MaterialTheme.colorScheme.outline))
    }
}
private val GlassSpace_tap = 44.dp

/** One number in the stats card; [onClick] makes it a button. */
data class ProfileStat(val value: String, val label: String, val icon: androidx.compose.ui.graphics.vector.ImageVector? = null, val onClick: (() -> Unit)? = null)

/** Name + one line + bio, then the optional "% recommend" line, the stats card, the action tiles and anything extra (My pages). */
@Composable
fun UniversalProfileHeader(name: String, line: String, bio: String? = null, stats: List<ProfileStat>, modifier: Modifier = Modifier,
                           recommend: (@Composable () -> Unit)? = null, badges: @Composable () -> Unit = {},
                           actions: (@Composable RowScope.() -> Unit)? = null, extra: @Composable () -> Unit = {}) {
    Column(modifier.padding(horizontal = Gutter).padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column {
            Text(name.ifBlank { " " }, style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.ExtraBold), modifier = Modifier.semantics { heading() }, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (line.isNotBlank()) Muted(line, maxLines = 2)
            badges()
            if (!bio.isNullOrBlank()) Text(bio, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(top = 4.dp))
        }
        recommend?.invoke()
        if (stats.isNotEmpty()) ProfileStatsCard(stats)
        if (actions != null) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), content = actions)
        extra()
    }
}

@Composable
fun ProfileStatsCard(stats: List<ProfileStat>) {
    val line = MaterialTheme.colorScheme.outline
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surface).padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        stats.forEachIndexed { i, st ->
            if (i > 0) Box(Modifier.width(1.dp).height(32.dp).background(line))
            Column(Modifier.weight(1f).heightIn(min = 52.dp).then(if (st.onClick != null) Modifier.clickable(role = Role.Button, onClick = st.onClick) else Modifier).padding(vertical = 6.dp, horizontal = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                if (st.icon != null) Icon(st.icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
                else Text(st.value, style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold), maxLines = 1)
                Text(st.label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, textAlign = TextAlign.Center)
            }
        }
    }
}

/** The Sync tile for a person or a page: Sync (filled) / Requested / Accept / Synced. */
@Composable
fun SyncTile(state: String, modifier: Modifier = Modifier, busy: Boolean = false, enabled: Boolean = state != "SENT", onClick: () -> Unit) {
    val label = stringResource(when (state) { "SYNCED" -> R.string.gl_synced; "SENT" -> R.string.gl_requested; "INCOMING" -> R.string.gl_accept; else -> R.string.gl_sync })
    ActionTile(if (state == "SYNCED") Icons.Rounded.Check else Icons.Rounded.Sync, label, modifier,
        on = state == "SYNCED", busy = busy, enabled = enabled, onClick = onClick)
}

/** A person's About: area, Bucks ID and bio. */
@Composable
fun PersonAbout(area: String, code: String?, bio: String) = Column(Modifier.padding(Gutter), verticalArrangement = Arrangement.spacedBy(10.dp)) {
    if (area.isNotBlank()) Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.LocationOn, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Text(area, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(start = 10.dp)) }
    if (code != null) Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Rounded.Badge, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant); Text(stringResource(R.string.g5_bucks_id_code, code), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(start = 10.dp)) }
    if (bio.isNotBlank()) Text(bio, style = MaterialTheme.typography.bodyMedium)
    if (area.isBlank() && code == null && bio.isBlank()) Muted(stringResource(R.string.gl_about_empty))
}

/** "My pages": the business and skill pages I own or help run, plus New (the existing Pro create flow). */
@Composable
fun MyPagesRow(vm: BucksViewModel, onOpen: (String) -> Unit, onNew: () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface; val card = MaterialTheme.colorScheme.surface; val line = MaterialTheme.colorScheme.outline
    val pages = vm.myListings.listings.filter { it.kind == "BUSINESS" || it.kind == "SKILL" }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.gl_my_pages).uppercase(), style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.ExtraBold), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            pages.forEach { l ->
                Row(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(card).border(1.dp, line, CircleShape).clickable(role = Role.Button) { onOpen(Routes.listing(l.id)) }.padding(start = 6.dp, end = 14.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Avatar(initials(l.title.ifBlank { "?" }), size = 28, photoUrl = Backend.listingPhoto(l.photoUrl))
                    Text(l.title, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), color = ink, maxLines = 1, modifier = Modifier.padding(start = 8.dp)) }
            }
            Row(Modifier.heightIn(min = 44.dp).clip(CircleShape).background(card).border(1.dp, line, CircleShape).clickable(role = Role.Button, onClickLabel = stringResource(R.string.gl_cd_new_page), onClick = onNew).padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Add, null, Modifier.size(16.dp), tint = ink); Text(stringResource(R.string.gl_new_page), style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold), color = ink, modifier = Modifier.padding(start = 6.dp)) }
        }
    }
}


/**
 * Phase 1b B5 (switch app_person_trust): a person's "N% recommend" stat, only when person_trust says `shown` (enough votes, and
 * the server's own rules). Null when off, not shown, or the function isn't on the server: the profile then shows no %.
 */
@Composable
fun rememberPersonTrustStat(profileId: String?): ProfileStat? {
    if (profileId == null || !com.bucks.app.data.Features.has(com.bucks.app.data.Features.PERSON_TRUST)) return null
    val t by androidx.compose.runtime.produceState<com.bucks.app.data.PersonTrust?>(null, profileId) { value = runCatching { com.bucks.app.data.Phase1b.personTrust(profileId) }.getOrNull() }
    val tr = t?.takeIf { it.shown && it.pct != null } ?: return null
    return ProfileStat("${tr.pct}%", stringResource(R.string.gl_stat_recommend, tr.votes))
}
