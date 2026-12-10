package com.bucks.app.ui.screens.pro

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.bucks.app.R
import com.bucks.app.data.ProBackend
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.components.*

/**
 * Becoming a Bucks Pro (QA BUG-054), reached from the Bucks Pro menu until I run a page or a vehicle. Three steps, each ticked once
 * done: my Pro profile, how I'll earn (a skill page, a business page or driving), and the Pro licence that starts with my first page
 * or vehicle. It never shows a price (Google Play payments policy); the licence's own terms reach the provider by SMS.
 */
@Composable
fun ProOnboardingScreen(vm: BucksViewModel, onBack: () -> Unit, onProProfile: () -> Unit, onOfferSkill: () -> Unit, onOpenBusiness: () -> Unit, onDrive: () -> Unit, onBucksId: () -> Unit) {
    val me = vm.social.me; val m = vm.myListings
    // Step 1 counts as done once the Pro profile has a headline, a summary or any experience, education or skill.
    var profileDone by remember { mutableStateOf(false) }
    LaunchedEffect(me?.id) {
        val id = me?.id ?: return@LaunchedEffect
        m.refresh()
        profileDone = runCatching { ProBackend.load(id, true) }.getOrNull()?.let { b ->
            b.profile?.headline?.isNotBlank() == true || b.profile?.summary?.isNotBlank() == true || b.experience.isNotEmpty() || b.education.isNotEmpty() || b.skills.isNotEmpty()
        } ?: false
    }
    val earning = m.listings.isNotEmpty() || vm.cloudVehicle != null
    ContentColumn(Modifier.fillMaxHeight()) {
        BucksTopBar(stringResource(R.string.pro_onb_title), onBack = onBack)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            Text(stringResource(R.string.pro_onb_head), style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.SemiBold), modifier = Modifier.padding(top = 4.dp).semantics { heading() })
            Muted(stringResource(R.string.pro_onb_sub), Modifier.padding(top = 6.dp, bottom = 18.dp))

            Step(1, stringResource(R.string.pro_onb_s1), stringResource(R.string.pro_onb_s1_sub), done = profileDone)
            Option(Icons.Rounded.Badge, stringResource(if (profileDone) R.string.pro_onb_s1_edit else R.string.pro_onb_s1_cta), null, onProProfile)

            Step(2, stringResource(R.string.pro_onb_s2), stringResource(R.string.pro_onb_s2_sub), done = earning, modifier = Modifier.padding(top = 20.dp))
            Option(Icons.Rounded.Handyman, stringResource(R.string.pro_onb_skill), stringResource(R.string.pro_onb_skill_sub), onOfferSkill)
            Option(Icons.Rounded.Storefront, stringResource(R.string.pro_onb_business), stringResource(R.string.pro_onb_business_sub), onOpenBusiness)
            Option(Icons.Rounded.LocalTaxi, stringResource(R.string.pro_onb_drive), stringResource(R.string.pro_onb_drive_sub), onDrive)

            Step(3, stringResource(R.string.pro_onb_s3), stringResource(R.string.pro_onb_s3_sub), done = false, modifier = Modifier.padding(top = 20.dp))
            Option(Icons.Rounded.QrCode2, stringResource(R.string.pro_onb_s3_cta), null, onBucksId)
        }
    }
}

@Composable
private fun Step(n: Int, title: String, sub: String, done: Boolean, modifier: Modifier = Modifier) {
    Row(modifier.padding(bottom = 8.dp), verticalAlignment = Alignment.Top) {
        Box(Modifier.size(28.dp).clip(CircleShape).background(if (done) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
            if (done) Icon(Icons.Rounded.Check, stringResource(R.string.pro_onb_done), Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onPrimary)
            else Text("$n", style = MaterialTheme.typography.labelLarge)
        }
        Column(Modifier.padding(start = 12.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            Muted(sub, Modifier.padding(top = 2.dp))
        }
    }
}

@Composable
private fun Option(icon: ImageVector, title: String, sub: String?, onClick: () -> Unit) {
    Row(Modifier.padding(start = 40.dp, top = 6.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer).clickable(onClick = onClick).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurface)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall)
            sub?.let { Muted(it) }
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
