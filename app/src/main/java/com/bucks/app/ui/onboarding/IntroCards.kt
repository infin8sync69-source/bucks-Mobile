package com.bucks.app.ui.onboarding

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Storefront
import androidx.compose.material.icons.rounded.ThumbUp
import androidx.compose.material.icons.rounded.TravelExplore
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.Prefs
import com.bucks.app.ui.components.BucksWordmark
import com.bucks.app.ui.components.Gutter
import com.bucks.app.ui.components.PrimaryButton
import kotlinx.coroutines.launch

private data class IntroCard(val icon: ImageVector, val title: Int, val body: Int)

private val CARDS = listOf(
    IntroCard(Icons.Rounded.TravelExplore, R.string.fr_intro_1_title, R.string.fr_intro_1_body),
    IntroCard(Icons.Rounded.ThumbUp, R.string.fr_intro_2_title, R.string.fr_intro_2_body),
    IntroCard(Icons.Rounded.Storefront, R.string.fr_intro_3_title, R.string.fr_intro_3_body),
)

/**
 * What Bucks is, in three cards, once, between Language and Phone (pilot feedback 1). Skip on every card; Next, then Get started.
 * Either way the cards never show again on this phone. iOS: Screens/Auth/IntroCards.swift.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun IntroCardsScreen(onDone: () -> Unit) {
    val pager = rememberPagerState { CARDS.size }
    val scope = rememberCoroutineScope()
    fun finish() { Prefs.introCardsSeen = true; onDone() }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 4.dp).heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
            BucksWordmark(height = 22.dp, contentDescription = null)
            Spacer(Modifier.weight(1f))
            TextButton(::finish) { Text(stringResource(R.string.fr_skip)) }
        }
        HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth()) { i ->
            val c = CARDS[i]
            val label = stringResource(R.string.fr_intro_page, i + 1, CARDS.size)
            Column(Modifier.fillMaxSize().padding(horizontal = Gutter).semantics { contentDescription = label },
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Box(Modifier.size(132.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
                    Icon(c.icon, null, Modifier.size(60.dp), tint = MaterialTheme.colorScheme.onSurface)
                }
                Text(stringResource(c.title), style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.SemiBold), textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 32.dp))
                Text(stringResource(c.body), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 10.dp))
            }
        }
        Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalArrangement = Arrangement.Center) {
            repeat(CARDS.size) { i ->
                val on = i == pager.currentPage
                Box(Modifier.padding(horizontal = 4.dp).size(width = if (on) 20.dp else 8.dp, height = 8.dp).clip(CircleShape)
                    .background(if (on) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outlineVariant))
            }
        }
        Column(Modifier.padding(horizontal = Gutter, vertical = 16.dp)) {
            val last = pager.currentPage == CARDS.lastIndex
            PrimaryButton(stringResource(if (last) R.string.fr_get_started else R.string.fr_next)) {
                if (last) finish() else scope.launch { pager.animateScrollToPage(pager.currentPage + 1) }
            }
        }
    }
}
