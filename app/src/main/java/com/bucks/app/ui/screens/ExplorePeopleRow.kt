package com.bucks.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.ExplorePeople
import com.bucks.app.data.PersonSuggestion
import com.bucks.app.data.Prefs
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.Avatar
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.initials
import com.bucks.app.ui.components.opensProfile

/** The people Explore › All may show right now (see [ExplorePeople]); empty means no row. */
@Composable
internal fun rememberExplorePeople(vm: BucksViewModel): Pair<List<PersonSuggestion>, (String) -> Unit> {
    val social = vm.social; val me = social.me?.id
    var dismissed by remember(me) { mutableStateOf(me?.let { Prefs.dismissedPeople(it) }.orEmpty()) }
    val band = if (vm.safety.state == null) "UNKNOWN" else vm.safety.band
    val people = ExplorePeople.pick(social.suggestions, band, social.synced.map { it.id }.toSet(), dismissed)
    return people to { id -> if (me != null) { Prefs.dismissPerson(me, id); dismissed = dismissed + id } }
}

/**
 * "People you may know" inside Explore › All (PEOPLE_DISCOVERY_AUDIT B2, QA BUG-086): a row of cards above the posts with photo, name,
 * "N mutual" (or nothing: suggest_people has no radius, so it never claims someone lives near you), Sync, and Not now. Same as iOS.
 */
@Composable
internal fun ExplorePeopleRow(vm: BucksViewModel, people: List<PersonSuggestion>, onNotNow: (String) -> Unit) {
    val social = vm.social
    val sent = remember { mutableStateMapOf<String, Boolean>() }
    val ink = MaterialTheme.colorScheme.onSurface
    Column(Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
        Text(stringResource(R.string.gl_people_may_know), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.ExtraBold),
            modifier = Modifier.padding(start = Gutter, end = Gutter, top = 6.dp, bottom = 8.dp).semantics { heading() })
        LazyRow(contentPadding = PaddingValues(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            items(people, key = { "pymk-" + it.id }) { p ->
                val state = when { social.synced.any { it.id == p.id } -> "SYNCED"; social.incoming.any { it.id == p.id } -> "INCOMING"; sent[p.id] == true -> "SENT"; else -> "NONE" }
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer, modifier = Modifier.width(156.dp)) {
                    Box {
                        Column(Modifier.fillMaxWidth().padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Column(Modifier.fillMaxWidth().opensProfile(p.id, p.name), horizontalAlignment = Alignment.CenterHorizontally) {
                                Avatar(initials(p.name), size = 64, photoUrl = social.photoOf(p.id))
                                Text(p.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp))
                                Text(if (p.mutual > 0) pluralStringResource(R.plurals.g7_id_mutual, p.mutual, p.mutual) else " ", style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                            }
                            Spacer(Modifier.height(10.dp))
                            val filled = state == "NONE" || state == "INCOMING"
                            Box(Modifier.fillMaxWidth().heightIn(min = 40.dp).clip(CircleShape).background(if (filled) ink else MaterialTheme.colorScheme.surfaceContainerHigh)
                                .clickable(enabled = filled, role = Role.Button) { if (state == "INCOMING") social.acceptSync(p.id) else { sent[p.id] = true; social.syncWith(p.id, p.name) } },
                                contentAlignment = Alignment.Center) {
                                Text(stringResource(when (state) { "SYNCED" -> R.string.gl_synced; "SENT" -> R.string.gl_requested; "INCOMING" -> R.string.gl_accept; else -> R.string.gl_sync }),
                                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.ExtraBold), color = if (filled) MaterialTheme.colorScheme.surface else ink, maxLines = 1)
                            }
                        }
                        IconButton({ onNotNow(p.id) }, Modifier.align(Alignment.TopEnd)) {
                            Icon(Icons.Rounded.Close, stringResource(R.string.gl_people_not_now_cd, p.name), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
    }
}
