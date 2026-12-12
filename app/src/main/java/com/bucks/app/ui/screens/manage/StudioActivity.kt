package com.bucks.app.ui.screens.manage

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.ActivityEvent
import com.bucks.app.data.ActivityTodo
import com.bucks.app.data.ListingActivity
import com.bucks.app.data.todos
import com.bucks.app.ui.components.BucksCard
import com.bucks.app.ui.components.Muted
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.ago

/**
 * The Studio's Activity section (QA BUG-075): across every page I run, what needs me now, the last 7 days, and what happened lately.
 * Each row goes straight to where it is handled: orders, job applications, documents, or the page's dashboard ([open] takes a route).
 */
@Composable
fun StudioActivity(activity: List<ListingActivity>, feed: List<ActivityEvent>, open: (String) -> Unit) {
    val todos = remember(activity) { activity.todos() }
    var showAll by remember { mutableStateOf(false) }
    val many = activity.size > 1
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        BucksCard {
            Text(stringResource(R.string.gl_act_needs_you), style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
            if (todos.isEmpty()) Muted(stringResource(R.string.gl_act_caught_up), Modifier.padding(top = 4.dp))
            else todos.take(6).forEach { t ->
                ActivityRow(icon(t.target), todoLine(t), if (many) t.title else null, null, urgent = t.target == ActivityTodo.Target.ORDERS) { open(route(t)) }
            }
        }
        WeekTiles(activity)
        if (feed.isNotEmpty()) BucksCard {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.gl_act_recent), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f).semantics { heading() })
                if (feed.size > 5) TextButton({ showAll = !showAll }) { Text(stringResource(if (showAll) R.string.gl_act_less else R.string.gl_act_all)) }
            }
            feed.take(if (showAll) 30 else 5).forEach { e ->
                ActivityRow(icon(e), eventLine(e), if (many) e.listingTitle else null, ago(e.at), urgent = false) { open(route(e)) }
            }
        }
    }
}

@Composable
private fun WeekTiles(activity: List<ListingActivity>) {
    val tiles = listOf(
        stringResource(R.string.gl_act_orders) to "${activity.sumOf { it.ordersWeek }}",
        stringResource(R.string.gl_act_sales) to "₹${activity.sumOf { it.salesWeek }}",
        stringResource(R.string.gl_act_recommended) to "${activity.sumOf { it.recsWeek }}",
        stringResource(R.string.gl_act_reviews) to "${activity.sumOf { it.reviewsUpWeek }} 👍  ${activity.sumOf { it.reviewsDownWeek }} 👎")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.gl_act_week), style = MaterialTheme.typography.titleSmall, modifier = Modifier.semantics { heading() })
        tiles.chunked(2).forEach { pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                pair.forEach { (label, value) ->
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(14.dp)).background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f)).padding(12.dp)) {
                        Text(value, style = MaterialTheme.typography.titleMedium); Muted(label)
                    }
                }
            }
        }
    }
}

@Composable
private fun ActivityRow(icon: ImageVector, title: String, detail: String?, trailing: String?, urgent: Boolean, onClick: () -> Unit) {
    Surface(onClick = onClick, color = androidx.compose.ui.graphics.Color.Transparent) {
        Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(34.dp).clip(CircleShape).background(if (urgent) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) {
                Icon(icon, null, Modifier.size(17.dp), tint = if (urgent) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface)
            }
            Column(Modifier.weight(1f)) { Text(title, style = MaterialTheme.typography.bodyMedium, maxLines = 2); detail?.let { Muted(it) } }
            trailing?.let { Muted(it) }
            Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun todoLine(t: ActivityTodo): String = when (t.target) {
    ActivityTodo.Target.ORDERS -> pluralStringResource(R.plurals.gl_act_orders_waiting, t.count, t.count)
    ActivityTodo.Target.JOBS -> pluralStringResource(R.plurals.gl_act_applications, t.count, t.count)
    ActivityTodo.Target.PAGE -> pluralStringResource(R.plurals.gl_act_follow_requests, t.count, t.count)
    ActivityTodo.Target.DOCS -> pluralStringResource(R.plurals.gl_act_docs, t.count, t.count)
}

@Composable
private fun eventLine(e: ActivityEvent): String {
    val name = e.who ?: stringResource(R.string.gl_act_someone); val amt = e.amount ?: 0
    return when (e.kind) {
        "ORDER" -> when (e.detail) {
            "PLACED" -> stringResource(R.string.gl_act_ev_ordered, name, amt)
            "DELIVERED" -> stringResource(R.string.gl_act_ev_delivered, name, amt)
            "CANCELLED", "REJECTED" -> stringResource(R.string.gl_act_ev_cancelled, name, amt)
            else -> stringResource(R.string.gl_act_ev_in_progress, name, amt)
        }
        "REVIEW" -> stringResource(if (amt >= 0) R.string.gl_act_ev_review_good else R.string.gl_act_ev_review_bad, name)
        "RECOMMEND" -> stringResource(R.string.gl_act_ev_recommended, name)
        "APPLICATION" -> stringResource(R.string.gl_act_ev_applied, name, e.detail ?: stringResource(R.string.gl_act_a_job))
        "FOLLOW_REQUEST" -> stringResource(R.string.gl_act_ev_follow, name)
        "DOCUMENT" -> stringResource(when (e.detail) { "VERIFIED" -> R.string.gl_act_ev_doc_checked; "REJECTED" -> R.string.gl_act_ev_doc_rejected; else -> R.string.gl_act_ev_doc_expired }, name)
        else -> name
    }
}

private fun icon(t: ActivityTodo.Target): ImageVector = when (t) {
    ActivityTodo.Target.ORDERS -> Icons.Outlined.ShoppingBag; ActivityTodo.Target.JOBS -> Icons.Outlined.Badge
    ActivityTodo.Target.PAGE -> Icons.Outlined.PersonAdd; ActivityTodo.Target.DOCS -> Icons.Outlined.Description
}
private fun icon(e: ActivityEvent): ImageVector = when (e.kind) {
    "ORDER" -> Icons.Outlined.ShoppingBag; "REVIEW" -> if ((e.amount ?: 0) >= 0) Icons.Outlined.ThumbUp else Icons.Outlined.ThumbDown
    "RECOMMEND" -> Icons.Outlined.StarOutline; "APPLICATION" -> Icons.Outlined.Badge; "FOLLOW_REQUEST" -> Icons.Outlined.PersonAdd; "DOCUMENT" -> Icons.Outlined.Description
    else -> Icons.Outlined.Circle
}
private fun route(t: ActivityTodo): String = when (t.target) {
    ActivityTodo.Target.ORDERS -> Routes.vendorOrders(t.listingId); ActivityTodo.Target.JOBS -> Routes.listingJobs(t.listingId)
    ActivityTodo.Target.DOCS -> Routes.listingDocs(t.listingId); ActivityTodo.Target.PAGE -> Routes.studioListing(t.listingId)
}
private fun route(e: ActivityEvent): String = when (e.kind) {
    "ORDER" -> Routes.vendorOrders(e.listingId)
    "APPLICATION" -> e.ref?.let { Routes.job(it) } ?: Routes.listingJobs(e.listingId)
    "DOCUMENT" -> Routes.listingDocs(e.listingId)
    "REVIEW" -> Routes.listing(e.listingId)
    else -> Routes.studioListing(e.listingId)
}
