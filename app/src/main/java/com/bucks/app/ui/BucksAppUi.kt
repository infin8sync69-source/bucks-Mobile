package com.bucks.app.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.bucks.app.data.fetchCall
import com.bucks.app.data.fetchCallRoom
import com.bucks.app.data.liveIncomingCalls
import com.bucks.app.data.pendingIncomingCall
import com.bucks.app.data.pendingShopOrders
import com.bucks.app.ui.components.*
import com.bucks.app.ui.nav.Routes
import com.bucks.app.ui.screens.*
import com.bucks.app.ui.screens.commerce.*
import com.bucks.app.ui.screens.discover.CloudSearchScreen
import com.bucks.app.ui.screens.discover.ListingProfileScreen
import com.bucks.app.ui.screens.dispatch.DeliveryTrackScreen
import com.bucks.app.ui.screens.dispatch.PaymentQrScreen
import com.bucks.app.ui.screens.jobs.*
import com.bucks.app.ui.screens.manage.*
import com.bucks.app.ui.theme.BucksTheme
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import android.Manifest
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.automirrored.rounded.HelpOutline
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextOverflow
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.bucks.app.R
import androidx.compose.ui.res.stringResource
import com.bucks.app.data.DriverRideStatus
import com.bucks.app.data.Here
import com.bucks.app.data.Prefs
import com.bucks.app.data.RingAlert
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority

private val RIDE_STAGES = setOf(Routes.SEARCHING, Routes.DRIVER_FOUND, Routes.IN_RIDE, Routes.PAY, Routes.RATE_RIDE)
private val TAB_ROUTES = mapOf(BottomTab.HOME to Routes.HOME, BottomTab.FEED to Routes.FEED, BottomTab.SERVICES to Routes.SERVICES, BottomTab.RECOMMENDED to Routes.RECOMMENDED, BottomTab.ACCOUNT to "account")

@Composable
fun BucksAppUi(vm: BucksViewModel, startRoute: String? = null, startAutoAnswer: Boolean = false, onStartRouteHandled: () -> Unit = {}) {
    val sysDark = isSystemInDarkTheme()
    val dark = when (Prefs.theme) { Prefs.Theme.LIGHT -> false; Prefs.Theme.DARK -> true; else -> sysDark }
    BucksTheme(dark = dark, textScale = Prefs.textSize.scale, accent = Prefs.accent) {
        val startDest = remember { when { vm.isLoggedIn -> Routes.HOME; !Prefs.languageChosen && com.bucks.app.data.AppLanguages.all.size > 1 -> Routes.LANGUAGE; !Prefs.introCardsSeen -> Routes.INTRO; else -> Routes.LOGIN } }
        val nav = rememberNavController(); val snack = remember { SnackbarHostState() }; val scope = rememberCoroutineScope()
        val s by vm.state.collectAsState()
        // Report (posts, comments, Moments, messages, people) and open someone's profile, from any screen that offers it.
        var reporting by remember { mutableStateOf<com.bucks.app.ui.social.ReportTarget?>(null) }
        // Share a post, page, product or job (social wave 1): one drawer for the whole app.
        var sharing by remember { mutableStateOf<com.bucks.app.ui.social.ShareTarget?>(null) }; val shareCtx = androidx.compose.ui.platform.LocalContext.current
        val share: (com.bucks.app.ui.social.ShareTarget) -> Unit = { t -> com.bucks.app.ui.social.openShare(vm, shareCtx, t) { sharing = it } }
        val openPerson: (String) -> Unit = { id -> if (id == vm.social.me?.id) nav.navigate("account") { popUpTo(Routes.HOME); launchSingleTop = true } else nav.navigate(Routes.person(id)) }
        val openListing: (String) -> Unit = { id -> nav.navigate(Routes.listing(id)) }
        CompositionLocalProvider(LocalCartAction provides (if (vm.social.enabled) CartAction(vm.commerce.count) { nav.navigate(Routes.CLOUD_CART) { launchSingleTop = true } } else null),
            LocalNotifAction provides (if (vm.social.enabled) NotifAction(vm.social.notesUnread) { nav.navigate(Routes.NOTIFICATIONS) { launchSingleTop = true } } else null),
            com.bucks.app.ui.social.LocalReporter provides { t -> reporting = t },
            com.bucks.app.ui.social.LocalOpenPerson provides openPerson,
            com.bucks.app.ui.social.LocalOpenListing provides openListing,
            com.bucks.app.ui.social.LocalShare provides share) {
        val width = windowWidth()
        // Cold start for someone already signed in: the purple system splash hands over to the wordmark intro, which fades up
        // into Home. Skipped when a notification tap opened the app (get them to the screen straight away) and after a rotation.
        // Permission prompts wait until it has finished.
        var showIntro by rememberSaveable { mutableStateOf(vm.isLoggedIn && startRoute == null) }
        val toast: (String) -> Unit = { msg -> scope.launch { snack.currentSnackbarData?.dismiss(); snack.showSnackbar(msg, duration = SnackbarDuration.Short) } }
        LaunchedEffect(Unit) { vm.toasts.collect { toast(it) } }
        // Real position for the customer side: one fix on start and whenever the app returns to the foreground.
        val ctx = LocalContext.current
        fun fetchLocation() { if (ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED && ContextCompat.checkSelfPermission(ctx, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) return; runCatching { LocationServices.getFusedLocationProviderClient(ctx).getCurrentLocation(Priority.PRIORITY_BALANCED_POWER_ACCURACY, null).addOnSuccessListener { l -> if (l != null) Here.fixOf(l).let { vm.onLocation(it.at, it.mocked) } } } }
        fun hasLocation() = Here.hasPermission(ctx)
        // A system permission prompt is open (location or notifications): the Home tour waits for it to close.
        var systemAsking by remember { mutableStateOf(false) }
        val notifPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { systemAsking = false }
        // Asked twice and still refused, Android stops showing the prompt: the only way left is the app's own settings page.
        val locPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { g -> systemAsking = false; if (g.values.any { it }) fetchLocation() else { vm.onLocationDenied()
            val a = ctx.findActivity(); if (a != null && !androidx.core.app.ActivityCompat.shouldShowRequestPermissionRationale(a, Manifest.permission.ACCESS_FINE_LOCATION)) { toast(com.bucks.app.data.Str.get(R.string.g3_loc_blocked)); runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", ctx.packageName, null))) } } } }
        // Play policy: explain what location is used for before the system prompt appears.
        var locDisclosure by rememberSaveable { mutableStateOf(false) }
        // The explainer itself is one of the launch prompts (FirstRun.kt): it comes back at most every 3 days, never on top of another prompt.
        LaunchedEffect(s.user != null, showIntro) { if (s.user != null && !showIntro && hasLocation()) fetchLocation() }
        // Going online as a driver: make sure requests can reach a phone that is locked or in another app (notifications allowed, no battery restriction).
        var reachSheet by remember { mutableStateOf(false) }
        fun notifOk() = Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        fun batteryOk() = (ctx.getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager).isIgnoringBatteryOptimizations(ctx.packageName)
        LaunchedEffect(s.vehicleOnline) { if (s.vehicleOnline && (!notifOk() || !batteryOk())) reachSheet = true }
        if (reachSheet) AlertDialog(onDismissRequest = { reachSheet = false },
            title = { Text(stringResource(R.string.g3_reach_title)) },
            text = { Text(stringResource(R.string.g3_reach_body) + "\n\n" +
                stringResource(if (notifOk()) R.string.g3_reach_notifs_on else R.string.g3_reach_notifs_off) + "\n" + stringResource(if (batteryOk()) R.string.g3_reach_battery_ok else R.string.g3_reach_battery_restricted)) },
            confirmButton = { TextButton({ reachSheet = false
                if (!notifOk()) { if (Build.VERSION.SDK_INT >= 33) notifPermission.launch(Manifest.permission.POST_NOTIFICATIONS) else ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, ctx.packageName)) }
                // Play builds don't declare REQUEST_IGNORE_BATTERY_OPTIMIZATIONS (release manifest), so they go straight to the settings list.
                else if (!batteryOk()) runCatching { check(ctx.checkSelfPermission(Manifest.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED)
                        ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, android.net.Uri.parse("package:${ctx.packageName}"))) }
                    .onFailure { runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) } } }) { Text(stringResource(R.string.g3_fix_now)) } },
            dismissButton = { TextButton({ reachSheet = false }) { Text(stringResource(R.string.g3_later)) } })
        // Back in the foreground: where the phone is now, not where it was when Bucks was last opened.
        LifecycleEventEffect(Lifecycle.Event.ON_START) { if (s.user != null && !showIntro && hasLocation()) fetchLocation() }
        // "Turn on location" from a booking screen: ask for the permission, open the phone's location switch, or look again.
        val enableLocation: () -> Unit = { when { !hasLocation() -> locDisclosure = true; !Here.switchedOn(ctx) -> runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS)) }; else -> fetchLocation() } }
        if (locDisclosure) AlertDialog(onDismissRequest = { locDisclosure = false; vm.onLocationDenied() },
            title = { Text(stringResource(R.string.g3_loc_disclosure_title)) },
            text = { Text(stringResource(R.string.g3_loc_disclosure_body)) },
            confirmButton = { TextButton({ locDisclosure = false; systemAsking = true; locPermission.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)) }) { Text(stringResource(R.string.g3_continue)) } },
            dismissButton = { TextButton({ locDisclosure = false; vm.onLocationDenied() }) { Text(stringResource(R.string.g3_not_now)) } })
        // Updated Terms: everyone signed in accepts the current version before carrying on (the server says which one; Legal.TERMS_VERSION is what onboarding records).
        vm.social.termsNeeded?.let { v ->
            var agreed by remember(v) { mutableStateOf(false) }
            AlertDialog(onDismissRequest = {}, properties = androidx.compose.ui.window.DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false),
                title = { Text(stringResource(R.string.onb_terms_updated_title)) },
                text = {
                    Column {
                        Text(stringResource(R.string.onb_terms_updated_body))
                        Row(Modifier.padding(top = 8.dp)) {
                            TextButton({ com.bucks.app.ui.social.Legal.open(ctx, com.bucks.app.ui.social.Legal.TERMS) }) { Text(stringResource(R.string.onb_terms)) }
                            TextButton({ com.bucks.app.ui.social.Legal.open(ctx, com.bucks.app.ui.social.Legal.PRIVACY) }) { Text(stringResource(R.string.onb_privacy)) }
                        }
                        Row(Modifier.fillMaxWidth().toggleable(agreed, role = androidx.compose.ui.semantics.Role.Checkbox) { agreed = it }.padding(vertical = 6.dp), verticalAlignment = Alignment.Top) {
                            Checkbox(agreed, null, Modifier.padding(end = 10.dp))
                            Text(stringResource(R.string.onb_agree_terms), modifier = Modifier.padding(top = 2.dp))
                        }
                    }
                },
                confirmButton = { TextButton({ vm.social.acceptTerms() }, enabled = agreed) { Text(stringResource(R.string.onb_continue)) } })
        }
        // Foreground location service runs whenever a vehicle is online, whichever screen is showing. Without permission it can't start (Android 14 would crash), so go back offline.
        LaunchedEffect(s.vehicleOnline) { when { !s.vehicleOnline -> com.bucks.app.data.DriverLocationService.stop(ctx); hasLocation() -> com.bucks.app.data.DriverLocationService.start(ctx); else -> { vm.setOnline(false); toast(com.bucks.app.data.Str.get(R.string.g3_loc_needed_online)); locDisclosure = true } } }
        // A request can only ring a driver outside the app through a notification: when those are blocked, say so as they go online (never blocks going online).
        var notifHelp by remember { mutableStateOf<RingAlert.Problem?>(null) }
        LaunchedEffect(s.vehicleOnline) { if (s.vehicleOnline) notifHelp = RingAlert.problem(ctx) }
        notifHelp?.let { p -> AlertDialog(onDismissRequest = { notifHelp = null }, title = { Text(stringResource(R.string.g3_notifs_title)) },
            text = { Text(stringResource(R.string.g3_notifs_body, p.message)) },
            confirmButton = { TextButton({ notifHelp = null; runCatching { ctx.startActivity(RingAlert.settingsIntent(ctx, p)) } }) { Text(stringResource(R.string.g3_open_settings)) } },
            dismissButton = { TextButton({ notifHelp = null }) { Text(stringResource(R.string.g3_not_now)) } }) }
        // Notifications: not on the first visit (people should see the app first); from the second launch on, once.
        // Sooner when there is a reason to: I just asked someone to sync, or something is already waiting for me (a sync request, an invite).
        val alertsDue = Prefs.launches >= 2 || vm.social.wantsAlerts || vm.social.notesUnread > 0 || vm.social.incoming.isNotEmpty()
        LaunchedEffect(Unit) { vm.nav.collect { route -> when {
            route == Routes.HOME || route == Routes.FEED || route == Routes.ACTIVITY -> nav.navigate(route) { popUpTo(Routes.HOME) { inclusive = route == Routes.HOME } }
            route in RIDE_STAGES -> nav.navigate(route) { popUpTo(Routes.HOME); launchSingleTop = true }
            route.startsWith("order/") -> nav.navigate(route) { popUpTo(Routes.CART) { inclusive = true } }
            else -> nav.navigate(route) } } }
        // A tapped notification asked for a screen: open it once the person is signed in, then forget it (Push.safeRoute already vetted it).
        LaunchedEffect(startRoute, startAutoAnswer, s.user != null, vm.social.me?.id) { val r = startRoute ?: return@LaunchedEffect; if (s.user == null) return@LaunchedEffect
            if (r.startsWith("room/")) {
                if (vm.social.me == null) return@LaunchedEffect
                val rid = r.removePrefix("room/").trim()
                com.bucks.app.data.Push.cancelRoomCall(ctx, rid)
                val rm = com.bucks.app.data.Backend.fetchCallRoom(rid)
                if (rm != null && rm.status != "ENDED" && com.bucks.app.ui.calls.CallController.active == null) {
                    val synth = com.bucks.app.data.CallRow(
                        id = rm.sourceCallId ?: rm.id,
                        conversationId = rm.conversationId.orEmpty(),
                        callerId = rm.hostId,
                        calleeId = vm.social.me?.id.orEmpty(),
                        kind = rm.kind,
                        roomName = rm.roomName,
                        status = "RINGING"
                    )
                    com.bucks.app.ui.calls.CallController.active =
                        com.bucks.app.ui.calls.ActiveCall(
                            row = synth,
                            peerName = rm.title.ifBlank { "Group call" },
                            incoming = true,
                            autoAnswer = startAutoAnswer,
                            roomId = rm.id
                        )
                }
                onStartRouteHandled()
                return@LaunchedEffect
            }
            if (r.startsWith("call/")) {
                if (vm.social.me == null) return@LaunchedEffect
                val cid = r.removePrefix("call/").trim()
                com.bucks.app.data.Push.cancelCall(ctx, cid)
                val row = com.bucks.app.data.Backend.fetchCall(cid)
                if (row != null) {
                    if (row.status == "RINGING" && row.calleeId == vm.social.me?.id && com.bucks.app.ui.calls.CallController.active == null) {
                        vm.social.namesFor(listOf(row.callerId))
                        com.bucks.app.ui.calls.CallController.active =
                            com.bucks.app.ui.calls.ActiveCall(row, peerName = vm.social.nameOf(row.callerId), incoming = true, autoAnswer = startAutoAnswer)
                    } else {
                        runCatching { nav.navigate("chat/${row.conversationId}") { launchSingleTop = true } }
                    }
                }
                onStartRouteHandled()
                return@LaunchedEffect
            }
            val target = resolveSafeRoute(r)
            runCatching { nav.navigate(target) { launchSingleTop = true; if (target == Routes.HOME) popUpTo(Routes.HOME) } }; onStartRouteHandled() }
        val backEntry by nav.currentBackStackEntryAsState(); val current = backEntry?.destination?.route ?: Routes.SPLASH
        // The band only drives adult-only analytics now: onboarding records "I'm 18 or older" (confirm_adult) instead of a date of birth.
        val safety = vm.safety
        // Where I'm based comes from location on Home (onboarding no longer asks): the first fix names my area and sets my home point.
        // Only when the account has no area yet, on this phone AND on the server: a fresh install starts with a blank local area, and
        // used to overwrite the real one (QA BUG-022). The name is the neighbourhood or town, never the street address the map's label
        // can be (BUG-033: the Safety centre promises the exact location stays private).
        val serverMe = vm.social.me
        LaunchedEffect(s.me != null, s.user?.area, serverMe?.id, serverMe?.area) { val u = s.user ?: return@LaunchedEffect; val at = s.me ?: return@LaunchedEffect
            if (u.area.isNotBlank()) return@LaunchedEffect
            if (com.bucks.app.data.Backend.enabled && (serverMe == null || serverMe.area.isNotBlank())) return@LaunchedEffect
            val a = com.bucks.app.data.MapServices.areaName(at) ?: return@LaunchedEffect
            vm.setHomeArea(a.take(60), at) }
        LaunchedEffect(vm.social.me?.id) { if (vm.social.me != null) safety.refresh() }
        // Glass is always enabled across all installs (no remote legacy UI fallback).
        var updateNeeded by remember { mutableStateOf<String?>(null) }
        var updateDismissed by remember { mutableStateOf(false) }
        // A newer version on the Play Store (Play installs only); test builds have their own one-tap updater (UpdatePrompt).
        var storeUpdate by remember { mutableStateOf(false) }
        var updateSettled by remember { mutableStateOf(false) }
        LaunchedEffect(vm.social.me?.id) {
            if (com.bucks.app.data.Backend.enabled && vm.social.me != null) {
                updateNeeded = com.bucks.app.data.VersionGate.checkUpdateNeeded()
            }
        }
        LaunchedEffect(showIntro) {
            if (showIntro) return@LaunchedEffect
            storeUpdate = com.bucks.app.data.StoreUpdate.available(ctx)
            kotlinx.coroutines.delay(300)
            kotlinx.coroutines.withTimeoutOrNull(3_000) { androidx.compose.runtime.snapshotFlow { vm.updates.checking }.first { checking -> !checking } }
            updateSettled = true
        }
        // This launch's one prompt (FirstRun.kt): once the update check has answered, the first of update, location, notifications that is
        // due. Nothing due leaves Home free for the nudge. A reason to ask for notifications that turns up later (I just asked someone to
        // sync) still may, when nothing else has shown yet.
        fun notifDue() = alertsDue && Build.VERSION.SDK_INT >= 33 && !Prefs.notifAskedOnLaunch && ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        fun askNotifications() { Prefs.notifAskedOnLaunch = true; systemAsking = true; notifPermission.launch(Manifest.permission.POST_NOTIFICATIONS) }
        LaunchedEffect(s.user != null, showIntro, updateSettled) {
            if (s.user == null || showIntro || !updateSettled || com.bucks.app.data.LaunchPrompt.current != null) return@LaunchedEffect
            val now = System.currentTimeMillis()
            val pick = com.bucks.app.data.FirstRun.launchPick(update = updateNeeded != null || storeUpdate || vm.updates.showPrompt,
                location = !hasLocation() && com.bucks.app.data.FirstRun.locationDue(Prefs.locationAskedAt, now), notifications = notifDue())
            com.bucks.app.data.LaunchPrompt.current = pick
            when (pick) {
                com.bucks.app.data.FirstRun.Prompt.LOCATION -> { Prefs.locationAskedAt = now; locDisclosure = true }
                com.bucks.app.data.FirstRun.Prompt.NOTIFICATIONS -> askNotifications()
                else -> {}
            }
        }
        LaunchedEffect(alertsDue) {
            if (com.bucks.app.data.LaunchPrompt.current == com.bucks.app.data.FirstRun.Prompt.NONE && com.bucks.app.data.LaunchPrompt.home == null && notifDue()) {
                com.bucks.app.data.LaunchPrompt.current = com.bucks.app.data.FirstRun.Prompt.NOTIFICATIONS; askNotifications()
            }
        }
        // Global foreground flag (shared by incoming call & pending order ring pollers).
        val appFg = com.bucks.app.data.AppLife.foreground.collectAsState().value
        var pendingShopOrders by remember { mutableStateOf<List<com.bucks.app.data.PendingShopOrder>>(emptyList()) }
        val snoozedOrderUntil = remember { mutableStateMapOf<String, Long>() }
        LaunchedEffect(vm.social.me?.id, appFg, vm.myListings.listings.size) {
            if (!com.bucks.app.data.Backend.enabled || vm.social.me == null || !appFg) { pendingShopOrders = emptyList(); return@LaunchedEffect }
            runCatching { com.bucks.app.data.Backend.pendingShopOrders() }.onSuccess { pendingShopOrders = it }
            if (vm.myListings.listings.isEmpty()) return@LaunchedEffect
            while (appFg) {
                kotlinx.coroutines.delay(6_000L)
                runCatching { com.bucks.app.data.Backend.pendingShopOrders() }.onSuccess { pendingShopOrders = it }
            }
        }
        LaunchedEffect(Unit) {
            com.bucks.app.data.Push.arrivals.collect { type ->
                if (type == "order_ring" || type == "orders") {
                    runCatching { com.bucks.app.data.Backend.pendingShopOrders() }.onSuccess { pendingShopOrders = it }
                }
            }
        }
        // Global Realtime listener for incoming 1:1 LiveKit voice/video calls (+ foreground poll fallback if Realtime drops).
        LaunchedEffect(vm.social.me?.id, appFg) {
            val myId = vm.social.me?.id ?: return@LaunchedEffect
            var delayMs = 5_000L
            while (appFg) {
                if (com.bucks.app.ui.calls.CallController.active == null) {
                    val pending = com.bucks.app.data.Backend.pendingIncomingCall(myId)
                    if (pending != null && pending.status == "RINGING" && com.bucks.app.ui.calls.CallController.active == null) {
                        delayMs = 5_000L
                        vm.social.namesFor(listOf(pending.callerId))
                        com.bucks.app.ui.calls.CallController.active =
                            com.bucks.app.ui.calls.ActiveCall(pending, peerName = vm.social.nameOf(pending.callerId), incoming = true)
                    } else {
                        delayMs = (delayMs + 5_000L).coerceAtMost(15_000L)
                    }
                } else {
                    delayMs = 5_000L
                }
                kotlinx.coroutines.delay(delayMs)
            }
        }
        DisposableEffect(vm.social.me?.id) {
            val myId = vm.social.me?.id
            if (myId == null) { onDispose {} } else {
                val (ch, flow) = com.bucks.app.data.Backend.liveIncomingCalls(myId)
                val job = scope.launch {
                    runCatching {
                        flow.collect { incoming ->
                            if (incoming.status == "RINGING" && com.bucks.app.ui.calls.CallController.active == null) {
                                vm.social.namesFor(listOf(incoming.callerId))
                                com.bucks.app.ui.calls.CallController.active =
                                    com.bucks.app.ui.calls.ActiveCall(incoming, peerName = vm.social.nameOf(incoming.callerId), incoming = true)
                            }
                        }
                    }
                }
                onDispose { job.cancel(); com.bucks.app.data.Backend.releaseChannel(ch) }
            }
        }
        // Switches for the backend Phase 1b / Phase 2 / global calls (all off until those functions are live), and the countries list.
        LaunchedEffect(vm.social.me?.id) {
            if (vm.social.me != null) {
                com.bucks.app.data.ProState.refresh()
                com.bucks.app.data.Features.refresh()
                if (com.bucks.app.data.Features.has(com.bucks.app.data.Features.COUNTRIES)) com.bucks.app.data.Global.refresh()
            } else {
                com.bucks.app.data.ProState.signedOut()
                com.bucks.app.data.Features.signedOut()
                com.bucks.app.data.Global.signedOut()
            }
        }
        // Analytics only for adults who haven't opted out; screen names are route patterns (no ids).
        LaunchedEffect(Prefs.shareUsage, safety.band) { safety.applyAnalytics() }
        LaunchedEffect(current) { com.bucks.app.data.Analytics.screen(current.substringBefore('/').substringBefore('?')) }
        // Accounts made before onboarding asked for a date of birth: the birthday screen once, then on as usual.
        LaunchedEffect(safety.state?.birthDateSet, current) {
            if (safety.state?.birthDateSet == false && s.user != null && current !in listOf(Routes.NAME, Routes.ABOUT, Routes.LANGUAGE, Routes.LOGIN, Routes.OTP, Routes.SPLASH, Routes.INTRO))
                nav.navigate(Routes.NAME) { popUpTo(0); launchSingleTop = true } }
        // Under 18 with no guardian consent yet: the guardian step, wherever they are (the server refuses their posts, messages and orders until then).
        LaunchedEffect(safety.pendingStep, current) {
            if (safety.pendingStep == Safety.STEP_GUARDIAN && s.user != null && current !in listOf(Routes.GUARDIAN, Routes.NAME, Routes.ABOUT, Routes.LANGUAGE, Routes.LOGIN, Routes.OTP, Routes.SPLASH, Routes.INTRO))
                nav.navigate(Routes.GUARDIAN) { popUpTo(0); launchSingleTop = true } }
        val currentTab = when { current.startsWith("feed") -> BottomTab.FEED; current.startsWith("services") || current == Routes.SEARCH || current.startsWith("provider/") || current.startsWith("l/") -> BottomTab.SERVICES; current.startsWith("recommended") -> BottomTab.RECOMMENDED; current.startsWith("account") -> BottomTab.ACCOUNT; else -> BottomTab.HOME }
        val loggedIn = s.user != null && current !in listOf(Routes.SPLASH, Routes.INTRO, Routes.LANGUAGE, Routes.LOGIN, Routes.OTP, Routes.NAME, Routes.ABOUT, Routes.GUARDIAN, Routes.SIGNUP_EMAIL, Routes.PROFILE) || (s.user != null && current == Routes.PROFILE)
        // A driver trip in progress is full-screen, like the design (no bottom navigation).
        val onTrip = s.driverRide != null && s.driverRide?.status != com.bucks.app.data.DriverRideStatus.RINGING && current == Routes.HOME
        val showBottomBar = !onTrip && width == Width.COMPACT && (current in listOf(Routes.HOME, Routes.FEED, Routes.SERVICES, Routes.RECOMMENDED, Routes.SEARCH) || current.startsWith("provider/") || current.startsWith("account"))
        val showRail = width != Width.COMPACT && loggedIn
        // The tab bar floats over Home's map; a full-screen layer there (Search) can hide it.
        val floatBar = true
        // The end of sign-up: the one-time sync suggestions (glass UI, cloud builds), else Home.
        fun afterSignUp() = if (vm.social.enabled && !com.bucks.app.data.Prefs.syncSuggestSeen) Routes.SYNC_SUGGEST else Routes.HOME
        val tabBarState = remember { TabBarState() }
        val focusMgr = androidx.compose.ui.platform.LocalFocusManager.current
        val kbCtrl = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
        val imeOpen = WindowInsets.ime.getBottom(androidx.compose.ui.platform.LocalDensity.current) > 0
        fun tab(t: BottomTab) { nav.navigate(TAB_ROUTES[t]!!) { popUpTo(Routes.HOME) { inclusive = t == BottomTab.HOME }; launchSingleTop = true } }
        // A request ringing for me (I'm online as a driver): play the driver tune and bring Home, where the accept card is, to the front.
        val ringing = s.driverRide?.status == com.bucks.app.data.DriverRideStatus.RINGING
        RideRingEffect(ringing)
        LaunchedEffect(ringing) { if (ringing && current != Routes.HOME) tab(BottomTab.HOME) }
        val openMenu: () -> Unit = { nav.navigate(Routes.YOU_HUB) { launchSingleTop = true } }
        val messages: () -> Unit = { nav.navigate(Routes.MESSAGES) }
        val chatWith: (String, String) -> Unit = { n, r -> nav.navigate(Routes.chat(vm.openChat(n, r))) }
        val call: (String, String) -> Unit = { n, p -> vm.startCall(n, p) }
        val home: () -> Unit = { nav.navigate(Routes.HOME) { popUpTo(Routes.HOME) { inclusive = true } } }
        val query: (String) -> Unit = { q -> vm.discover.useService(null); if (q == "jobs" && vm.social.enabled) nav.navigate(Routes.JOBS_NEAR) else { vm.setQuery(q); nav.navigate(Routes.SEARCH) } }
        val ride: () -> Unit = { vm.startRide(); nav.navigate(Routes.DESTINATION) }
        // Home's "Return": the screen for where the rider's unfinished trip is now.
        val returnToRide: () -> Unit = { s.ride?.status?.let { BucksViewModel.rideRoute(it) }?.let { r -> nav.navigate(r) { popUpTo(Routes.HOME); launchSingleTop = true } } }
        val logout: () -> Unit = { vm.logout(); nav.navigate(Routes.LOGIN) { popUpTo(0) } }
        var logoutAsk by remember { mutableStateOf(false) }
        if (logoutAsk) AlertDialog(onDismissRequest = { logoutAsk = false }, title = { Text(stringResource(R.string.g2_set_log_out_q)) }, text = { Text(stringResource(R.string.g2_set_log_out_body)) },
            confirmButton = { TextButton({ logoutAsk = false; logout() }) { Text(stringResource(R.string.g2_set_log_out)) } }, dismissButton = { TextButton({ logoutAsk = false }) { Text(stringResource(R.string.g2_cancel)) } })

        Box(Modifier.fillMaxSize()) {
            // The welcome screen is purple edge to edge, including behind the status and navigation bars.
            CompositionLocalProvider(LocalTabBar provides tabBarState, LocalViewerIsMinor provides vm.safety.isMinor) {
            Scaffold(containerColor = if (current == Routes.SPLASH) com.bucks.app.ui.theme.Purple else MaterialTheme.colorScheme.surface, snackbarHost = { SnackbarHost(snack) { d -> Snackbar(d, shape = MaterialTheme.shapes.medium, containerColor = MaterialTheme.colorScheme.inverseSurface, contentColor = MaterialTheme.colorScheme.inverseOnSurface, modifier = Modifier.padding(horizontal = 4.dp)) } }, bottomBar = { if (showBottomBar && !tabBarState.hidden && !imeOpen) FadedBottomBar(currentTab, fade = current != Routes.HOME) { tab(it) } }) { pad ->
                // On Home the tab bar floats over the map and its sheet (Android Home board): the content runs to the bottom edge and Home
                // leaves room through LocalTabBarInset. Every other tab keeps its content above the bar.
                val applied = if (floatBar) PaddingValues(top = pad.calculateTopPadding()) else pad
                CompositionLocalProvider(LocalTabBarInset provides (if (floatBar) pad.calculateBottomPadding() else 0.dp)) {
                Row(Modifier.padding(applied).consumeWindowInsets(applied).fillMaxSize()) {
                    if (showRail) BucksRail(currentTab) { tab(it) }
                    Column(Modifier.weight(1f).fillMaxHeight()) {
                        // The trip screen is Home; from any other screen a driver on a trip gets a way back to it (above the content, so no button is covered).
                        if (loggedIn && current != Routes.HOME && s.driverRide?.let { it.status != DriverRideStatus.RINGING } == true)
                            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp).clip(RoundedCornerShape(14.dp)).background(MaterialTheme.colorScheme.primary).clickable(onClickLabel = stringResource(R.string.g3_cd_return_trip)) { home() }.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.g3_trip_in_progress), Modifier.weight(1f), color = MaterialTheme.colorScheme.onPrimary, style = MaterialTheme.typography.titleSmall)
                                Text(stringResource(R.string.g3_return), color = MaterialTheme.colorScheme.onPrimary, style = MaterialTheme.typography.labelLarge) }
                        val ver = updateNeeded
                        if (loggedIn && (ver != null || storeUpdate) && !updateDismissed && com.bucks.app.data.LaunchPrompt.current == com.bucks.app.data.FirstRun.Prompt.UPDATE)
                            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.primaryContainer).padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.SystemUpdate, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer)
                                Text(if (ver != null) stringResource(R.string.fr_update_banner_version, ver) else stringResource(R.string.fr_update_banner), Modifier.weight(1f).padding(start = 10.dp), color = MaterialTheme.colorScheme.onPrimaryContainer, style = MaterialTheme.typography.bodySmall)
                                TextButton({ com.bucks.app.data.StoreUpdate.open(ctx) }) { Text(stringResource(R.string.fr_update), color = MaterialTheme.colorScheme.onPrimaryContainer) }
                                IconButton({ updateDismissed = true }, Modifier.size(36.dp)) { Icon(Icons.Rounded.Close, stringResource(R.string.fr_dismiss_update), Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer) }
                            }
                        // Every screen ends above the keyboard (nested imePadding() calls consume the inset so nothing double-pads).
                        Box(Modifier.weight(1f).fillMaxWidth().imePadding()) {
                        NavHost(nav, startDestination = startDest,
                            enterTransition = { fadeIn(tween(220)) + slideInVertically(tween(260, easing = FastOutSlowInEasing)) { it / 20 } }, exitTransition = { fadeOut(tween(140)) },
                            popEnterTransition = { fadeIn(tween(200)) }, popExitTransition = { fadeOut(tween(160)) + slideOutVertically(tween(220, easing = FastOutSlowInEasing)) { it / 20 } }) {
                            // Onboarding v2: Language → Phone → Code → Name → Home (ui/onboarding/OnboardingScreens.kt).
                            // The intro cards come once, between Language and Phone (FirstRun.kt).
                            val toPhone: () -> Unit = { if (nav.previousBackStackEntry != null) nav.popBackStack() else nav.navigate(if (Prefs.introCardsSeen) Routes.LOGIN else Routes.INTRO) { popUpTo(0) } }
                            composable(Routes.SPLASH) { com.bucks.app.ui.onboarding.LanguageScreen(onContinue = toPhone) }
                            composable(Routes.INTRO) { com.bucks.app.ui.onboarding.IntroCardsScreen(onDone = { nav.navigate(Routes.LOGIN) { popUpTo(0) } }) }
                            composable(Routes.LANGUAGE) { com.bucks.app.ui.onboarding.LanguageScreen(onContinue = toPhone, inSettings = s.user != null) }
                            composable(Routes.LOGIN) { com.bucks.app.ui.onboarding.PhoneScreen(vm, onSent = { nav.navigate(Routes.OTP) }, onLanguage = { nav.navigate(Routes.LANGUAGE) },
                                onUseEmail = if (vm.cloud) null else ({ nav.navigate(Routes.SIGNUP_EMAIL) })) }
                            composable(Routes.SIGNUP_EMAIL) { SignUpEmailScreen(vm, onBack = { nav.popBackStack() }, onCreated = { nav.navigate(Routes.NAME) }, onUseMobile = { nav.popBackStack() }) }
                            composable(Routes.OTP) { com.bucks.app.ui.onboarding.CodeScreen(vm, s.tempPhone, onEdit = { nav.popBackStack() }, onVerified = { scope.launch { val back = vm.restoreCloudAccount(); nav.navigate(if (back) Routes.HOME else Routes.NAME) { popUpTo(0) } } }) }
                            composable(Routes.NAME) { com.bucks.app.ui.onboarding.NameScreen(vm, // About you follows Name only for a brand-new adult account (an older account sent back for its birthday goes straight on; under 18 goes to the guardian step).
                                onDone = { band, created -> nav.navigate(if (band == "TEEN" || band == "CHILD") Routes.GUARDIAN else if (created) Routes.ABOUT else Routes.HOME) { popUpTo(0) } },
                                onBlocked = { vm.logout(); nav.navigate(Routes.LOGIN) { popUpTo(0) } }) }
                            composable(Routes.ABOUT) { com.bucks.app.ui.onboarding.AboutYouScreen(vm, onDone = { nav.navigate(afterSignUp()) { popUpTo(0) } }) }
                            composable(Routes.GUARDIAN) { com.bucks.app.ui.social.GuardianScreen(vm, onDone = { nav.navigate(afterSignUp()) { popUpTo(0) } }, onSignOut = logout) }
                            composable(Routes.PROFILE) { CreateProfileScreen(vm, onDone = { nav.navigate(Routes.HOME) { popUpTo(0) } }, showToast = toast) }
                            composable(Routes.PAGE_SYNC, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.screens.discover.PageSyncScreen(vm, e.arguments?.getString("id").orEmpty()) { nav.popBackStack() } }
                            composable(Routes.BOOK, arguments = listOf(navArgument("use") { type = NavType.StringType; defaultValue = "GOODS" })) { e -> com.bucks.app.ui.screens.booking.NewBookingScreen(vm, e.arguments?.getString("use") ?: "GOODS", onBack = { nav.popBackStack() }, onCreated = { id -> nav.navigate(Routes.booking(id)) { popUpTo(Routes.BOOK) { inclusive = true } } }) }
                            composable(Routes.BOOKING, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.screens.booking.BookingScreen(vm, e.arguments?.getString("id").orEmpty()) { nav.popBackStack() } }
                            composable(Routes.MY_BOOKINGS) { com.bucks.app.ui.screens.booking.MyBookingsScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.booking(it)) }, onNew = { nav.navigate(Routes.book("GOODS")) }) }
                            composable(Routes.VEHICLE_JOBS) { com.bucks.app.ui.screens.manage.VehicleHubScreen(vm, initialTab = com.bucks.app.ui.screens.manage.VehicleHubTab.JOBS, onBack = { nav.popBackStack() }) }
                            composable(Routes.FLEET) { com.bucks.app.ui.screens.manage.VehicleHubScreen(vm, initialTab = com.bucks.app.ui.screens.manage.VehicleHubTab.EARNINGS, onBack = { nav.popBackStack() }) }
                            composable(Routes.VEHICLE_OFFERS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.screens.booking.VehicleOffersScreen(vm, e.arguments?.getString("id").orEmpty()) { nav.popBackStack() } }
                            composable(Routes.SYNC_SUGGEST) { com.bucks.app.ui.screens.SyncSuggestScreen(vm) { nav.navigate(Routes.HOME) { popUpTo(0) } } }
                            composable(Routes.HOME) { HomeScreen(vm, openMenu, messages, onSearch = { nav.navigate(Routes.SEARCH) }, onRide = ride, onQuery = query, onServices = { tab(BottomTab.SERVICES) }, onProCreate = { nav.navigate(Routes.VEHICLE_FORM) }, onEarnings = { nav.navigate(Routes.EARNINGS) }, onListings = { nav.navigate(Routes.LISTINGS) }, onChatWith = chatWith, onCall = call, onPlace = { nav.navigate(Routes.MAPS) }, onReturnToRide = returnToRide, onListing = { nav.navigate(Routes.listing(it)) }, onPost = { nav.navigate(Routes.CREATE_POST) }, onYouHub = { nav.navigate(Routes.YOU_HUB) { launchSingleTop = true } }) }
                            composable(Routes.YOU_HUB) { YouHubScreen(vm, onBack = { nav.popBackStack() }, onPublicProfile = { nav.navigate(Routes.ACCOUNT) { popUpTo(Routes.HOME); launchSingleTop = true } }, onActivity = { nav.navigate(Routes.ACTIVITY) { launchSingleTop = true } }, onSettings = { nav.navigate(if (vm.social.enabled) Routes.SETTINGS else "account?tab=settings") { launchSingleTop = true } }, onOpen = { nav.navigate(it) }, onLogout = { logoutAsk = true }) }
                            composable(Routes.SERVICES) {
                                // "Set up your page" on a locked tile of a page-type group (local services, companies, NGOs, institutions) opens the type picker on that group.
                                var pickGroup by remember { mutableStateOf<String?>(null) }
                                pickGroup?.let { g -> PageTypePickerSheet(initialGroup = g, onPick = { t -> pickGroup = null; nav.navigate(Routes.listingEdit(null, "BUSINESS", type = t.key)) }, onDismiss = { pickGroup = null }) }
                                ServicesScreen(vm, openMenu, messages, onSearch = { vm.discover.useService(null); nav.navigate(Routes.SEARCH) }, onRide = ride, onQuery = query, onRecommend = { nav.navigate(Routes.RECOMMEND_SCAN) },
                                // An open (or quiet) tile: taxi and auto book a ride of that kind, jobs open jobs near me, the rest search that service.
                                onOpenService = { key -> when (key) {
                                    "TAXI" -> { vm.setRideKind(com.bucks.app.data.VehicleKind.CAB); ride() }
                                    "AUTO" -> { vm.setRideKind(com.bucks.app.data.VehicleKind.AUTO); ride() }
                                    "JOBS" -> query("jobs")
                                    else -> { vm.discover.useService(key, vm.services.state(key)?.radiusM); nav.navigate(Routes.SEARCH) } } },
                                // "List it" on a locked tile: the supply side of that service signs up.
                                onListService = { key -> when {
                                    !vm.social.enabled -> nav.navigate(Routes.LISTINGS)
                                    key in setOf("TAXI", "AUTO", "PARCEL") -> nav.navigate(Routes.MY_VEHICLES)
                                    key == "GIGS" -> nav.navigate(Routes.listingEdit(null, "SKILL"))
                                    key == "JOBS" -> nav.navigate(Routes.MY_LISTINGS)
                                    else -> { val group = PageTypes.groups.firstOrNull { it.key != "SHOPS" && key in it.services }
                                        if (group != null) pickGroup = group.key else nav.navigate(Routes.listingEdit(null, "BUSINESS", key)) } } }) }
                            composable(Routes.SPACES) { com.bucks.app.ui.screens.discover.SpacesScreen(vm, onBack = { nav.popBackStack() }, onListing = { nav.navigate(Routes.listing(it)) }, onList = { nav.navigate(Routes.listingEdit(null, "ASSET", "PROPERTIES")) }) }
                            composable(Routes.SPACES_AT, arguments = listOf(navArgument("deal") { type = NavType.StringType; nullable = true; defaultValue = null }, navArgument("type") { type = NavType.StringType; nullable = true; defaultValue = null })) { e ->
                                com.bucks.app.ui.screens.discover.SpacesScreen(vm, onBack = { nav.popBackStack() }, onListing = { nav.navigate(Routes.listing(it)) }, onList = { nav.navigate(Routes.listingEdit(null, "ASSET", "PROPERTIES")) },
                                    startDeal = e.arguments?.getString("deal"), startType = e.arguments?.getString("type")) }
                            composable(Routes.FEED) { if (vm.social.enabled) CloudFeedScreen(vm, openMenu, messages, onOpenMoments = { nav.navigate(Routes.moments(it)) }, onNewMoment = { nav.navigate(Routes.MOMENT_NEW) }, onFindPeople = { nav.navigate(Routes.DISCOVER) }, onExplore = { tab(BottomTab.RECOMMENDED) }) else FeedScreen(vm, openMenu, messages, toast) }
                            composable(Routes.RECOMMENDED) { if (vm.social.enabled) com.bucks.app.ui.screens.ExploreScreen(vm, openMenu, messages, onListing = { nav.navigate(Routes.listing(it)) }, onFindPeople = { nav.navigate(Routes.DISCOVER) }) else RecommendedScreen(vm, openMenu, messages, onProvider = { nav.navigate(Routes.provider(it)) }, onRide = { k -> vm.setRideKind(k); ride() }, onChatWith = chatWith, onListing = { nav.navigate(Routes.listing(it)) }) }
                            composable("account?tab={tab}", arguments = listOf(navArgument("tab") { type = NavType.StringType; defaultValue = "profile" })) { e ->
                                AccountScreen(vm, e.arguments?.getString("tab") ?: "profile", openMenu, messages, onProCreate = { vm.startPro(null, 1); nav.navigate(Routes.PRO_CREATE) }, onOrder = { nav.navigate(Routes.order(it)) }, onRequest = { nav.navigate(Routes.requestStatus(it)) }, onEditProfile = { nav.navigate(Routes.PROFILE) }, onToggleTheme = { nav.navigate(Routes.SETTINGS_APPEARANCE) }, onOpen = { nav.navigate(it) }, onYouHub = { nav.navigate(Routes.YOU_HUB) { launchSingleTop = true } }, onLogout = logout, onDeleted = { nav.navigate(Routes.LOGIN) { popUpTo(0) } }, onCreatePost = { nav.navigate(Routes.CREATE_POST) }, showToast = toast) }
                            composable(Routes.SEARCH) { if (vm.social.enabled) CloudSearchScreen(vm, onBack = { nav.popBackStack() }, onOpenListing = { nav.navigate(Routes.listing(it)) }, onRide = { k -> vm.setRideKind(k); ride() }, onPlace = { nav.navigate(Routes.MAPS) }) else SearchScreen(vm, onBack = { nav.popBackStack() }, onProvider = { id, t -> nav.navigate(Routes.provider(id, t)) }, onRequest = { nav.navigate(Routes.request(it)) }, onMessages = messages, onChatWith = chatWith, onCall = call, onCart = { nav.navigate(Routes.CART) }, showToast = toast) }
                            composable("provider/{id}?tab={tab}", arguments = listOf(navArgument("id") { type = NavType.StringType }, navArgument("tab") { type = NavType.StringType; defaultValue = "" })) { e ->
                                val id = e.arguments!!.getString("id")!!
                                ProviderScreen(vm, id, e.arguments?.getString("tab") ?: "", onBack = { nav.popBackStack() }, onRequest = { nav.navigate(Routes.request(id)) }, onChatWith = chatWith, onCall = call, onCart = { nav.navigate(Routes.CART) }, onMessages = messages) }
                            composable(Routes.CART) { if (vm.social.enabled) CloudCartScreen(vm, onBack = { nav.popBackStack() }, onPlacedOne = { nav.navigate(Routes.cloudOrder(it)) }, onPlaced = { ids -> if (ids.size == 1) nav.navigate(Routes.cloudOrder(ids.first())) { popUpTo(Routes.CART) { inclusive = true } } else nav.navigate(Routes.MY_ORDERS) { popUpTo(Routes.CART) { inclusive = true } } }) else CartScreen(vm, onBack = { nav.popBackStack() }, onPlaced = { }) }
                            composable(Routes.ORDER, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> val id = e.arguments!!.getString("id")!!; if (vm.social.enabled) CloudOrderScreen(vm, id, onBack = { nav.popBackStack() }, onTrack = { nav.navigate(Routes.deliveryTrack(it)) }, onOpenListing = { nav.navigate(Routes.listing(it)) }) else OrderScreen(vm, id, onBack = { nav.popBackStack() }, onVote = { nav.navigate(Routes.provider(it, "votes")) }, onChatWith = chatWith, onHome = home) }
                            composable(Routes.REQUEST, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> RequestScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onSent = { nav.navigate(Routes.requestStatus(it)) { popUpTo(Routes.HOME) } }) }
                            composable(Routes.REQUEST_STATUS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> RequestStatusScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onVote = { nav.navigate(Routes.provider(it, "votes")) }, onChatWith = chatWith) }
                            composable(Routes.DESTINATION) { DestinationScreen(vm, onBack = { nav.popBackStack() }, onChosen = { nav.navigate(Routes.CHOOSE_RIDE) }, onEnableLocation = enableLocation) }
                            composable(Routes.CHOOSE_RIDE) { ChooseRideScreen(vm, onBack = { nav.popBackStack() }, onConfirm = { nav.navigate(Routes.CONFIRM_PICKUP) }, onSafety = { nav.navigate(Routes.SAFETY_CENTER) }) }
                            composable(Routes.CONFIRM_PICKUP) { ConfirmPickupScreen(vm, onBack = { nav.popBackStack() }, onEnableLocation = enableLocation) }
                            composable(Routes.SEARCHING) { SearchingScreen(vm, onChangeType = { nav.navigate(Routes.CHOOSE_RIDE) { popUpTo(Routes.HOME) } }, onBack = { nav.popBackStack() }) }
                            composable(Routes.DRIVER_FOUND) { DriverFoundScreen(vm, chatWith, call, toast, onBack = { nav.popBackStack() }) }
                            composable(Routes.IN_RIDE) { InRideScreen(vm, toast) }
                            composable(Routes.PAY) { PayScreen(vm) }
                            composable(Routes.RATE_RIDE) { RateRideScreen(vm) }
                            // Manage (cloud): the demo "listings" entry points open the cloud hub / edit screens when Supabase is configured.
                            composable(Routes.PRO_CREATE) {
                                if (vm.social.enabled) StudioScreen(vm, onBack = { nav.popBackStack() },
                                    onOpen = { nav.navigate(Routes.studioListing(it)) },
                                    onCreate = { kind, typeKey -> when (kind) { "VEHICLE" -> nav.navigate(Routes.vehicleEdit(null)); else -> nav.navigate(Routes.listingEdit(null, kind, type = typeKey)) } },
                                    onVehicle = { nav.navigate(Routes.vehicleEdit(it)) },
                                    onVehicles = { nav.navigate(Routes.MY_VEHICLES) },
                                    onInvites = { nav.navigate(Routes.INVITES) },
                                    onScan = { nav.navigate(Routes.RECOMMEND_SCAN) },
                                    onBucksId = { nav.navigate(Routes.BUCKS_ID) })
                                else ProCreateScreen(vm, onBack = { nav.popBackStack() }, onHome = home, onListings = { t -> nav.navigate("${Routes.LISTINGS}?tab=$t") { popUpTo(Routes.HOME) } }, onVehicleForm = { nav.navigate(Routes.VEHICLE_FORM) }) }
                            composable("${Routes.LISTINGS}?tab={tab}", arguments = listOf(navArgument("tab") { type = NavType.StringType; defaultValue = "vehicles" })) { e ->
                                if (vm.social.enabled) StudioScreen(vm, onBack = { nav.popBackStack() },
                                    onOpen = { nav.navigate(Routes.studioListing(it)) },
                                    onCreate = { kind, typeKey -> when (kind) { "VEHICLE" -> nav.navigate(Routes.vehicleEdit(null)); else -> nav.navigate(Routes.listingEdit(null, kind, type = typeKey)) } },
                                    onVehicle = { nav.navigate(Routes.vehicleEdit(it)) },
                                    onVehicles = { nav.navigate(Routes.MY_VEHICLES) },
                                    onInvites = { nav.navigate(Routes.INVITES) },
                                    onScan = { nav.navigate(Routes.RECOMMEND_SCAN) },
                                    onBucksId = { nav.navigate(Routes.BUCKS_ID) })
                                else ManageListingsScreen(vm, e.arguments?.getString("tab") ?: "vehicles", onBack = { nav.popBackStack() },
                                    onVehicle = { id -> nav.navigate(if (id == null) Routes.VEHICLE_FORM else "${Routes.VEHICLE_FORM}?id=${Uri.encode(id)}") },
                                    onBusiness = { i -> vm.editBusiness(i); nav.navigate(Routes.PRO_CREATE) },
                                    onSkill = { n -> nav.navigate(if (n == null) Routes.ADD_SKILL else "${Routes.ADD_SKILL}?name=${Uri.encode(n)}") }) }
                            composable("${Routes.VEHICLE_FORM}?id={id}", arguments = listOf(navArgument("id") { type = NavType.StringType; nullable = true; defaultValue = null })) { e ->
                                if (vm.social.enabled) VehicleEditScreen(vm, e.arguments?.getString("id"), onBack = { nav.popBackStack() })
                                else VehicleFormScreen(vm, e.arguments?.getString("id"), onBack = { nav.popBackStack() }, onDone = { nav.navigate("${Routes.LISTINGS}?tab=vehicles") { popUpTo(Routes.HOME) } }) }
                            composable("${Routes.ADD_SKILL}?name={name}", arguments = listOf(navArgument("name") { type = NavType.StringType; nullable = true; defaultValue = null })) { e ->
                                if (vm.social.enabled) ListingEditScreen(vm, kind = "SKILL", id = null, onBack = { nav.popBackStack() }, onDone = { nav.popBackStack() })
                                else AddSkillScreen(vm, e.arguments?.getString("name"), onBack = { nav.popBackStack() }) }
                            composable(Routes.EARNINGS) { EarningsScreen(vm, onBack = { nav.popBackStack() }) }
                            // Cloud builds post through social.post (the real feed); the demo screen writes to the local demo store.
                            composable(Routes.CREATE_POST) { if (vm.social.enabled) { Box(Modifier.fillMaxSize()); NewPostSheet(vm) { nav.popBackStack() } } else CreatePostScreen(vm, onClose = { nav.popBackStack() }) }
                            composable(Routes.MESSAGES) { if (vm.social.enabled) CloudMessagesScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.chat(it)) }, onSync = { nav.navigate(Routes.SYNC) }, onNewGroup = { nav.navigate(Routes.GROUP_NEW) }, onRoute = { r -> com.bucks.app.data.Push.safeRoute(r)?.let { runCatching { nav.navigate(resolveSafeRoute(it)) } } }) else MessagesScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.chat(it)) }, onCall = call) }
                            composable(Routes.GROUP_NEW) { if (vm.social.enabled) NewGroupScreen(vm, onBack = { nav.popBackStack() }, onSync = { nav.navigate(Routes.SYNC) }, onCreated = { id -> nav.navigate(Routes.chat(id)) { popUpTo(Routes.MESSAGES) } }) else LaunchedEffect(Unit) { nav.popBackStack() } }
                            composable(Routes.CHAT, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> val id = e.arguments!!.getString("id")!!; if (vm.social.enabled) CloudChatScreen(vm, id, onBack = { nav.popBackStack() }, onOpenListing = { nav.navigate(Routes.listing(it)) }) else ChatScreen(vm, id, onBack = { nav.popBackStack() }, onCall = call) }
                            composable(Routes.SYNC) { SyncScreen(vm, onBack = { nav.popBackStack() }, onOpenChat = { nav.navigate(Routes.chat(it)) }) }
                            composable(Routes.MOMENTS, arguments = listOf(navArgument("author") { type = NavType.StringType })) { e -> MomentViewerScreen(vm, e.arguments!!.getString("author")!!, onClose = { nav.popBackStack() }, onOpenChat = { nav.navigate(Routes.chat(it)) { popUpTo(Routes.MOMENTS) { inclusive = true } } }, onOpenPost = { nav.navigate(Routes.post(it)) }) }
                            composable(Routes.MOMENT_NEW) { NewMomentScreen(vm, onClose = { nav.popBackStack() }) }
                            composable(Routes.MOMENT_FROM_POST, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.social.PostToMomentScreen(vm, e.arguments!!.getString("id")!!, onClose = { nav.popBackStack() }) }
                            composable(Routes.PLAN, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                                // Social wave 1, Brief 3: a plan link opens its chat; when that chat is the screen underneath, go back to it instead of opening it twice.
                                com.bucks.app.ui.social.PlanLinkScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onOpenChat = { c ->
                                    val under = nav.previousBackStackEntry
                                    if (under?.destination?.route == Routes.CHAT && under.arguments?.getString("id") == c) nav.popBackStack()
                                    else nav.navigate(Routes.chat(c)) { popUpTo(Routes.PLAN) { inclusive = true } }
                                })
                            }
                            composable(Routes.SAVED) { com.bucks.app.ui.social.SavedPostsScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.post(it)) }) }
                            composable(Routes.ASSISTANT) { com.bucks.app.ui.screens.AssistantScreen(vm, startListening = false, onBack = { nav.popBackStack() }, onProvider = { id, t -> nav.navigate(Routes.provider(id, t)) }, onRequest = { nav.navigate(Routes.request(it)) }) }
                            composable(Routes.AI_CONSENT) { com.bucks.app.ui.screens.AiConsentScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_PRIVACY) { PrivacyScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_NOTIFS) { NotificationsScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_APPEARANCE) { AppearanceScreen(onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_BLOCKED) { BlockedScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_MAP) { com.bucks.app.ui.screens.MapPrivacyScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.SETTINGS_CLOSE) { CloseFriendsScreen(vm, onBack = { nav.popBackStack() }) }
                            // Dispatch (cloud-only): a buyer following a delivery, and the driver's UPI payment QR (opened through vm.open(Routes.PAYMENT_QR)).
                            composable(Routes.DELIVERY_TRACK, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> DeliveryTrackScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }) }
                            composable(Routes.PAYMENT_QR) { PaymentQrScreen(vm, onBack = { nav.popBackStack() }) }
                            // Discover (cloud-only): the universal listing profile for a business, skill or driver.
                            composable(Routes.LISTING, arguments = listOf(navArgument("id") { type = NavType.StringType }, navArgument("as") { type = NavType.StringType; nullable = true; defaultValue = null })) { e -> val id = e.arguments!!.getString("id")!!
                                ListingProfileScreen(vm, id, asCustomer = e.arguments?.getString("as") == "customer", onBack = { nav.popBackStack() }, onOpenChat = { nav.navigate(Routes.chat(it)) }, onCart = { nav.navigate(Routes.CLOUD_CART) }, onJobs = { nav.navigate(Routes.listingJobs(it)) }, onBook = { k -> vm.setRideKind(k); ride() }, onOpenListing = { nav.navigate(Routes.listing(it)) }, onMap = { nav.navigate(Routes.MAPS) }, onShowcaseDocs = { nav.navigate(Routes.showcaseDocs(it)) }) }
                            // Commerce (cloud-only): cart + checkout, order page, my orders and the vendor order inbox.
                            composable(Routes.CLOUD_CART) { CloudCartScreen(vm, onBack = { nav.popBackStack() }, onPlacedOne = { nav.navigate(Routes.cloudOrder(it)) }, onPlaced = { ids -> if (ids.size == 1) nav.navigate(Routes.cloudOrder(ids.first())) { popUpTo(Routes.CLOUD_CART) { inclusive = true } } else nav.navigate(Routes.MY_ORDERS) { popUpTo(Routes.CLOUD_CART) { inclusive = true } } }) }
                            composable(Routes.CLOUD_ORDER, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> CloudOrderScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onTrack = { nav.navigate(Routes.deliveryTrack(it)) }, onOpenListing = { nav.navigate(Routes.listing(it)) }) }
                            composable(Routes.MY_ORDERS) { MyOrdersScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.cloudOrder(it)) }) }
                            composable(Routes.VENDOR_ORDERS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> VendorOrdersScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.cloudOrder(it)) }) }
                            // Manage (cloud-only): own listings, products, vehicles, admins, invites and the recommendation QR.
                            // Studio (cloud-only): the professional space. The hub lists everything I run; each listing has a dashboard.
                            composable(Routes.MY_LISTINGS) { StudioScreen(vm, onBack = { nav.popBackStack() },
                                onOpen = { nav.navigate(Routes.studioListing(it)) },
                                onCreate = { kind, typeKey -> when (kind) { "VEHICLE" -> nav.navigate(Routes.vehicleEdit(null)); else -> nav.navigate(Routes.listingEdit(null, kind, type = typeKey)) } },
                                onVehicle = { nav.navigate(Routes.vehicleEdit(it)) },
                                onVehicles = { nav.navigate(Routes.MY_VEHICLES) },
                                onInvites = { nav.navigate(Routes.INVITES) },
                                onScan = { nav.navigate(Routes.RECOMMEND_SCAN) },
                                onBucksId = { nav.navigate(Routes.BUCKS_ID) }) }
                            composable(Routes.STUDIO_LISTING, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> ListingDashboardScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() },
                                onEdit = { kind, id -> nav.navigate(Routes.listingEdit(id, kind)) },
                                onItem = { l, i -> nav.navigate(Routes.itemEdit(l, i ?: "new")) },
                                onDocs = { nav.navigate(Routes.listingDocs(it)) },
                                onShowcaseDocs = { nav.navigate(Routes.showcaseDocs(it)) },
                                onMembers = { nav.navigate(Routes.members(it)) },
                                onRecommend = { nav.navigate(Routes.recommendShow(it)) },
                                onOrders = { nav.navigate(Routes.vendorOrders(it)) },
                                onJobs = { nav.navigate(Routes.listingJobs(it)) },
                                onOpenProfile = { nav.navigate(Routes.listing(it)) }, onPreview = { nav.navigate(Routes.listing(it, asCustomer = true)) },
                                onPaymentQr = { nav.navigate(Routes.PAYMENT_QR) },
                                onVehicles = { nav.navigate(Routes.MY_VEHICLES) }) }
                            composable(Routes.POST, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> PostDetailScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }) }
                            composable(Routes.MAPS) { MapsScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.CONTACTS) { ContactsScreen(vm, onBack = { nav.popBackStack() }, onSync = { nav.navigate(Routes.SYNC) }, onOpenChat = { nav.navigate(Routes.chat(it)) }, onMap = { nav.navigate(Routes.MAPS) }) }
                            composable(Routes.BUCKS_ID) { BucksIdScreen(vm, onBack = { nav.popBackStack() }, onSync = { nav.navigate(Routes.SYNC) }) }
                            composable(Routes.MY_VEHICLES) { com.bucks.app.ui.screens.manage.VehicleHubScreen(vm, initialTab = com.bucks.app.ui.screens.manage.VehicleHubTab.VEHICLES, onBack = { nav.popBackStack() }, onEdit = { nav.navigate(Routes.vehicleEdit(it)) }, onMembers = { nav.navigate(Routes.members("v:$it")) }, onVehicleOffers = { nav.navigate(Routes.vehicleOffers(it)) }) }
                            composable(Routes.VEHICLE_STATS) { com.bucks.app.ui.screens.manage.VehicleHubScreen(vm, initialTab = com.bucks.app.ui.screens.manage.VehicleHubTab.EARNINGS, onBack = { nav.popBackStack() }, onEdit = { nav.navigate(Routes.vehicleEdit(it)) }, onMembers = { nav.navigate(Routes.members("v:$it")) }, onVehicleOffers = { nav.navigate(Routes.vehicleOffers(it)) }) }
                            composable(Routes.LISTING_EDIT, arguments = listOf(navArgument("id") { type = NavType.StringType; nullable = true; defaultValue = null }, navArgument("kind") { type = NavType.StringType; defaultValue = "BUSINESS" },
                                    navArgument("service") { type = NavType.StringType; nullable = true; defaultValue = null },
                                    navArgument("type") { type = NavType.StringType; nullable = true; defaultValue = null })) { e ->
                                val editingId = e.arguments?.getString("id")
                                val kindArg = e.arguments?.getString("kind") ?: "BUSINESS"
                                ListingEditScreen(vm, kind = kindArg, id = editingId, onBack = { nav.popBackStack() }, onDone = { nav.popBackStack() },
                                    service = e.arguments?.getString("service"), typeKey = e.arguments?.getString("type"),
                                    onDocs = { id -> nav.navigate(Routes.listingDocs(id)) },
                                    // A just-created listing opens its dashboard (with the go-live checklist) in place of the empty "Add" form.
                                    onCreated = { id -> nav.navigate(Routes.studioListing(id)) { popUpTo(Routes.LISTING_EDIT) { inclusive = true } } })
                                }
                            composable(Routes.LISTING_DOCS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> ListingDocsScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }) }
                            composable(Routes.SHOWCASE_DOCS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> ShowcaseDocsManageScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }) }
                            composable(Routes.STAFF_REVIEW) { StaffReviewScreen(vm, onBack = { nav.popBackStack() }) }
                            // ITEM_EDIT convention (there is no separate items-list route): item == null -> the list (ItemsScreen); item == "new" -> add; any other id -> edit that item.
                            composable(Routes.ITEM_EDIT, arguments = listOf(navArgument("listing") { type = NavType.StringType }, navArgument("item") { type = NavType.StringType; nullable = true; defaultValue = null })) { e ->
                                val listing = e.arguments!!.getString("listing")!!; val item = e.arguments?.getString("item")
                                if (item == null) ItemsScreen(vm, listing, onBack = { nav.popBackStack() }, onEdit = { l, i -> nav.navigate(Routes.itemEdit(l, i ?: "new")) })
                                else ItemEditScreen(vm, listing, item.takeUnless { it == "new" }, onBack = { nav.popBackStack() }, onAddOption = { nav.navigate(Routes.itemEdit(listing, "new")) }) }
                            composable(Routes.VEHICLE_EDIT, arguments = listOf(
                                navArgument("id") { type = NavType.StringType; nullable = true; defaultValue = null },
                                navArgument("kind") { type = NavType.StringType; nullable = true; defaultValue = null }
                            )) { e ->
                                val vId = e.arguments?.getString("id")
                                VehicleEditScreen(vm, vId, onBack = { nav.popBackStack() }, initialKind = e.arguments?.getString("kind"))
                            }
                            composable(Routes.RECOMMEND_SHOW, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> RecommendShowScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }) }
                            composable(Routes.RECOMMEND_SCAN) { RecommendScanScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.REFERRALS) { ReferralHubScreen(vm, onBack = { nav.popBackStack() }) }
                            // MEMBERS convention: a plain id is a listing; "v:<vehicleId>" (built with Routes.members("v:$vehicleId")) is a vehicle.
                            composable(Routes.MEMBERS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> val raw = e.arguments!!.getString("id")!!
                                if (raw.startsWith("v:")) MembersScreen(vm, vehicleId = raw.removePrefix("v:"), onBack = { nav.popBackStack() }) else MembersScreen(vm, listingId = raw, onBack = { nav.popBackStack() }) }
                            composable(Routes.INVITES) { InvitesScreen(vm, onBack = { nav.popBackStack() }) }
                            // Jobs (cloud-only): a listing's jobs, post a job, the job page (apply / manage applications), my applications and jobs near me.
                            composable(Routes.LISTING_JOBS, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> val id = e.arguments!!.getString("id")!!
                                if (vm.social.enabled) ListingJobsScreen(vm, id, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.job(it)) }, onNew = { nav.navigate(Routes.jobNew(id)) }) else JobsNeedCloud(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.JOB_NEW, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                                if (vm.social.enabled) JobNewScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onDone = { nav.popBackStack() }) else JobsNeedCloud(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.JOB_EDIT, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                                // Edit opens from the job page, which has loaded the job; without it there is nothing to edit.
                                val j = vm.jobs.job?.takeIf { it.id == e.arguments?.getString("id") }
                                if (j == null) LaunchedEffect(Unit) { nav.popBackStack() } else JobNewScreen(vm, j.listingId, onBack = { nav.popBackStack() }, onDone = { nav.popBackStack() }, editing = j) }
                            composable(Routes.JOB, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e ->
                                if (vm.social.enabled) JobScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onOpenListing = { nav.navigate(Routes.listing(it)) }, onOpenChat = { nav.navigate(Routes.chat(it)) }) else JobsNeedCloud(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.MY_APPLICATIONS) { if (vm.social.enabled) MyApplicationsScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.job(it)) }, onNear = { nav.navigate(Routes.JOBS_NEAR) }) else JobsNeedCloud(vm, onBack = { nav.popBackStack() }) }
                            // ---- onboarding, people, notifications, settings, safety and help (from the social build) ----
                            composable(Routes.PERSON, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.social.PersonScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onOpenChat = { nav.navigate(Routes.chat(it)) }, onOpenPro = { nav.navigate(Routes.proPerson(it)) }) }
                            composable(Routes.DISCOVER) { com.bucks.app.ui.social.DiscoverScreen(vm, onOpenPerson = openPerson, onContacts = { nav.navigate(Routes.CONTACTS) }, onBucksId = { nav.navigate(Routes.SYNC) }) }
                            composable(Routes.NOTIFICATIONS) { CloudMessagesScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.chat(it)) }, onSync = { nav.navigate(Routes.SYNC) }, onNewGroup = { nav.navigate(Routes.GROUP_NEW) }, initialTab = 1, onRoute = { r -> com.bucks.app.data.Push.safeRoute(r)?.let { runCatching { nav.navigate(resolveSafeRoute(it)) } } }) }
                            composable(Routes.SETTINGS) { com.bucks.app.ui.social.SocialSettingsScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(it) }, onEditProfile = { nav.navigate(Routes.PROFILE) }, onLogout = logout, onDeleted = { nav.navigate(Routes.LOGIN) { popUpTo(0) } }) }
                            composable(Routes.SAFETY_CENTER) { com.bucks.app.ui.social.SafetyCenterScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(it) }) }
                            composable(Routes.HELP) { com.bucks.app.ui.social.HelpScreen(vm, onBack = { nav.popBackStack() }, onFeedback = { nav.navigate(Routes.FEEDBACK) }) }
                            composable(Routes.PRO_ONBOARD) { com.bucks.app.ui.screens.pro.ProOnboardingScreen(vm, onBack = { nav.popBackStack() },
                                onProducts = { nav.navigate(Routes.listingEdit(null, "BUSINESS", "SHOPPING", "RETAIL_SHOP")) },
                                onServices = { nav.navigate(Routes.listingEdit(null, "BUSINESS", "LOCAL_SERVICES", "LOCAL_SERVICE")) },
                                onBucksId = { nav.navigate(Routes.BUCKS_ID) },
                                onAttachBike = { nav.navigate(Routes.vehicleEdit(null, "BIKE")) }) }
                            composable(Routes.PRO_PROFILE) { com.bucks.app.ui.screens.pro.ProProfileScreen(vm, null, onBack = { nav.popBackStack() }, onOpenListing = { nav.navigate(Routes.listing(it)) }, onAddService = { nav.navigate(Routes.listingEdit(null, "SKILL")) }, onOpenChat = { nav.navigate(Routes.chat(it)) }) }
                            composable(Routes.PRO_PERSON, arguments = listOf(navArgument("id") { type = NavType.StringType })) { e -> com.bucks.app.ui.screens.pro.ProProfileScreen(vm, e.arguments!!.getString("id")!!, onBack = { nav.popBackStack() }, onOpenListing = { nav.navigate(Routes.listing(it)) }, onAddService = { nav.navigate(Routes.listingEdit(null, "SKILL")) }, onOpenChat = { nav.navigate(Routes.chat(it)) }) }
                            composable(Routes.APP_VERSIONS) { AppVersionsScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.FEEDBACK) { com.bucks.app.ui.social.FeedbackBoardScreen(vm, onBack = { nav.popBackStack() }) }
                            composable(Routes.STAFF_REPORTS) { com.bucks.app.ui.social.StaffReportsScreen(vm, onBack = { nav.popBackStack() }, onOpenPerson = openPerson) }
                            composable(Routes.JOBS_NEAR) { if (vm.social.enabled) JobsNearScreen(vm, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Routes.job(it)) }, onMyApplications = { nav.navigate(Routes.MY_APPLICATIONS) }) else JobsNeedCloud(vm, onBack = { nav.popBackStack() }) }
                        }
                        // A driver's ringing request shows over whichever screen they're on; it never moves them away from what they're doing.
                        // imePadding: with a keyboard up (chat, search) the card sits in the space above it, so Accept is never behind the keys.
                        if (loggedIn) s.driverRide?.takeIf { it.status == DriverRideStatus.RINGING }?.let { dr ->
                            Box(
                                Modifier.fillMaxSize()
                                    .background(Color.Black.copy(alpha = 0.45f))
                                    .statusBarsPadding()
                                    .navigationBarsPadding()
                                    .padding(bottom = 84.dp)
                                    .imePadding(),
                                contentAlignment = Alignment.Center
                            ) {
                                RideRequestCard(dr, onAccept = { vm.driverAccept() }, onDecline = { vm.driverDecline() }, busy = vm.dispatch.busy)
                            }
                        }
                        if (loggedIn && s.driverRide?.status != DriverRideStatus.RINGING) {
                            val nowMs = System.currentTimeMillis()
                            val activeListingOnScreen = if (current == Routes.VENDOR_ORDERS) backEntry?.arguments?.getString("id") else null
                            val unSnoozed = pendingShopOrders.filter { o ->
                                val until = snoozedOrderUntil[o.id] ?: 0L
                                nowMs >= until && o.listingId != activeListingOnScreen
                            }
                            unSnoozed.firstOrNull()?.let { ringOrder ->
                                OrderRingBanner(
                                    order = ringOrder,
                                    extraCount = (unSnoozed.size - 1).coerceAtLeast(0),
                                    onOpen = {
                                        snoozedOrderUntil[ringOrder.id] = nowMs + 30_000L
                                        nav.navigate(Routes.vendorOrders(ringOrder.listingId)) { launchSingleTop = true }
                                    },
                                    onSnooze = { snoozedOrderUntil[ringOrder.id] = nowMs + 30_000L },
                                    modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 8.dp),
                                )
                            }
                        }
                        if (imeOpen && !current.startsWith("chat/") && com.bucks.app.ui.calls.CallController.active == null) {
                            Surface(
                                onClick = { focusMgr.clearFocus(); kbCtrl?.hide() },
                                shape = androidx.compose.foundation.shape.CircleShape,
                                color = MaterialTheme.colorScheme.inverseSurface.copy(alpha = 0.92f),
                                shadowElevation = 4.dp,
                                modifier = Modifier.align(Alignment.BottomEnd).padding(end = 12.dp, bottom = 8.dp)
                            ) {
                                Row(
                                    Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp)
                                ) {
                                    Icon(Icons.Rounded.KeyboardHide, "Hide keyboard", Modifier.size(16.dp), tint = MaterialTheme.colorScheme.inverseOnSurface)
                                    Text("Done", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.inverseOnSurface)
                                }
                            }
                        }
                        if (s.call != null) CallOverlay(vm)
                        com.bucks.app.ui.calls.CallController.active?.let { ac ->
                            com.bucks.app.ui.calls.LiveKitCallScreen(vm, ac) { com.bucks.app.ui.calls.CallController.active = null }
                        }
                        ConfirmationSheet(vm, toast)
                        }
                    }
                }
                }
            }
            }
        if (showIntro) com.bucks.app.ui.components.BrandIntro { showIntro = false }
        // Test builds: a newer build on GitHub shows a one-tap update once the intro is out of the way.
        LaunchedEffect(showIntro) { if (!showIntro) vm.updates.check(ctx, manual = false) }
        if (!showIntro) UpdatePrompt(vm.updates)
        // Home's turn (FirstRun.kt): the tour on the first Home visit, once this launch's prompt is out of the way (its dialog and any
        // system prompt closed); otherwise the nudge, only when no launch prompt took this launch (decided once my pages and vehicles are
        // known). Help → "Show the app tour" brings the tour back at any time.
        val onHome = current == Routes.HOME && s.user != null
        LaunchedEffect(onHome, showIntro, com.bucks.app.data.LaunchPrompt.current, com.bucks.app.data.LaunchPrompt.home, vm.myListings.loaded,
            locDisclosure, systemAsking, vm.updates.showPrompt) {
            val launch = com.bucks.app.data.LaunchPrompt.current
            if (!onHome || showIntro || launch == null || com.bucks.app.data.LaunchPrompt.home != null) return@LaunchedEffect
            if (locDisclosure || systemAsking || vm.updates.showPrompt) return@LaunchedEffect
            val now = System.currentTimeMillis()
            val has = vm.myListings.listings.isNotEmpty() || vm.myListings.vehicles.isNotEmpty()
            val nudge = vm.social.enabled && vm.myListings.loaded &&
                com.bucks.app.data.FirstRun.nudgeDue(Prefs.launches, Prefs.nudgeShownAt, Prefs.nudgeDismissals, now, has)
            val pick = com.bucks.app.data.FirstRun.homePick(launch, Prefs.tourSeen, nudge)
            if (pick == com.bucks.app.data.FirstRun.Prompt.NONE) return@LaunchedEffect
            kotlinx.coroutines.delay(900)   // Home lays out first, so the tour finds what it points at
            if (com.bucks.app.data.LaunchPrompt.home != null) return@LaunchedEffect
            com.bucks.app.data.LaunchPrompt.home = pick
            if (pick == com.bucks.app.data.FirstRun.Prompt.NUDGE) Prefs.nudgeShownAt = now
        }
        // Home's turn stays the tour's once it has closed, so nothing else follows it this launch.
        var tourClosed by remember { mutableStateOf(false) }
        if (onHome && !showIntro && ((com.bucks.app.data.LaunchPrompt.home == com.bucks.app.data.FirstRun.Prompt.TOUR && !tourClosed) || com.bucks.app.data.LaunchPrompt.tourRequested))
            com.bucks.app.ui.components.HomeTour { Prefs.tourSeen = true; com.bucks.app.data.LaunchPrompt.tourRequested = false; tourClosed = true }
        reporting?.let { t -> com.bucks.app.ui.social.ReportSheet(vm, t) { reporting = null } }
        sharing?.let { t -> com.bucks.app.ui.social.ShareDrawer(vm, t, onDismiss = { sharing = null }, onAddToMoment = { id -> runCatching { nav.navigate(Routes.momentFromPost(id)) } }) }
        }
        }
    }
}

/** Normalises notification deep-link strings (from FCM push or the in-app bell) into Compose Navigation destinations. */
private fun resolveSafeRoute(r: String): String = when {
    r == "bucks-id" -> Routes.BUCKS_ID
    r.startsWith("studio/") -> Routes.studioListing(r.removePrefix("studio/"))
    r.startsWith("doc-requests/") -> Routes.showcaseDocs(r.removePrefix("doc-requests/"))
    r.startsWith("listing/") -> Routes.listing(r.removePrefix("listing/").substringBefore('?'))
    else -> r
}

/** Demo-mode fallback for the cloud-only jobs routes: say why and go back. */
@Composable
private fun JobsNeedCloud(vm: BucksViewModel, onBack: () -> Unit) { LaunchedEffect(Unit) { vm.toast(com.bucks.app.data.Str.get(R.string.g3_jobs_need_cloud)); onBack() } }
