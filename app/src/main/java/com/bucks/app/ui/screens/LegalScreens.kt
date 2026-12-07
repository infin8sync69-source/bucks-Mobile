package com.bucks.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.Legal
import com.bucks.app.ui.components.*

/**
 * Shown over the app until the signed-in person agrees to the current privacy policy and terms (consent.sql). The DPDP Act wants a
 * clear yes to a plain notice: what we collect and why, in short, with the full texts one tap away.
 */
@Composable
fun ConsentScreen(vm: BucksViewModel, version: Int, onSignOut: () -> Unit) {
    val ctx = LocalContext.current
    var ok by remember { mutableStateOf(false) }
    ContentColumn(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = Gutter).padding(top = 40.dp, bottom = 16.dp)) {
            Text(if (version > 1) "We've updated our terms" else "Before you start", style = MaterialTheme.typography.headlineSmall)
            Muted("How Bucks uses your data, in short:", Modifier.padding(top = 8.dp, bottom = 8.dp))
            CONSENT_POINTS.forEach { Row(Modifier.padding(vertical = 4.dp)) { Text("•  "); Text(it, style = MaterialTheme.typography.bodyMedium) } }
            Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SmallButton("Privacy policy", tonal = true) { Legal.open(ctx, Legal.privacy) }
                SmallButton("Terms of use", tonal = true) { Legal.open(ctx, Legal.terms) }
            }
            Muted("You can delete your account and its data at any time in Settings. Questions or complaints: our Grievance Officer, listed in the privacy policy.", Modifier.padding(top = 12.dp))
        }
        Column(Modifier.padding(horizontal = Gutter).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth().clickable { ok = !ok }.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Checkbox(ok, { ok = it }); Text("I'm 18 or older, and I agree to the Terms of use and the Privacy policy.", Modifier.padding(start = 4.dp), style = MaterialTheme.typography.bodyMedium)
            }
            PrimaryButton(if (vm.legal.accepting) "Saving…" else "I agree", Modifier.fillMaxWidth().padding(top = 8.dp), enabled = ok && !vm.legal.accepting) { vm.legal.accept() }
            TextButton(onSignOut, Modifier.align(Alignment.CenterHorizontally)) { Text("Not now, sign out") }
        }
    }
}

/** Same sentences on iOS (ConsentScreen.swift). Keep them in step with web/privacy.html. */
val CONSENT_POINTS = listOf(
    "Your mobile number signs you in. People you ride with or buy from see it for that trip or order.",
    "Your location finds rides, shops and services near you. If you drive, it is shared while you are online, also in the background.",
    "Your name, photo and area are on your profile. Your posts, Moments and messages reach the people your settings allow.",
    "Payments go directly between people by UPI or cash. Bucks never sees your bank details.",
    "We don't show ads or sell your data.",
)

/** "By continuing you agree to…" with both links, for the sign-in screen. */
@Composable
fun LegalLinks(modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Muted("By continuing you agree to the Bucks", align = TextAlign.Center)
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton({ Legal.open(ctx, Legal.terms) }) { Text("Terms of use") }
            Muted("and")
            TextButton({ Legal.open(ctx, Legal.privacy) }) { Text("Privacy policy") }
        }
    }
}
