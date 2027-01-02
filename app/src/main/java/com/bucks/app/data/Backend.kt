package com.bucks.app.data

import com.bucks.app.BuildConfig
import android.os.SystemClock
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseUser
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.postgrest.Postgrest
import io.github.jan.supabase.postgrest.from
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Columns
import io.github.jan.supabase.postgrest.query.Order
import io.github.jan.supabase.realtime.Realtime
import io.github.jan.supabase.realtime.RealtimeChannel
import io.github.jan.supabase.realtime.realtime
import io.github.jan.supabase.realtime.PostgresAction
import io.github.jan.supabase.realtime.channel
import io.github.jan.supabase.realtime.postgresChangeFlow
import io.github.jan.supabase.realtime.decodeRecord
import io.github.jan.supabase.postgrest.query.filter.FilterOperator
import io.github.jan.supabase.storage.Storage
import io.github.jan.supabase.storage.storage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Duration.Companion.hours
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Supabase data layer (schema: supabase/schema.sql). Sign-in stays with Firebase: every request
 * carries the Firebase ID token, which Supabase verifies, so row-level security sees the same person.
 * Enabled only when the build has a Supabase URL and key and Firebase is configured.
 */
object Backend {
    val enabled: Boolean get() = BuildConfig.SUPABASE_URL.isNotBlank() && BuildConfig.SUPABASE_ANON_KEY.isNotBlank() && Cloud.enabled

    val client: SupabaseClient by lazy {
        createSupabaseClient(BuildConfig.SUPABASE_URL, BuildConfig.SUPABASE_ANON_KEY) {
            // Supabase only accepts a Firebase token that carries role=authenticated. The claim is set by the claim-role Supabase
            // function (see roleToken) or by firebase/functions setSupabaseRole on the Blaze plan. The token cached at sign-in
            // predates it, so a fresh one is fetched until the claim is there; after that the cache is used as normal.
            accessToken = {
                val user = FirebaseAuth.getInstance().currentUser
                val cached = user?.getIdToken(false)?.await()
                if (user != null && cached != null && cached.claims["role"] == null) roleToken(user, cached.token.orEmpty()) else cached?.token
            }
            install(Postgrest)
            install(Realtime)
            install(Storage)
        }
    }
    private val db get() = client.postgrest

    private val claimLock = Mutex()
    /** The account the claim state below belongs to, how many asks failed in a row, and when the next ask is allowed (elapsedRealtime). */
    @Volatile private var claimUid: String? = null
    @Volatile private var claimFailures = 0
    @Volatile private var claimRetryAt = 0L
    /**
     * A token for an account whose cached token has no role claim yet. One caller at a time asks for the claim. A failed ask is
     * retried after a growing pause (5 s, doubling to 60 s), not on every request; while it waits, requests go out with the cached
     * token (Supabase answers 401 at once and the caller retries) instead of each burning seconds on forced token refreshes.
     */
    private suspend fun roleToken(user: FirebaseUser, cachedToken: String): String? = claimLock.withLock {
        if (claimUid != user.uid) { claimUid = user.uid; claimFailures = 0; claimRetryAt = 0L }
        // A request that waited for the lock may find the claim already in.
        runCatching { user.getIdToken(false).await() }.getOrNull()?.takeIf { it.claims["role"] != null }?.let { return@withLock it.token }
        val now = SystemClock.elapsedRealtime()
        if (now < claimRetryAt) return@withLock cachedToken
        try {
            if (requestRoleClaim(cachedToken) in 200..299) {
                // The new claim can take a moment to reach a refreshed token; without it Supabase answers 401.
                var fresh = user.getIdToken(true).await()
                repeat(3) { if (fresh?.claims?.get("role") == null) { delay(1_500); fresh = user.getIdToken(true).await() } }
                if (fresh?.claims?.get("role") != null) { claimFailures = 0; claimRetryAt = 0L; return@withLock fresh?.token }
            }
        } catch (e: CancellationException) { throw e } catch (_: Exception) { }
        claimFailures++; claimRetryAt = SystemClock.elapsedRealtime() + minOf(60_000L, 5_000L shl (claimFailures - 1).coerceAtMost(4))
        cachedToken
    }
    /**
     * Asks the claim-role Supabase function to mark this Firebase user as authenticated. Plain HTTP on purpose: going through
     * [client] would ask [accessToken] for a token again and loop.
     */
    private suspend fun requestRoleClaim(firebaseToken: String) = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val c = java.net.URL("${BuildConfig.SUPABASE_URL.trimEnd('/')}/functions/v1/claim-role").openConnection() as java.net.HttpURLConnection
        try {
            c.requestMethod = "POST"; c.doOutput = true; c.connectTimeout = 10_000; c.readTimeout = 15_000
            c.setRequestProperty("apikey", BuildConfig.SUPABASE_ANON_KEY)
            c.setRequestProperty("x-firebase-token", firebaseToken)
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write("{}".toByteArray()) }
            c.responseCode
        } finally { c.disconnect() }
    }

    /** Signed-in Firebase ID token carrying `role=authenticated` for Edge Function calls (`ai-assist`). */
    suspend fun currentAccessToken(): String? {
        if (!enabled) return null
        val user = FirebaseAuth.getInstance().currentUser ?: return null
        val cached = runCatching { user.getIdToken(false).await() }.getOrNull() ?: return null
        return if (cached.claims["role"] == null) roleToken(user, cached.token.orEmpty()) else cached.token
    }

    /** Postgres geography input: PostGIS reads this text form directly. */
    fun point(p: LatLng) = "SRID=4326;POINT(${p.lng} ${p.lat})"

    // ---------- people ----------
    suspend fun ensureProfile(name: String, phone: String?): ProfileRow =
        db.rpc("ensure_profile", buildJsonObject { put("p_name", name); put("p_phone", phone) }).decodeAs()
    suspend fun updateProfile(id: String, name: String, bio: String, area: String, home: LatLng?) {
        db.from("profiles").update({ set("name", name); set("bio", bio); set("area", area); home?.let { set("home", point(it)) } }) { filter { eq("id", id) } }
    }
    /** Gender is private to me (profile_private, profile_details.sql): WOMAN, MAN, NON_BINARY, UNSAID or null. */
    suspend fun setGender(id: String, code: String?) { db.from("profile_private").update({ set<String?>("gender", code) }) { filter { eq("profile_id", id) } } }
    /** The columns the API may read from profiles; `home` is withheld (manage.sql), so `select *` would be refused. */
    private val PROFILE_COLUMNS = Columns.list("id", "short_code", "name", "bio", "area", "photo_url", "cover_url", "trust_up", "trust_down", "id_issued_at")
    suspend fun profiles(ids: Collection<String>): List<ProfileRow> = if (ids.isEmpty()) emptyList() else db.from("profiles").select(PROFILE_COLUMNS) { filter { isIn("id", ids.toList()) } }.decodeList()
    suspend fun profileByCode(code: String): ProfileRow? =
        db.from("profiles").select(PROFILE_COLUMNS) { filter { eq("short_code", code.trim().uppercase()) } }.decodeSingleOrNull()
    suspend fun setPaymentLink(profileId: String, upiUri: String) {
        db.from("profile_private").update({ set("upi_uri", upiUri) }) { filter { eq("profile_id", profileId) } }
    }

    // ---------- sync (connections) ----------
    // Requests go through request_sync ([sync] below), which honours blocks and who_can_sync; there is no direct insert.
    suspend fun acceptSync(requester: String, me: String) { db.from("syncs").update({ set("status", "ACCEPTED") }) { filter { eq("requester_id", requester); eq("addressee_id", me) } } }
    suspend fun mySyncs(): List<SyncRow> = db.from("syncs").select().decodeList()

    // ---------- listings: business, skill, driver ----------
    suspend fun search(q: String, at: LatLng, radiusM: Int = 10_000, kinds: List<String>? = null, services: List<String>? = null): List<SearchHit> =
        db.rpc("search_listings", buildJsonObject {
            put("q", q); put("lat", at.lat); put("lng", at.lng); put("radius_m", radiusM)
            if (kinds != null) put("kinds", buildJsonArray { kinds.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } })
            if (services != null) put("services", buildJsonArray { services.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } })
        }).decodeList()
    suspend fun listing(id: String): ListingRow? = db.from("listings").select { filter { eq("id", id) } }.decodeSingleOrNull()
    suspend fun myListings(me: String): List<ListingRow> {
        val ids = db.from("listing_members").select { filter { eq("profile_id", me) } }.decodeList<MemberRow>().map { it.listingId }
        return if (ids.isEmpty()) emptyList() else db.from("listings").select { filter { isIn("id", ids) } }.decodeList()
    }
    /** [typeKey]: the page type of a business (ui/PageTypes.kt); the server derives the service from it and refuses a type that doesn't fit the kind. */
    suspend fun createListing(me: String, kind: String, title: String, category: String, description: String, area: String, at: LatLng?, details: JsonObject = JsonObject(emptyMap()), service: String? = null, typeKey: String? = null): ListingRow =
        db.from("listings").insert(buildJsonObject {
            put("kind", kind); put("owner_id", me); put("title", title); put("category", category); put("description", description); put("area", area)
            service?.let { put("service", it) }; typeKey?.let { put("type_key", it) }
            at?.let { put("location", point(it)) }; put("details", details)
        }) { select() }.decodeSingle()
    /** [service] and [typeKey]: only sent when they change (the server refuses a change once the listing is live). */
    suspend fun updateListing(id: String, title: String, category: String, description: String, area: String, at: LatLng?, details: JsonObject, service: String? = null, typeKey: String? = null) {
        db.from("listings").update({ set("title", title); set("category", category); set("description", description); set("area", area); at?.let { set("location", point(it)) }; set("details", details); service?.let { set("service", it) }; typeKey?.let { set("type_key", it) } }) { filter { eq("id", id) } }
    }
    suspend fun setOnline(id: String, online: Boolean) { db.from("listings").update({ set("online", online) }) { filter { eq("id", id) } } }
    suspend fun deleteListing(id: String) { db.from("listings").delete { filter { eq("id", id) } } }
    suspend fun members(listingId: String): List<MemberRow> = db.from("listing_members").select { filter { eq("listing_id", listingId) } }.decodeList()
    suspend fun removeMember(listingId: String, profileId: String) { db.from("listing_members").delete { filter { eq("listing_id", listingId); eq("profile_id", profileId) } } }

    // ---------- items: products and services ----------
    suspend fun items(listingId: String): List<ItemRow> = db.from("items").select { filter { eq("listing_id", listingId) }; order("sort", Order.ASCENDING) }.decodeList()
    suspend fun saveItem(item: ItemRow): ItemRow =
        if (item.id == null) db.from("items").insert(item) { select() }.decodeSingle()
        else db.from("items").update(item) { select(); filter { eq("id", item.id) } }.decodeSingle()
    suspend fun deleteItem(id: String) { db.from("items").delete { filter { eq("id", id) } } }

    // ---------- a listing's own posts (its profile feed) ----------
    suspend fun listingPosts(listingId: String): List<PostRow> = db.from("posts").select { filter { eq("listing_id", listingId) }; order("created_at", Order.DESCENDING) }.decodeList()

    // ---------- admins ----------
    suspend fun invite(listingId: String?, vehicleId: String?, bucksId: String, role: String): String =
        db.rpc("invite", buildJsonObject { put("p_listing", listingId); put("p_vehicle", vehicleId); put("p_short_code", bucksId); put("p_role", role) }).decodeAs()
    suspend fun myInvites(): List<InviteRow> = db.from("invites").select { filter { eq("status", "PENDING") } }.decodeList()
    suspend fun respondInvite(id: String, accept: Boolean) { db.rpc("respond_invite", buildJsonObject { put("p_invite", id); put("p_accept", accept) }) }

    // ---------- community cap ----------
    suspend fun recommendToken(listingId: String): String = db.rpc("recommend_token", buildJsonObject { put("p_listing", listingId) }).decodeAs()
    /** Returns the listing's recommendation count after this one; it goes live at 7. */
    suspend fun recommend(token: String, at: LatLng): Int = db.rpc("recommend", buildJsonObject { put("p_token", token); put("lat", at.lat); put("lng", at.lng) }).decodeAs()

    // ---------- vehicles ----------
    suspend fun myVehicles(): List<VehicleRow> = db.from("vehicles").select().decodeList()
    suspend fun addVehicle(me: String, kind: String, model: String, plate: String, basePrice: Int? = null, perKmPrice: Int? = null): VehicleRow {
        val cleanPlate = plate.uppercase().replace(" ", "")
        return try {
            db.from("vehicles").insert(buildJsonObject {
                put("owner_id", me); put("kind", kind); put("model", model); put("plate", cleanPlate)
                if (basePrice != null) put("base_price", basePrice)
                if (perKmPrice != null) put("per_km_price", perKmPrice)
            }) { select() }.decodeSingle()
        } catch (e: Exception) {
            val msg = e.message.orEmpty()
            // Fallback when the live database hasn't run delivery_2wheeler_pricing.sql yet (or PostgREST schema cache is stale).
            if (msg.contains("base_price", ignoreCase = true) || msg.contains("per_km_price", ignoreCase = true) || msg.contains("schema cache", ignoreCase = true)) {
                db.from("vehicles").insert(buildJsonObject {
                    put("owner_id", me); put("kind", kind); put("model", model); put("plate", cleanPlate)
                }) { select() }.decodeSingle()
            } else throw e
        }
    }
    suspend fun updateVehicle(id: String, model: String) { db.from("vehicles").update({ set("model", model) }) { filter { eq("id", id) } } }
    suspend fun deleteVehicle(id: String) { db.from("vehicles").delete { filter { eq("id", id) } } }
    suspend fun vehicleStats(): List<VehicleStat> = db.from("vehicle_stats").select().decodeList()

    // ---------- presence and tasks (rides + deliveries) ----------
    suspend fun setPresence(me: String, vehicleId: String, kind: String, online: Boolean, at: LatLng?) {
        db.from("driver_presence").upsert(buildJsonObject { put("profile_id", me); put("vehicle_id", vehicleId); put("kind", kind); put("online", online); at?.let { put("location", point(it)) } })
    }
    suspend fun updateLocation(at: LatLng) { db.rpc("update_location", buildJsonObject { put("lat", at.lat); put("lng", at.lng) }) }
    /** [picks] are [RideOption.pick] ids: only those drivers are rung. Empty rings every driver of the kind nearby, and then the parameter is left out, so a server without the picker still books. */
    suspend fun requestRide(kind: VehicleKind, from: LatLng, fromLabel: String, to: LatLng, toLabel: String, km: Double, fare: Int, picks: List<String> = emptyList()): TaskRow =
        db.rpc("request_ride", buildJsonObject { put("p_kind", kind.name); put("p_lat", from.lat); put("p_lng", from.lng); put("p_pickup_label", fromLabel)
            put("d_lat", to.lat); put("d_lng", to.lng); put("p_drop_label", toLabel); put("p_km", km); put("p_fare", fare)
            if (picks.isNotEmpty()) put("p_picks", kotlinx.serialization.json.buildJsonArray { picks.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } }) }).decodeAs()
    suspend fun openTasksNear(at: LatLng): List<TaskRow> = db.rpc("open_tasks_near", buildJsonObject { put("lat", at.lat); put("lng", at.lng) }).decodeList()
    suspend fun claimTask(id: String): Boolean = db.rpc("claim_task", buildJsonObject { put("p_task", id) }).decodeAs()
    suspend fun passTask(id: String, missed: Boolean) { db.rpc("pass_task", buildJsonObject { put("p_task", id); put("p_missed", missed) }) }
    suspend fun advanceTask(id: String, status: String, pin: String? = null, paidWith: String? = null): TaskRow =
        db.rpc("advance_task", buildJsonObject { put("p_task", id); put("p_status", status); put("p_pin", pin); put("p_paid_with", paidWith) }).decodeAs()
    /** Through the `tasks_geo` view: `tasks.pin` is withheld from the API (dispatch.sql), so `select *` on the table is refused. */
    suspend fun task(id: String): TaskRow? = db.from("tasks_geo").select { filter { eq("id", id) } }.decodeSingleOrNull()
    suspend fun contactFor(taskId: String): ContactRow? = db.rpc("contact_for_task", buildJsonObject { put("p_task", taskId) }).decodeList<ContactRow>().firstOrNull()

    // ---------- orders ----------
    /** [ref] is this checkout attempt's own id (checkout_safety.sql): sending the same one again answers the same order instead of placing a second. */
    suspend fun placeOrder(ref: String, listingId: String, lines: List<Pair<String, Int>>, drop: LatLng, dropLabel: String, payment: String, mode: String): String =
        once("place_order", ref, buildJsonObject {
            put("p_listing", listingId)
            put("p_lines", buildJsonArray { lines.forEach { (item, qty) -> add(buildJsonObject { put("item_id", item); put("qty", qty) }) } })
            put("p_lat", drop.lat); put("p_lng", drop.lng); put("p_drop_label", dropLabel); put("p_payment", payment); put("p_mode", mode)
        })
    /** Calls `<name>_once` with the request id; a database that doesn't have it yet (404) gets the plain call, as before. */
    suspend fun once(name: String, ref: String, params: JsonObject): String =
        try { db.rpc(name + "_once", JsonObject(params + ("p_ref" to kotlinx.serialization.json.JsonPrimitive(ref)))).decodeAs() }
        catch (e: io.github.jan.supabase.exceptions.RestException) { if (e.statusCode != 404) throw e; db.rpc(name, params).decodeAs() }
    suspend fun ordersFor(listingId: String): List<OrderRow> = db.from("orders").select { filter { eq("listing_id", listingId) }; order("created_at", Order.DESCENDING) }.decodeList()
    suspend fun myOrders(me: String): List<OrderRow> = db.from("orders").select { filter { eq("buyer_id", me) }; order("created_at", Order.DESCENDING) }.decodeList()
    suspend fun respondOrder(id: String, accept: Boolean, reason: String? = null) { db.rpc("respond_order", buildJsonObject { put("p_order", id); put("p_accept", accept); put("p_reason", reason) }) }

    // ---------- reviews ----------
    /** A verified review after a completed trip or a delivered order; a down needs a reason code (VOTE_REASONS). */
    suspend fun review(listingId: String, taskId: String?, orderId: String?, up: Boolean, comment: String, reason: String? = null) {
        db.rpc("review", buildJsonObject { put("p_listing", listingId); put("p_task", taskId); put("p_order", orderId); put("p_vote", if (up) 1 else -1); put("p_comment", comment); put("p_reason", reason) })
    }
    suspend fun reviews(listingId: String): List<ReviewRow> = db.from("reviews").select { filter { eq("listing_id", listingId) }; order("created_at", Order.DESCENDING) }.decodeList()

    // ---------- jobs ----------
    suspend fun jobs(listingId: String): List<JobRow> = db.from("jobs").select { filter { eq("listing_id", listingId) }; order("created_at", Order.DESCENDING) }.decodeList()
    suspend fun postJob(listingId: String, me: String, title: String, description: String, pay: String, type: String) {
        db.from("jobs").insert(buildJsonObject { put("listing_id", listingId); put("created_by", me); put("title", title); put("description", description); put("pay", pay); put("job_type", type) })
    }
    suspend fun closeJob(id: String) { db.from("jobs").update({ set("open", false) }) { filter { eq("id", id) } } }
    /** A manager permanently deletes a job (policy jobs_delete). */
    suspend fun deleteJob(id: String) { db.from("jobs").delete { filter { eq("id", id) } } }
    /** A manager edits a job (policy jobs_update); the new title and description are screened again on the server. */
    suspend fun updateJob(id: String, title: String, description: String, pay: String, type: String) {
        db.from("jobs").update({ set("title", title); set("description", description); set("pay", pay); set("job_type", type) }) { filter { eq("id", id) } }
    }
    suspend fun apply(jobId: String, me: String, skillListingIds: List<String>, note: String) {
        db.from("applications").insert(buildJsonObject { put("job_id", jobId); put("applicant_id", me); put("note", note)
            put("skill_listing_ids", buildJsonArray { skillListingIds.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } }) })
    }
    suspend fun applications(jobId: String): List<ApplicationRow> = db.from("applications").select { filter { eq("job_id", jobId) } }.decodeList()
    suspend fun setApplicationStatus(id: String, status: String) { db.from("applications").update({ set("status", status) }) { filter { eq("id", id) } } }

    // ---------- settings, blocking, sync ----------
    suspend fun mySettings(me: String): SettingsRow = db.from("user_settings").select { filter { eq("profile_id", me) } }.decodeSingleOrNull() ?: SettingsRow(me)
    suspend fun saveSettings(row: SettingsRow) { db.from("user_settings").upsert(row) }
    suspend fun block(me: String, other: String) { db.from("blocks").insert(buildJsonObject { put("blocker_id", me); put("blocked_id", other) }) }
    suspend fun unblock(me: String, other: String) { db.from("blocks").delete { filter { eq("blocker_id", me); eq("blocked_id", other) } } }
    suspend fun blocked(): List<BlockRow> = db.from("blocks").select().decodeList()
    /** Returns PENDING, or ACCEPTED when they had already asked to sync with me. */
    suspend fun sync(other: String): String = db.rpc("request_sync", buildJsonObject { put("p_other", other) }).decodeAs()
    suspend fun unsync(me: String, other: String) {
        db.from("syncs").delete { filter { or { and { eq("requester_id", me); eq("addressee_id", other) }; and { eq("requester_id", other); eq("addressee_id", me) } } } }
    }
    suspend fun closeFriends(): List<String> = db.from("close_friends").select().decodeList<CloseFriendRow>().map { it.friendId }
    suspend fun setCloseFriend(me: String, friend: String, on: Boolean) {
        if (on) db.from("close_friends").upsert(buildJsonObject { put("profile_id", me); put("friend_id", friend) })
        else db.from("close_friends").delete { filter { eq("profile_id", me); eq("friend_id", friend) } }
    }

    // ---------- messaging ----------
    suspend fun inbox(): List<InboxRow> = db.rpc("inbox").decodeList()
    suspend fun startDirect(other: String): String = db.rpc("start_direct", buildJsonObject { put("p_other", other) }).decodeAs()
    suspend fun startListingChat(listingId: String): String = db.rpc("start_listing_chat", buildJsonObject { put("p_listing", listingId) }).decodeAs()
    suspend fun createGroup(title: String, members: List<String>): String =
        db.rpc("create_group", buildJsonObject { put("p_title", title); put("p_members", buildJsonArray { members.forEach { add(kotlinx.serialization.json.JsonPrimitive(it)) } }) }).decodeAs()
    suspend fun messages(conversationId: String, limit: Long = 50): List<MessageRow> =
        db.from("messages").select { filter { eq("conversation_id", conversationId) }; order("created_at", Order.DESCENDING); limit(limit) }.decodeList<MessageRow>().reversed()
    suspend fun send(conversationId: String, me: String, body: String, attachment: FileRef? = null, replyTo: String? = null): MessageRow =
        db.from("messages").insert(buildJsonObject {
            put("conversation_id", conversationId); put("sender_id", me); put("body", body); replyTo?.let { put("reply_to", it) }
            attachment?.let { a -> put("attachment", buildJsonObject { put("path", a.path); put("name", a.name); put("mime", a.mime); put("size", a.size) }) }
        }) { select() }.decodeSingle()
    suspend fun editMessage(id: String, body: String) { db.from("messages").update({ set("body", body) }) { filter { eq("id", id) } } }
    suspend fun deleteMessage(id: String) { db.from("messages").update({ set("deleted_at", "now()") }) { filter { eq("id", id) } } }
    suspend fun markRead(conversationId: String) { db.rpc("mark_read", buildJsonObject { put("p_conv", conversationId) }) }
    suspend fun seenUpTo(conversationId: String): String? = db.rpc("seen_up_to", buildJsonObject { put("p_conv", conversationId) }).data.trim().trim('"').takeIf { it.isNotEmpty() && it != "null" }
    /** This phone has fetched every chat up to now: the senders' second tick (schema.sql "Receipts"). */
    suspend fun markChatsDelivered() { db.rpc("mark_chats_delivered") }
    /** How far my messages in [conversationId] reached everyone else, and how far they were read (null with read receipts off). */
    suspend fun chatReceipts(conversationId: String): ChatReceipts? =
        db.rpc("chat_receipts", buildJsonObject { put("p_conv", conversationId) }).decodeList<ChatReceipts>().firstOrNull()
    /** Message info for one of my messages: each other member, delivered or not, read or not (null when receipts are off). */
    suspend fun messageReceipts(messageId: String): List<MessageReceipt> = db.rpc("message_receipts", buildJsonObject { put("p_msg", messageId) }).decodeList()
    suspend fun mute(conversationId: String, me: String, untilIso: String?) {
        db.from("conversation_members").update({ set("muted_until", untilIso) }) { filter { eq("conversation_id", conversationId); eq("profile_id", me) } }
    }
    /** New messages in a conversation as they arrive (row-level security still applies). Close the channel when the screen goes away. */
    fun liveMessages(conversationId: String): Pair<RealtimeChannel, Flow<MessageRow>> {
        val channel = client.channel("conv-$conversationId-${System.nanoTime()}")
        val flow = channel.postgresChangeFlow<PostgresAction.Insert>(schema = "public") { table = "messages"; filter("conversation_id", FilterOperator.EQ, conversationId) }
            .map { it.decodeRecord<MessageRow>() }
            .onStart { channel.subscribe() }
        return channel to flow
    }
    suspend fun closeChannel(channel: RealtimeChannel) { runCatching { client.realtime.removeChannel(channel) } }
    /** Closes a channel from a place that is being cancelled (onDispose, a finally block): it runs on the app scope, so the cancellation can't skip it and leak the channel. */
    fun releaseChannel(channel: RealtimeChannel) { AppLife.scope.launch { withContext(NonCancellable) { closeChannel(channel) } } }

    // ---------- files (Supabase Storage) ----------
    /** Uploads to a private bucket; the first folder decides who may read it (see storage policies in schema.sql). */
    suspend fun upload(bucket: String, path: String, bytes: ByteArray) { client.storage.from(bucket).upload(path, bytes) { upsert = false } }
    /** A link to a private file, good for an hour; one already made is reused while it has time left (MediaCache). */
    suspend fun signedUrl(bucket: String, path: String): String = MediaCache.signedUrl(bucket, path) { client.storage.from(bucket).createSignedUrl(path, 1.hours) }
    fun publicUrl(bucket: String, path: String): String = client.storage.from(bucket).publicUrl(path)

    // ---------- feed ----------
    suspend fun feed(at: LatLng, beforeIso: String? = null): List<FeedRow> =
        db.rpc("feed", buildJsonObject { put("lat", at.lat); put("lng", at.lng); beforeIso?.let { put("before", it) } }).decodeList()
    /** The Feed tab: posts from people and pages I'm synced with, and mine (social_lenses.sql). Before that is on the server, the old
     *  feed filtered to the same people (a page I sync with can't be told apart there, so its posts wait for the server function). */
    suspend fun feedSynced(at: LatLng, me: String?, beforeIso: String? = null): List<FeedRow> =
        runCatching { db.rpc("feed_synced", buildJsonObject { beforeIso?.let { put("before", it) } }).decodeList<FeedRow>() }
            .getOrElse { feed(at, beforeIso).filter { it.synced || it.authorId == me } }
    /** [media]: storage path in the posts bucket to its mime type (image/jpeg, video/mp4), so the feed knows what to show. */
    /** [posters]: a video's path to the path of its still frame (a JPEG beside it), which Explore shows as the video's thumbnail. */
    suspend fun post(me: String, body: String, media: List<Pair<String, String>>, visibility: String, at: LatLng?, area: String, listingId: String? = null, posters: Map<String, String> = emptyMap(), isAsk: Boolean = false) {
        db.from("posts").insert(buildJsonObject {
            put("author_id", me); put("body", body); put("visibility", visibility); put("area", area); listingId?.let { put("listing_id", it) }
            if (isAsk) put("is_ask", true) // Ask my Syncs (BackendAsks.kt)
            at?.let { put("location", point(it)) }
            put("media", buildJsonArray { media.forEach { (path, mime) -> add(buildJsonObject { put("path", path); put("mime", mime); posters[path]?.let { put("poster", it) } }) } })
        })
    }
    suspend fun deletePost(id: String) { db.from("posts").delete { filter { eq("id", id) } } }
    /** The author changes a post's words via edit_post so edited_at is stamped on the server. */
    suspend fun editPost(id: String, body: String) { db.rpc("edit_post", buildJsonObject { put("p_post", id); put("p_body", body) }) }
    /** My comment, or any comment on my post (policy comments_delete); the post's count follows on the server. */
    suspend fun deleteComment(id: String) { db.from("post_comments").delete { filter { eq("id", id) } } }
    suspend fun vote(postId: String, me: String, vote: Int) {
        if (vote == 0) db.from("post_votes").delete { filter { eq("post_id", postId); eq("profile_id", me) } }
        else db.from("post_votes").upsert(buildJsonObject { put("post_id", postId); put("profile_id", me); put("vote", vote) })
    }
    suspend fun comments(postId: String): List<CommentRow> = db.from("post_comments").select { filter { eq("post_id", postId) }; order("created_at", Order.ASCENDING) }.decodeList()
    suspend fun comment(postId: String, me: String, body: String) { db.from("post_comments").insert(buildJsonObject { put("post_id", postId); put("author_id", me); put("body", body) }) }

    // ---------- moments ----------
    suspend fun momentsTray(at: LatLng): List<TrayRow> = db.rpc("moments_tray", buildJsonObject { put("lat", at.lat); put("lng", at.lng) }).decodeList()
    suspend fun momentsOf(author: String, at: LatLng): List<MomentRow> = db.rpc("moments_of", buildJsonObject { put("p_author", author); put("lat", at.lat); put("lng", at.lng) }).decodeList()
    suspend fun postMoment(me: String, mediaPath: String, type: String, caption: String, audience: String, at: LatLng?, listingId: String? = null) {
        db.from("moments").insert(buildJsonObject {
            put("author_id", me); put("media_path", mediaPath); put("media_type", type); put("caption", caption); put("audience", audience)
            listingId?.let { put("listing_id", it) }; at?.let { put("location", point(it)) }
        })
    }
    suspend fun deleteMoment(id: String) { db.from("moments").delete { filter { eq("id", id) } } }
    suspend fun viewMoment(id: String, reaction: String? = null) { db.rpc("view_moment", buildJsonObject { put("p_moment", id); put("p_reaction", reaction) }) }
    suspend fun momentViewers(id: String): List<ViewerRow> = db.rpc("moment_viewers", buildJsonObject { put("p_moment", id) }).decodeList()
    suspend fun replyToMoment(id: String, body: String): String = db.rpc("reply_to_moment", buildJsonObject { put("p_moment", id); put("p_body", body) }).decodeAs()
    suspend fun muteMoments(me: String, other: String, on: Boolean) {
        if (on) db.from("moment_mutes").upsert(buildJsonObject { put("profile_id", me); put("muted_id", other) })
        else db.from("moment_mutes").delete { filter { eq("profile_id", me); eq("muted_id", other) } }
    }

    // ---------- suggestions ----------
    suspend fun suggestPeople(at: LatLng): List<PersonSuggestion> = db.rpc("suggest_people", buildJsonObject { put("lat", at.lat); put("lng", at.lng) }).decodeList()
    suspend fun suggestListings(at: LatLng): List<ListingSuggestion> = db.rpc("suggest_listings", buildJsonObject { put("lat", at.lat); put("lng", at.lng) }).decodeList()
}

// ---------- rows, named as in schema.sql ----------

@Serializable data class ProfileRow(val id: String, @SerialName("short_code") val shortCode: String, val name: String = "", val bio: String = "", val area: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, @SerialName("trust_up") val trustUp: Int = 0, @SerialName("trust_down") val trustDown: Int = 0,
    /** When the current Bucks ID card was issued; it is valid for a year (studio.sql renew_bucks_id). */
    @SerialName("id_issued_at") val idIssuedAt: String? = null,
    /** The band behind the profile (profile_media.sql); a public URL in avatars/<id>/, like [photoUrl]. */
    @SerialName("cover_url") val coverUrl: String? = null)
/** A photo in a listing's gallery or a product's photos: a public listing-media URL and an optional caption (studio.sql). */
@Serializable data class MediaPhoto(val url: String, val caption: String = "")
@Serializable data class SyncRow(@SerialName("requester_id") val requesterId: String, @SerialName("addressee_id") val addresseeId: String, val status: String)
@Serializable data class ListingRow(val id: String, val kind: String, @SerialName("owner_id") val ownerId: String, val title: String, val category: String = "", val description: String = "",
    @SerialName("photo_url") val photoUrl: String? = null, val area: String = "", val details: JsonObject = JsonObject(emptyMap()), val status: String = "PENDING", val online: Boolean = false,
    @SerialName("trust_up") val trustUp: Int = 0, @SerialName("trust_down") val trustDown: Int = 0,
    /** FOOD, GROCERY, ... (services.sql); GIGS for skills, null for drivers. */
    val service: String? = null, @SerialName("compliance_hold") val complianceHold: Boolean = false,
    /** Page type of a business (ui/PageTypes.kt: RETAIL_SHOP, LOCAL_SERVICE, NGO_CHARITY...); null on older rows and on other kinds. */
    @SerialName("type_key") val typeKey: String? = null,
    /** The page's currency (global_countries.sql: listings.currency, default INR); INR before that migration. Item prices are in it. */
    val currency: String = "INR",
    /** Up to 20 photos: the shop, a worker's portfolio, the rooms of a flat. The cover stays in [photoUrl]. */
    val gallery: List<MediaPhoto> = emptyList(),
    /** The band behind the page (profile_media.sql), a public URL in listing-media/<id>/; [photoUrl] stays the round page picture. */
    @SerialName("cover_url") val coverUrl: String? = null)
@Serializable data class SearchHit(val id: String, val kind: String, val title: String, val category: String = "", val description: String = "", @SerialName("photo_url") val photoUrl: String? = null,
    val area: String = "", val online: Boolean = false, @SerialName("trust_up") val trustUp: Int = 0, @SerialName("trust_down") val trustDown: Int = 0, val details: JsonObject = JsonObject(emptyMap()),
    @SerialName("distance_m") val distanceM: Double = 0.0, @SerialName("matched_item") val matchedItem: String? = null, @SerialName("min_price") val minPrice: Int? = null,
    @SerialName("type_key") val typeKey: String? = null, @SerialName("group_key") val groupKey: String? = null,
    /** The person who runs the page; every page belongs to a phone-verified human (search_listings joins profiles). */
    @SerialName("owner_id") val ownerId: String? = null, @SerialName("owner_name") val ownerName: String? = null,
    /** The price of [matchedItem] itself (search_quality.sql); null for free items or before that migration. */
    @SerialName("matched_price") val matchedPrice: Int? = null)
/** One line of the Notifications tab (studio: notifications.sql). [route] is where a tap goes, checked by Push.safeRoute. */
@Serializable data class NotificationRow(val id: String, val kind: String, val title: String, val body: String = "", val route: String? = null,
    @SerialName("created_at") val createdAt: String = "", @SerialName("read_at") val readAt: String? = null,
    /** The exact person or moment to open, when the server knows it (newer rows); [route] is the fallback older apps use. */
    @SerialName("open_route") val openRoute: String? = null)
@Serializable data class MemberRow(@SerialName("listing_id") val listingId: String, @SerialName("profile_id") val profileId: String, val role: String)
@Serializable data class ItemRow(val id: String? = null, @SerialName("listing_id") val listingId: String, val kind: String = "PRODUCT", val name: String, val price: Int, val mrp: Int? = null,
    val unit: String = "", @SerialName("group_name") val group: String = "", @SerialName("photo_url") val photoUrl: String? = null, @SerialName("in_stock") val inStock: Boolean = true, val sort: Int = 0,
    val description: String = "",
    /** How many are left; null when the owner doesn't count stock. 0 means out of stock (the server switches it off). */
    val stock: Int? = null,
    /** Up to 8 photos; the first one is also [photoUrl], which search and older screens show. */
    val photos: List<MediaPhoto> = emptyList(),
    /** Service extras: duration, pricing (FIXED / HOURLY / VISIT / QUOTE); product extras: veg, brand. */
    val details: JsonObject = JsonObject(emptyMap()))
@Serializable data class PostRow(val id: String, @SerialName("author_id") val authorId: String, @SerialName("listing_id") val listingId: String? = null, val body: String = "",
    val media: kotlinx.serialization.json.JsonArray = kotlinx.serialization.json.JsonArray(emptyList()), val visibility: String = "LOCAL", val up: Int = 0, val down: Int = 0, val comments: Int = 0, @SerialName("created_at") val createdAt: String)
@Serializable data class InviteRow(val id: String, @SerialName("listing_id") val listingId: String? = null, @SerialName("vehicle_id") val vehicleId: String? = null,
    @SerialName("inviter_id") val inviterId: String, @SerialName("invitee_id") val inviteeId: String, val role: String, val status: String)
@Serializable data class VehicleRow(val id: String, @SerialName("owner_id") val ownerId: String, val kind: String, val model: String = "", val plate: String, val status: String = "PENDING",
    @SerialName("base_price") val basePrice: Int? = null, @SerialName("per_km_price") val perKmPrice: Int? = null)
@Serializable data class VehicleStat(@SerialName("vehicle_id") val vehicleId: String, val plate: String, val model: String = "", val kind: String, val accepted: Int = 0, val rejected: Int = 0,
    val completed: Int = 0, val km: Double = 0.0, val earnings: Int = 0)
@Serializable data class TaskRow(val id: String, val type: String, @SerialName("requester_id") val requesterId: String, @SerialName("order_id") val orderId: String? = null,
    @SerialName("vehicle_kind") val vehicleKind: String, @SerialName("pickup_label") val pickupLabel: String = "", @SerialName("drop_label") val dropLabel: String = "", val km: Double = 0.0,
    val fare: Int = 0, val pin: String = "", val status: String, @SerialName("driver_id") val driverId: String? = null, @SerialName("paid_with") val paidWith: String? = null,
    /** Wrong PINs the driver has tried (5 lock the trip); 0 until the server counts them. */
    @SerialName("pin_attempts") val pinAttempts: Int = 0,
    @SerialName("created_at") val createdAt: String = "", @SerialName("status_at") val statusAt: String = "")
@Serializable data class ContactRow(val phone: String? = null, @SerialName("upi_uri") val upiUri: String? = null)
@Serializable data class OrderRow(val id: String, @SerialName("listing_id") val listingId: String, @SerialName("buyer_id") val buyerId: String, val subtotal: Int, @SerialName("delivery_fee") val deliveryFee: Int = 0,
    @SerialName("boost_fee") val boostFee: Int = 0,
    @SerialName("fee_paid_by") val feePaidBy: String = "BUYER", @SerialName("delivery_mode") val deliveryMode: String = "MARKETPLACE", val payment: String = "UPI",
    @SerialName("drop_label") val dropLabel: String = "", val status: String, @SerialName("accept_by") val acceptBy: String, @SerialName("created_at") val createdAt: String)
@Serializable data class ReviewRow(val id: String, @SerialName("listing_id") val listingId: String, @SerialName("author_id") val authorId: String, val vote: Int, val comment: String, @SerialName("created_at") val createdAt: String,
    /** Set when the review came from a completed order or trip (verified); null for a direct recommendation. */
    @SerialName("order_id") val orderId: String? = null, @SerialName("task_id") val taskId: String? = null,
    /** Why a down was given (VOTE_REASONS code), when the voter picked one. */
    val reason: String? = null) {
    val verified get() = orderId != null || taskId != null
}
@Serializable data class JobRow(val id: String, @SerialName("listing_id") val listingId: String, val title: String, val description: String = "", val pay: String = "", @SerialName("job_type") val jobType: String = "FULL_TIME", val open: Boolean = true)
@Serializable data class ApplicationRow(val id: String, @SerialName("job_id") val jobId: String, @SerialName("applicant_id") val applicantId: String,
    @SerialName("skill_listing_ids") val skillListingIds: List<String> = emptyList(), val note: String = "", val status: String)

/** A file already uploaded to the "chat" bucket at [path]. */
data class FileRef(val path: String, val name: String, val mime: String, val size: Long)

@Serializable data class SettingsRow(@SerialName("profile_id") val profileId: String, @SerialName("who_can_message") val whoCanMessage: String = "SYNCED",
    @SerialName("who_can_sync") val whoCanSync: String = "EVERYONE", @SerialName("moments_audience") val momentsAudience: String = "SYNCED",
    @SerialName("read_receipts") val readReceipts: Boolean = true, @SerialName("show_online") val showOnline: Boolean = true, val discoverable: Boolean = true,
    val notify: JsonObject = JsonObject(emptyMap()), @SerialName("quiet_hours") val quietHours: JsonObject? = null, val app: JsonObject = JsonObject(emptyMap()))
@Serializable data class BlockRow(@SerialName("blocker_id") val blockerId: String, @SerialName("blocked_id") val blockedId: String)
@Serializable data class CloseFriendRow(@SerialName("profile_id") val profileId: String, @SerialName("friend_id") val friendId: String)
@Serializable data class InboxRow(@SerialName("conversation_id") val conversationId: String, val kind: String, val title: String? = null, @SerialName("other_id") val otherId: String? = null,
    @SerialName("other_name") val otherName: String? = null, @SerialName("other_code") val otherCode: String? = null, @SerialName("last_body") val lastBody: String? = null,
    @SerialName("last_at") val lastAt: String, val unread: Int = 0, val muted: Boolean = false, val archived: Boolean = false)
@Serializable data class MessageRow(val id: String, @SerialName("conversation_id") val conversationId: String, @SerialName("sender_id") val senderId: String, val body: String = "",
    val attachment: JsonObject? = null, @SerialName("reply_to") val replyTo: String? = null, @SerialName("moment_id") val momentId: String? = null,
    @SerialName("created_at") val createdAt: String, @SerialName("edited_at") val editedAt: String? = null, @SerialName("deleted_at") val deletedAt: String? = null,
    /** A shared post, page, item, job or plan: {kind, id} only (social_wave.sql); resolved with resolve_cards when shown. */
    val card: JsonObject? = null)
@Serializable data class ChatReceipts(@SerialName("delivered_up_to") val deliveredUpTo: String? = null, @SerialName("seen_up_to") val seenUpTo: String? = null)
@Serializable data class MessageReceipt(@SerialName("profile_id") val profileId: String, val delivered: Boolean = false, val read: Boolean? = null)
@Serializable data class FeedRow(val id: String, @SerialName("author_id") val authorId: String, @SerialName("author_name") val authorName: String, @SerialName("author_code") val authorCode: String,
    @SerialName("listing_id") val listingId: String? = null, @SerialName("listing_title") val listingTitle: String? = null, val body: String = "",
    val media: kotlinx.serialization.json.JsonArray = kotlinx.serialization.json.JsonArray(emptyList()), val visibility: String, val area: String = "", val up: Int = 0, val down: Int = 0,
    val comments: Int = 0, @SerialName("my_vote") val myVote: Int? = null, @SerialName("created_at") val createdAt: String, val synced: Boolean = false,
    /** Explore only (explore.sql): how many of the people I'm synced with voted this up, and the name of one of them. */
    val recommenders: Int = 0, @SerialName("recommender_name") val recommenderName: String? = null)
@Serializable data class CommentRow(val id: String, @SerialName("post_id") val postId: String, @SerialName("author_id") val authorId: String, val body: String, @SerialName("created_at") val createdAt: String)
@Serializable data class TrayRow(@SerialName("author_id") val authorId: String, @SerialName("author_name") val authorName: String, @SerialName("author_code") val authorCode: String,
    @SerialName("listing_title") val listingTitle: String? = null, val moments: Int, val unseen: Int, @SerialName("latest_at") val latestAt: String, @SerialName("is_me") val isMe: Boolean)
@Serializable data class MomentRow(val id: String, @SerialName("author_id") val authorId: String, @SerialName("media_path") val mediaPath: String, @SerialName("media_type") val mediaType: String,
    val caption: String = "", val audience: String, @SerialName("created_at") val createdAt: String, @SerialName("expires_at") val expiresAt: String,
    /** Set when the Moment shares a public post (social_wave.sql): viewers get "View original post". */
    @SerialName("post_id") val postId: String? = null)
@Serializable data class ViewerRow(@SerialName("viewer_id") val viewerId: String, val name: String, val reaction: String? = null, @SerialName("viewed_at") val viewedAt: String)
@Serializable data class PersonSuggestion(val id: String, val name: String, @SerialName("short_code") val shortCode: String, val area: String = "", val mutual: Int = 0, @SerialName("distance_m") val distanceM: Double? = null)
@Serializable data class ListingSuggestion(val id: String, val kind: String, val title: String, val category: String = "", val area: String = "",
    @SerialName("synced_recommenders") val syncedRecommenders: Int = 0, @SerialName("distance_m") val distanceM: Double? = null)
