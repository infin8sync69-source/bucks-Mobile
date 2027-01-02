package com.bucks.app.data

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import com.bucks.app.MainActivity
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Firebase Cloud Messaging on the phone. The server side (supabase/functions/notify) sends data-only messages with
 * the keys type, title, body, route and quiet, so this class draws every notification itself and the tap opens the
 * right screen. Registered in AndroidManifest.xml; it only ever runs when Firebase is configured for the build.
 */
class BucksMessagingService : FirebaseMessagingService() {
    override fun onCreate() { super.onCreate(); Push.ensureChannels(this) }

    /** FCM hands out a new token on first start and now and then afterwards; the server needs the current one. */
    override fun onNewToken(token: String) { Push.register(token) }

    override fun onMessageReceived(message: RemoteMessage) {
        // Nobody signed in on this phone: whatever still arrives was meant for the person who signed out (for example
        // offline, when neither the server nor FCM could be told), so it is not shown.
        if (FirebaseAuth.getInstance().currentUser == null) return
        val d = message.data
        val type = d["type"] ?: "social"
        if (type == "call_cancel") {
            val safe = Push.safeRoute(d["route"])
            val cid = safe?.removePrefix("call/")?.removePrefix("room/")?.trim().orEmpty()
            if (cid.isNotEmpty()) {
                Push.cancelCall(this, cid)
                Push.cancelRoomCall(this, cid)
            }
            return
        }
        val title = d["title"] ?: message.notification?.title ?: return
        val body = d["body"] ?: message.notification?.body ?: ""
        if (type == "call") {
            runCatching {
                val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                @Suppress("DEPRECATION")
                pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK or android.os.PowerManager.ACQUIRE_CAUSES_WAKEUP, "bucks:incoming-call")
                    .apply { setReferenceCounted(false); acquire(6_000L) }
            }
        }
        Push.show(this, type = type, title = title, body = body, route = Push.tapRoute(d["open"], d["route"]), quiet = d["quiet"] == "true")
        // A chat message reached this phone: the sender's second tick. FCM runs this on its own background thread and waits for it,
        // so a short blocking call is fine; the app need not be open.
        if (type == "messages" && Backend.enabled) runCatching { kotlinx.coroutines.runBlocking { kotlinx.coroutines.withTimeout(8_000) { Backend.markChatsDelivered() } } }
        Push.arrivals.tryEmit(type)
    }
}

/** Handles Decline directly from an incoming call or group-call notification without opening the app. */
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != Push.ACTION_CALL_DECLINE) return
        val callId = intent.getStringExtra(Push.EXTRA_CALL_ID)?.takeIf { it.isNotBlank() } ?: return
        val isRoom = intent.getBooleanExtra(Push.EXTRA_IS_ROOM, false)
        if (isRoom) Push.cancelRoomCall(ctx, callId) else Push.cancelCall(ctx, callId)
        if (!Backend.enabled || FirebaseAuth.getInstance().currentUser == null) return
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                withTimeoutOrNull(6_000) {
                    runCatching {
                        if (isRoom) Backend.respondCallRoom(callId, "DECLINED")
                        else Backend.endCall(callId, "DECLINED")
                    }
                }
            } finally {
                pending.finish()
            }
        }
    }
}

/**
 * Token registration and notification channels. Call [registerIfSignedIn] once the person is signed in (Social.signedIn),
 * [unregister] before signing out, and [ensureChannels] at app start so the channels show up in Android settings even
 * before the first notification arrives.
 */
object Push {
    /** Intent extra a tapped notification carries; MainActivity reads it and BucksAppUi navigates there once. */
    const val EXTRA_ROUTE = "route"
    /** Set on the Answer action of an incoming call notification so tapping Answer connects immediately. */
    const val EXTRA_AUTO_ANSWER = "auto_answer"
    const val EXTRA_CALL_ID = "call_id"
    const val EXTRA_IS_ROOM = "is_room"
    const val ACTION_CALL_DECLINE = "com.bucks.app.CALL_DECLINE"
    const val CH_MESSAGES = "bucks_messages"
    const val CH_ORDERS = "bucks_orders"
    /** Actionable new, assigned, or reminded shop orders: loud ringtone on ringer volume (delivery, pickup, ship). */
    const val CH_ORDER_RING = "bucks_order_ring"
    /** The old channel for rides and deliveries: it carried the phone ringtone, which rang for the customer instead of the driver. Deleted on start. */
    private const val CH_TASKS_OLD = "bucks_tasks"
    /** Previous call channel ids; deleted on upgrade so muted/downgraded channels reset cleanly with the louder 20s call_ring.wav. */
    private const val CH_CALLS_OLD = "bucks_calls"
    private const val CH_CALLS_V2_OLD = "bucks_calls_v2"
    /** Updates on my own trips and orders (rider found, rider here): the normal notification sound. */
    const val CH_TRIPS = "bucks_trips"
    /** Incoming 1:1 and group voice/video calls: louder 20s melodic ringtone on the ringer volume, high priority. */
    const val CH_CALLS = "bucks_calls_v3"
    /** Alternate channel when the user chooses their phone's default ringtone instead of Bucks melody. */
    const val CH_CALLS_SYSTEM = "bucks_calls_sys_v1"

    fun callRingChoice(ctx: Context): String =
        ctx.getSharedPreferences("bucks_call_prefs", Context.MODE_PRIVATE).getString("ringtone", "melody") ?: "melody"

    fun setCallRingChoice(ctx: Context, choice: String) {
        val clean = if (choice == "system") "system" else "melody"
        ctx.getSharedPreferences("bucks_call_prefs", Context.MODE_PRIVATE).edit().putString("ringtone", clean).apply()
        ensureChannels(ctx)
    }

    fun activeCallChannel(ctx: Context): String =
        if (callRingChoice(ctx) == "system") CH_CALLS_SYSTEM else CH_CALLS
    /** A new request for the driver: the Bucks ride-request tune, looped by the vibration, on the ringer volume. */
    const val CH_RIDE = "bucks_ride_request"
    const val CH_SOCIAL = "bucks_social"
    /** Quiet hours: the server marks a message quiet=true and it lands here, with no sound and no heads-up banner. */
    const val CH_QUIET = "bucks_quiet"

    /** True while the app is on screen: a ride request then rings inside the app, so the notification (same tune) is skipped. */
    @Volatile var appVisible = false

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var registered: String? = null
    /** Set while (and after) signing out, so a token FCM hands out in the meantime is not stored against the leaving person. */
    @Volatile private var signingOut = false
    /** How long sign-out waits on each network step (server, then FCM) before going ahead without it. */
    private const val SIGN_OUT_STEP_MS = 5_000L

    /** Creates the channels (a no-op once they exist). Android keeps a channel's importance as first created. */
    fun ensureChannels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        nm.deleteNotificationChannel(CH_TASKS_OLD)
        nm.deleteNotificationChannel(CH_CALLS_OLD)
        nm.deleteNotificationChannel(CH_CALLS_V2_OLD)
        val calls = NotificationChannel(CH_CALLS, Str.get(com.bucks.app.R.string.g8_ch_calls), NotificationManager.IMPORTANCE_HIGH).apply {
            description = Str.get(com.bucks.app.R.string.g8_ch_calls_desc)
            setSound(android.net.Uri.parse("android.resource://${ctx.packageName}/${com.bucks.app.R.raw.call_ring}"),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            enableVibration(true); vibrationPattern = longArrayOf(0, 500, 300, 500, 1200)
            enableLights(true); lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        val callsSys = NotificationChannel(CH_CALLS_SYSTEM, "${Str.get(com.bucks.app.R.string.g8_ch_calls)} (System)", NotificationManager.IMPORTANCE_HIGH).apply {
            description = Str.get(com.bucks.app.R.string.g8_ch_calls_desc)
            setSound(android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_RINGTONE),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            enableVibration(true); vibrationPattern = longArrayOf(0, 500, 300, 500, 1200)
            enableLights(true); lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        val ring = NotificationChannel(CH_RIDE, Str.get(com.bucks.app.R.string.g8_ch_ride), NotificationManager.IMPORTANCE_HIGH).apply {
            description = Str.get(com.bucks.app.R.string.g8_ch_ride_desc)
            setSound(android.net.Uri.parse("android.resource://${ctx.packageName}/${com.bucks.app.R.raw.ride_request}"),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            enableVibration(true); vibrationPattern = longArrayOf(0, 700, 300, 700, 300, 700, 300, 900)
            enableLights(true); lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        val trips = NotificationChannel(CH_TRIPS, Str.get(com.bucks.app.R.string.g8_ch_trips), NotificationManager.IMPORTANCE_HIGH).apply {
            description = Str.get(com.bucks.app.R.string.g8_ch_trips_desc)
            enableVibration(true); enableLights(true); lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        val orders = NotificationChannel(CH_ORDERS, Str.get(com.bucks.app.R.string.g8_ch_orders), NotificationManager.IMPORTANCE_HIGH).apply { description = Str.get(com.bucks.app.R.string.g8_ch_orders_desc); enableVibration(true) }
        val orderRing = NotificationChannel(CH_ORDER_RING, "Incoming shop orders", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Loud ring alerts for new, reminded, and assigned delivery, pickup, and shipped orders."
            setSound(android.net.Uri.parse("android.resource://${ctx.packageName}/${com.bucks.app.R.raw.ride_request}"),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            enableVibration(true); vibrationPattern = longArrayOf(0, 600, 250, 600, 250, 600, 250, 900)
            enableLights(true); lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        val messages = NotificationChannel(CH_MESSAGES, Str.get(com.bucks.app.R.string.g8_ch_messages), NotificationManager.IMPORTANCE_HIGH).apply { description = Str.get(com.bucks.app.R.string.g8_ch_messages_desc); enableVibration(true) }
        val social = NotificationChannel(CH_SOCIAL, Str.get(com.bucks.app.R.string.g8_ch_social), NotificationManager.IMPORTANCE_DEFAULT).apply { description = Str.get(com.bucks.app.R.string.g8_ch_social_desc) }
        val quiet = NotificationChannel(CH_QUIET, Str.get(com.bucks.app.R.string.g8_ch_quiet), NotificationManager.IMPORTANCE_LOW).apply { description = Str.get(com.bucks.app.R.string.g8_ch_quiet_desc); setSound(null, null); enableVibration(false) }
        nm.createNotificationChannels(listOf(calls, callsSys, ring, orderRing, trips, orders, messages, social, quiet))
    }

    /** After sign-in: fetch this phone's FCM token and store it against my profile. Does nothing in the demo build or when signed out. */
    fun registerIfSignedIn() {
        if (!Backend.enabled || FirebaseAuth.getInstance().currentUser == null) return
        signingOut = false
        scope.launch { runCatching { register(FirebaseMessaging.getInstance().token.await()) } }
    }

    internal fun register(token: String) {
        if (token.isBlank()) return
        scope.launch { runCatching { if (Backend.enabled && !signingOut && FirebaseAuth.getInstance().currentUser != null) { Backend.registerDeviceToken(token); registered = token } } }
    }

    /**
     * Before sign-out: remove this phone from my profile and retire the token at FCM, so nothing addressed to me reaches
     * the next person who signs in here. Await it and only then call Cloud.signOut(): the request is signed with the
     * Firebase user, and unregister_device_token refuses anonymous callers. The token comes from FCM when this process
     * did not register it itself (after a restart). Never fails and gives up on each step after a few seconds, so
     * signing out offline still works; BucksMessagingService then drops whatever arrives while nobody is signed in.
     * Firebase issues a fresh token on the next [registerIfSignedIn].
     */
    suspend fun unregister() {
        if (!Backend.enabled) return
        signingOut = true
        val known = registered; registered = null
        withTimeoutOrNull(SIGN_OUT_STEP_MS) {
            val token = known ?: runCatching { FirebaseMessaging.getInstance().token.await() }.getOrNull()
            if (token != null && FirebaseAuth.getInstance().currentUser != null) runCatching { Backend.unregisterDeviceToken(token) }
        }
        withTimeoutOrNull(SIGN_OUT_STEP_MS) { runCatching { FirebaseMessaging.getInstance().deleteToken().await() } }
    }

    /** Only routes the app knows how to open; anything else opens the app on its usual first screen. */
    fun safeRoute(route: String?): String? {
        val r = route?.trim()?.takeIf { it.isNotBlank() && it.length <= 200 && !it.contains('\n') } ?: return null
        val exact = setOf("home", "feed", "sync", "messages", "invites", "my/orders", "my/applications", "my/listings", "my/vehicles", "jobs-near", "bucks-id")
        val prefixes = listOf("call/", "room/", "chat/", "cloud-order/", "orders-for/", "delivery/", "moments/", "l/", "listing/", "job/", "jobs-of/", "members/", "studio/", "listing-docs/", "doc-requests/", "post/", "page_sync/", "booking/", "plan/", "person/")
        return if (r in exact || prefixes.any { r.startsWith(it) && r.length > it.length }) r else null
    }

    /** Where a tapped alert goes: the exact person or moment ([open]) when this app knows that route, else the general [route]. */
    fun tapRoute(open: String?, route: String?): String? = safeRoute(open) ?: safeRoute(route)

    /** One tick per push received (its type), for the open app to refresh its badges and lists straight away (ui/Social.kt). */
    val arrivals = kotlinx.coroutines.flow.MutableSharedFlow<String>(extraBufferCapacity = 8, onBufferOverflow = kotlinx.coroutines.channels.BufferOverflow.DROP_OLDEST)

    /** The route from a launch intent, if a notification started or re-opened the app. */
    fun routeFrom(intent: Intent?): String? = safeRoute(intent?.getStringExtra(EXTRA_ROUTE))

    /** True when the user tapped the Answer button on an incoming call heads-up notification. */
    fun autoAnswerFrom(intent: Intent?): Boolean = intent?.getBooleanExtra(EXTRA_AUTO_ANSWER, false) == true

    /** Dismisses an active incoming call notification once answered, declined, or ended. */
    fun cancelCall(ctx: Context, callId: String) {
        NotificationManagerCompat.from(ctx).cancel(("call:call/$callId").hashCode())
    }

    /** Dismisses an active group/3-way room invite notification. */
    fun cancelRoomCall(ctx: Context, roomId: String) {
        NotificationManagerCompat.from(ctx).cancel(("call:room/$roomId").hashCode())
    }

    /** True while the in-app order ring banner is actively ringing on screen (avoids duplicate notification sound). */
    @Volatile var orderBannerActive = false

    /** Draws one notification. Same type and route replace each other (a chat shows only its latest message). */
    @SuppressLint("MissingPermission")
    fun show(ctx: Context, type: String, title: String, body: String, route: String?, quiet: Boolean) {
        if ((type == "ride" || type == "call") && appVisible) return
        if (type == "order_ring" && appVisible && orderBannerActive) return
        ensureChannels(ctx)
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        if (!NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return
        val channel = when { quiet -> CH_QUIET; type == "call" -> activeCallChannel(ctx); type == "messages" -> CH_MESSAGES; type == "order_ring" -> CH_ORDER_RING; type == "orders" -> CH_ORDERS; type == "ride" -> CH_RIDE; type == "tasks" -> CH_TRIPS; else -> CH_SOCIAL }
        val icon = com.bucks.app.R.drawable.ic_stat_bucks   // the "b" of the wordmark; the channel already says what kind it is
        val id = (type + ":" + (route ?: "")).hashCode()
        val open = Intent(ctx, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            route?.let { putExtra(EXTRA_ROUTE, it) }
        }
        val tap = PendingIntent.getActivity(ctx, id, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val isRoomCall = type == "call" && route?.startsWith("room/") == true
        val callId = if (type == "call") route?.removePrefix("call/")?.removePrefix("room/")?.trim()?.takeIf { it.isNotEmpty() } else null
        val callRoute = if (isRoomCall) "room/$callId" else "call/$callId"
        val builder = NotificationCompat.Builder(ctx, channel)
            .setSmallIcon(icon).setColor(0xFF811FF0.toInt()).setContentTitle(title).setContentText(body)
            .setContentIntent(tap).setAutoCancel(callId == null).setShowWhen(true).setGroup(type)
            .setPriority(when { quiet -> NotificationCompat.PRIORITY_LOW; type == "tasks" || type == "ride" || type == "order_ring" || type == "call" -> NotificationCompat.PRIORITY_MAX; else -> NotificationCompat.PRIORITY_HIGH })
            .setCategory(when (type) { "ride", "order_ring", "call" -> NotificationCompat.CATEGORY_CALL; "messages" -> NotificationCompat.CATEGORY_MESSAGE; "tasks" -> NotificationCompat.CATEGORY_STATUS; else -> NotificationCompat.CATEGORY_SOCIAL })
            .setVisibility(if (callId != null || type == "ride" || type == "order_ring") NotificationCompat.VISIBILITY_PUBLIC else NotificationCompat.VISIBILITY_PRIVATE)
            .apply {
                if (callId != null) {
                    val caller = Person.Builder().setName(title.ifBlank { "Incoming call" }).setImportant(true).build()
                    val answerOpen = Intent(ctx, MainActivity::class.java).apply {
                        action = Intent.ACTION_VIEW
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        putExtra(EXTRA_ROUTE, callRoute)
                        putExtra(EXTRA_AUTO_ANSWER, true)
                    }
                    val answerPi = PendingIntent.getActivity(ctx, id + 1, answerOpen, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    val declineIntent = Intent(ctx, CallActionReceiver::class.java).apply {
                        action = ACTION_CALL_DECLINE
                        putExtra(EXTRA_CALL_ID, callId)
                        putExtra(EXTRA_IS_ROOM, isRoomCall)
                    }
                    val declinePi = PendingIntent.getBroadcast(ctx, id + 2, declineIntent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    setOngoing(true)
                    val nm = ctx.getSystemService(NotificationManager::class.java)
                    val canFull = Build.VERSION.SDK_INT < 34 || (nm?.canUseFullScreenIntent() == true)
                    if (canFull) runCatching { setFullScreenIntent(tap, true) }
                    val styled = runCatching {
                        setStyle(NotificationCompat.CallStyle.forIncomingCall(caller, declinePi, answerPi))
                    }.isSuccess
                    if (!styled) {
                        setStyle(NotificationCompat.BigTextStyle().bigText(body))
                        addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", declinePi)
                        addAction(android.R.drawable.ic_menu_call, "Answer", answerPi)
                    }
                } else {
                    setStyle(NotificationCompat.BigTextStyle().bigText(body))
                }
                if (!quiet) setDefaults(if (type == "tasks" || type == "ride" || type == "order_ring" || type == "call") NotificationCompat.DEFAULT_LIGHTS else NotificationCompat.DEFAULT_ALL)
                if (type == "ride") setTimeoutAfter(120_000L)
                if (type == "order_ring") setTimeoutAfter(300_000L)
                if (type == "call") setTimeoutAfter(45_000L)
            }
        val n = builder.build()
        if (!quiet && (type == "call" || type == "order_ring" || type == "ride")) {
            n.flags = n.flags or android.app.Notification.FLAG_INSISTENT
        }
        NotificationManagerCompat.from(ctx).notify(id, n)
    }
}
