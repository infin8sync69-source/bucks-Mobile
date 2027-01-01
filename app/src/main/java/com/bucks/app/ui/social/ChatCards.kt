package com.bucks.app.ui.social

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.Event
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.Article
import androidx.compose.material.icons.rounded.Storefront
import androidx.compose.material.icons.rounded.Work
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.bucks.app.R
import com.bucks.app.data.Backend
import com.bucks.app.data.CardRef
import com.bucks.app.data.Money
import com.bucks.app.data.ResolvedCard
import com.bucks.app.data.resolveCards
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.SignedImage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Cards seen on one screen, resolved in batches with resolve_cards (one call for everything not yet known). The server decides what
 * each viewer may see, so a card shows today's price and state, or "No longer available".
 */
class CardCache(private val scope: CoroutineScope) {
    val resolved = mutableStateMapOf<CardRef, ResolvedCard>()
    private val asked = HashSet<CardRef>()
    fun want(refs: Collection<CardRef>) {
        val fresh = refs.filter { asked.add(it) }
        if (fresh.isEmpty()) return
        scope.launch {
            runCatching { Backend.resolveCards(fresh) }.onSuccess { rows -> rows.forEach { resolved[it.ref] = it } }
                .onFailure { asked.removeAll(fresh.toSet()) }
        }
    }
    /** Asks again (after my vote on a post card, or a pull to refresh). */
    fun refresh(ref: CardRef) { asked.remove(ref); want(listOf(ref)) }
}

@Composable fun rememberCardCache(): CardCache { val scope = rememberCoroutineScope(); return remember { CardCache(scope) } }

/** The app screen for a card's route (resolve_cards: listing/<id>[?item=<id>], job/<id>, post/<id>, chat/<id>?plan=<id>). */
fun cardNavRoute(route: String?): String? {
    val r = route?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val id = r.substringAfter('/').substringBefore('?')
    if (id.isBlank()) return null
    return when {
        r.startsWith("listing/") -> Routes.listing(id)
        r.startsWith("job/") -> Routes.job(id)
        r.startsWith("post/") -> Routes.post(id)
        r.startsWith("chat/") -> Routes.chat(id)
        else -> null
    }
}

@Composable private fun kindLabel(kind: String) = stringResource(when (kind) {
    "listing" -> R.string.sw_card_listing; "item" -> R.string.sw_card_item; "job" -> R.string.sw_card_job; "plan" -> R.string.sw_card_plan; else -> R.string.sw_card_post })
@Composable private fun openLabel(kind: String) = stringResource(when (kind) {
    "listing" -> R.string.sw_open_listing; "item" -> R.string.sw_open_item; "job" -> R.string.sw_open_job; "plan" -> R.string.sw_open_plan; else -> R.string.sw_open_post })
private fun kindIcon(kind: String) = when (kind) {
    "listing" -> Icons.Rounded.Storefront; "item" -> Icons.Rounded.Inventory2; "job" -> Icons.Rounded.Work; "plan" -> Icons.Rounded.Event; else -> Icons.Rounded.Article }

/** The card inside a chat bubble: what it is, a picture, today's title and state, one action, and ↑ on a post. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun ChatCard(vm: BucksViewModel, ref: CardRef, card: ResolvedCard?, fg: Color, onOpen: (String) -> Unit, onVoted: () -> Unit, onLongPress: () -> Unit = {}) {
    val scope = rememberCoroutineScope()
    val available = card?.available != false
    Column(Modifier.widthIn(min = 220.dp, max = 280.dp).clip(RoundedCornerShape(14.dp)).background(fg.copy(alpha = .10f))
        // A long press still opens the message's actions (reply, report, delete), also on a card with no note.
        .combinedClickable(role = Role.Button, onClickLabel = openLabel(ref.kind), onLongClick = onLongPress) { if (card != null && available) cardNavRoute(card.route)?.let(onOpen) }) {
        val thumb = card?.thumb?.takeIf { available && it.isNotBlank() }
        if (thumb != null && listOf(".mp4", ".mov", ".pdf").none { thumb.substringBefore('?').endsWith(it, true) }) {
            val mod = Modifier.fillMaxWidth().height(140.dp).clip(RoundedCornerShape(topStart = 14.dp, topEnd = 14.dp))
            if (thumb.startsWith("http")) AsyncImage(thumb, null, mod, contentScale = ContentScale.Crop) else SignedImage(vm, "posts", thumb, mod, maxPx = 640)
        }
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(kindIcon(ref.kind), null, tint = fg.copy(alpha = .75f), modifier = Modifier.size(14.dp))
                Text("  " + kindLabel(ref.kind), style = MaterialTheme.typography.labelSmall, color = fg.copy(alpha = .75f))
                when (card?.state) {
                    "SOLD_OUT" -> StateChip(stringResource(R.string.sw_sold_out), fg)
                    "CLOSED" -> StateChip(stringResource(R.string.sw_closed), fg)
                }
            }
            when {
                card == null -> Text("…", style = MaterialTheme.typography.titleSmall, color = fg, modifier = Modifier.padding(top = 4.dp))
                !available || (card.state == "CLOSED" && card.title == null) -> Text(stringResource(R.string.sw_unavailable), style = MaterialTheme.typography.titleSmall, color = fg.copy(alpha = .8f), modifier = Modifier.padding(top = 4.dp))
                else -> {
                    card.title?.let { Text(it, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = fg, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp)) }
                    card.subtitle?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = fg.copy(alpha = .8f), maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp)) }
                    card.price?.let { p -> Text(card.currency?.let { c -> Money.formatIn(c, p.toDouble()) } ?: Money.format(p), style = MaterialTheme.typography.titleSmall, color = fg, modifier = Modifier.padding(top = 4.dp)) }
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                        if (ref.kind == "post") {
                            val mine = card.myVote == 1
                            Row(Modifier.clip(CircleShape).background(if (mine) fg.copy(alpha = .18f) else Color.Transparent).semantics { selected = mine }
                                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.g2_recommend)) {
                                    val me = vm.social.me?.id ?: return@clickable
                                    scope.launch { runCatching { Backend.vote(ref.id, me, if (mine) 0 else 1) }.onSuccess { onVoted() }.onFailure { vm.toast(com.bucks.app.data.friendlyError(it)) } }
                                }.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.ArrowUpward, stringResource(R.string.g2_recommend), tint = fg, modifier = Modifier.size(18.dp))
                                card.up?.takeIf { it > 0 }?.let { Text(" $it", style = MaterialTheme.typography.labelLarge, color = fg, fontWeight = if (mine) FontWeight.Bold else FontWeight.Normal) }
                            }
                        } else Spacer(Modifier.width(1.dp))
                        Text(openLabel(ref.kind), style = MaterialTheme.typography.labelLarge, color = fg, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}

@Composable private fun StateChip(text: String, fg: Color) {
    Box(Modifier.padding(start = 8.dp).clip(CircleShape).background(fg.copy(alpha = .16f)).padding(horizontal = 8.dp, vertical = 2.dp)) {
        Text(text, style = MaterialTheme.typography.labelSmall, color = fg)
    }
}
