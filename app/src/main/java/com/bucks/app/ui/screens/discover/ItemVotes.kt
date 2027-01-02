package com.bucks.app.ui.screens.discover

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.*
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.VoteMini
import com.bucks.app.ui.str
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Per-item ↑ / ↓ on a page's products and services (owner decision 2026-12-01; backend product_feedback.sql: rate_product,
 * clear_product_rating, product_ratings_summary, product_ratings_list). No new calls.
 *
 * rate_product replaces the stored comment on every call, so a one-tap arrow must send my earlier comment back or it would wipe it.
 * When I already voted, my comment is looked up first (product_ratings_list, up to 5 pages); if it can't be found the vote is left
 * alone. Taking a vote back (tapping my own arrow) clears it only when I left no comment; otherwise it asks me to open the item.
 */
class ItemVotes internal constructor(private val listingId: String, private val scope: CoroutineScope, private val vm: BucksViewModel) {
    var ratings by mutableStateOf<Map<String, RatingSummary>>(emptyMap()); private set
    var busy by mutableStateOf<String?>(null); private set

    // A failed read keeps the counts already shown rather than blanking every card.
    fun load() { scope.launch { runCatching { Backend.productRatings(listingId) }.onSuccess { rows -> ratings = rows.associateBy { it.key } } } }

    fun vote(key: String, v: Int) {
        if (busy != null) return
        val mine = ratings[key]?.mine
        scope.launch {
            busy = key
            runCatching {
                val comment = if (mine == null) "" else myComment(key) ?: error(Str.get(R.string.gl_item_vote_open))
                if (mine == v) { if (comment.isNotBlank()) error(Str.get(R.string.gl_item_vote_has_comment)); Backend.clearProductRating(listingId, key) }
                else Backend.rateProduct(listingId, key, v, comment)
            }.onFailure { e ->
                vm.toast(e.message?.takeIf { e is IllegalStateException } ?: com.bucks.app.data.friendlyError(e, Str.get(R.string.gl_item_vote_failed)))
            }
            ratings = runCatching { Backend.productRatings(listingId) }.getOrDefault(ratings.values.toList()).associateBy { it.key }
            busy = null
        }
    }

    private suspend fun myComment(key: String): String? {
        val me = vm.social.me?.id ?: return null
        var before: String? = null
        repeat(5) {
            val page = Backend.productComments(listingId, key, before)
            page.firstOrNull { it.profileId == me }?.let { return it.comment }
            if (page.size < 20) return ""
            before = page.last().updatedAt
        }
        return null
    }
}

@Composable
fun rememberItemVotes(vm: BucksViewModel, listingId: String): ItemVotes {
    val scope = rememberCoroutineScope()
    val v = remember(listingId) { ItemVotes(listingId, scope, vm) }
    LaunchedEffect(listingId) { v.load() }
    return v
}

/** The key an item is rated under, the same as the server's item_product_key: an imported product id, else the item's own id. */
fun itemKey(i: ItemRow): String = i.details.str("product_id")?.ifBlank { null } ?: i.id ?: i.name

/** ↑ n / ↓ n for one item. [canVote] false (my own page, page not live, signed out) shows the counts without letting me vote. */
@Composable
fun ItemVoteRow(votes: ItemVotes, key: String, name: String, canVote: Boolean, modifier: Modifier = Modifier) {
    val r = votes.ratings[key]
    if (!canVote && (r == null || r.votes == 0)) return
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        val on = canVote && votes.busy == null
        VoteMini(true, r?.mine == 1, r?.up ?: 0, name = name, enabled = on) { votes.vote(key, 1) }
        VoteMini(false, r?.mine == -1, r?.down ?: 0, name = name, enabled = on) { votes.vote(key, -1) }
    }
}
