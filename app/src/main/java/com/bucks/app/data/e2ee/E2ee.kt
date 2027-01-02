package com.bucks.app.data.e2ee

import androidx.compose.runtime.mutableStateMapOf
import com.bucks.app.R
import com.bucks.app.data.AppLife
import com.bucks.app.data.Backend
import com.bucks.app.data.Features
import com.bucks.app.data.MessageRow
import com.bucks.app.data.Picked
import com.bucks.app.data.Str
import com.bucks.app.data.conversation
import com.bucks.app.data.conversationMembers
import com.bucks.app.data.errorCode
import com.bucks.crypto.CryptoException
import com.bucks.crypto.MlsClient
import com.bucks.crypto.PeerKeyPackage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Encrypted direct chats on this phone (docs/E2EE_ARCHITECTURE.md §3.4): one [MlsClient] per signed-in profile, its state sealed by
 * [E2eeVault] after every change, the handshake with the server (chat_e2ee.sql), and the plaintext of every message shown. All calls
 * into the core run one at a time under [lock]. The chat screen keeps working on [MessageRow]s: [display] turns an envelope into a row
 * whose body, card and attachment are the decrypted ones, so cards, Scam Shield, replies and copy need nothing new.
 */
object E2ee {
    const val SWITCH = "chat_e2ee_on"
    val switchOn get() = Features.has(SWITCH)

    enum class Chat { PLAIN, ENCRYPTED, WAITING, UNSUPPORTED }
    /** What each opened chat is, for the header line. */
    val chats = mutableStateMapOf<String, Chat>()

    private val lock = Mutex()
    private var client: MlsClient? = null
    private var profile: String? = null
    private var device: String? = null
    private class Known(val chat: Chat, val groupId: String?, val kind: String, val members: List<String>, val at: Long)
    private val known = ConcurrentHashMap<String, Known>()
    private val plain = ConcurrentHashMap<String, E2eePayload>()
    private val encryptedIds: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** True for a message that came as an envelope (it can't be edited or forwarded). */
    fun isEncrypted(messageId: String) = messageId in encryptedIds
    /** The text this phone decrypted for a message, for a report. */
    fun plaintextOf(messageId: String): String? = plain[messageId]?.text

    class NotReady : IllegalStateException()

    // ---------- this phone ----------

    /** After sign-in and Features.refresh(): load this phone's identity (or make one) and register it while the switch is on. */
    suspend fun onSignedIn(profileId: String) = withContext(Dispatchers.IO) {
        if (!E2eeNative.available) return@withContext
        lock.withLock {
            runCatching {
                if (profile != profileId) { drop(); load(profileId) }
                val c = client ?: return@runCatching
                if (switchOn) {
                    device = BackendE2ee.register(b64(c.identityKey()), b64(c.keyPackage()), android.os.Build.MODEL ?: "")
                    deviceFile(profileId).writeText(device!!)
                }
            }
        }
    }

    fun signedOut() { AppLife.scope.launch { runCatching { lock.withLock { drop() } } } }

    private fun drop() { client?.destroy(); client = null; profile = null; device = null; known.clear(); plain.clear(); encryptedIds.clear(); chats.clear() }

    private fun ctx() = AppLife.app
    private fun stateFile(p: String) = File(E2eeVault.dir(ctx()!!, p), "state")
    private fun deviceFile(p: String) = File(E2eeVault.dir(ctx()!!, p), "device")
    private fun msgFile(id: String) = File(File(E2eeVault.dir(ctx()!!, profile!!), "m"), id.replace(Regex("[^A-Za-z0-9-]"), "_"))

    /** The saved identity, or (only while the switch is on) a new one. Without the switch and without a saved state there is nothing to do. */
    private fun load(p: String) {
        val saved = E2eeVault.read(stateFile(p))
        client = when {
            saved != null -> MlsClient.restore(saved)
            switchOn -> MlsClient(p)
            else -> null
        }
        profile = p
        device = deviceFile(p).takeIf { it.exists() }?.readText()?.trim()?.ifBlank { null }
        save()
    }

    private fun save() { val c = client ?: return; E2eeVault.write(stateFile(profile!!), c.exportState()) }

    private fun cached(id: String): E2eePayload? = plain[id] ?: E2eeVault.read(msgFile(id))?.let { E2eePayloads.decode(it) }?.also { plain[id] = it }
    private fun remember(id: String, p: E2eePayload) { plain[id] = p; runCatching { E2eeVault.write(msgFile(id), E2eePayloads.encode(p)) } }

    // ---------- a chat ----------

    /** Brings a chat's group up to date: join from my Welcome, apply commits, add and remove phones, or start the group. Under [lock]. */
    private suspend fun prepare(conv: String, fresh: Boolean = false, retried: Boolean = false): Known {
        known[conv]?.let { k -> if (!fresh && System.currentTimeMillis() - k.at < 30_000) return k }
        val c = client
        val st = BackendE2ee.state(conv)
        val kind = known[conv]?.kind ?: Backend.conversation(conv)?.kind ?: "DIRECT"
        val members = known[conv]?.members?.takeIf { it.isNotEmpty() } ?: Backend.conversationMembers(conv).map { it.profileId }
        val me = profile; val dev = device
        fun done(chat: Chat, gid: String? = null) = Known(chat, gid, kind, members, System.currentTimeMillis()).also { known[conv] = it; chats[conv] = chat }
        if (st?.active == true) {
            val gidB64 = st.mlsGroupId!!; val gid = unb64(gidB64)
            if (c == null || me == null) return done(if (E2eeNative.available) Chat.WAITING else Chat.UNSUPPORTED)
            val log = BackendE2ee.handshakes(conv, gidB64)
            if (!c.hasGroup(gid)) {
                log.filter { it.kind == "WELCOME" && dev != null && dev in it.recipients }.maxByOrNull { it.epoch }?.let { w ->
                    runCatching { c.join(unb64(w.payload), members); save() }
                }
            }
            if (!c.hasGroup(gid)) return done(Chat.WAITING)
            applyCommits(c, gid, log, members)
            if (switchOn && dev != null) reconcile(conv, c, st, gid, members, dev)
            return done(Chat.ENCRYPTED, gidB64)
        }
        if (c == null || me == null || dev == null) return done(Chat.PLAIN)
        val others = members.filter { it != me }
        val kps = if (kind == "DIRECT" && switchOn) BackendE2ee.keyPackages(members) else emptyList()
        val peers = kps.filter { it.profileId != me }
        if (!E2eePolicy.canStart(kind, switchOn, E2eeNative.available, kps.any { it.deviceId == dev }, others.count { o -> peers.any { it.profileId == o } }, others.size)) return done(Chat.PLAIN)
        val start = runCatching { c.createGroup(peers.map { it.peer() }) }.getOrElse { return done(Chat.PLAIN) }
        return try {
            BackendE2ee.startGroup(conv, dev, b64(start.groupId), b64(start.welcome), peers.map { it.deviceId })
            c.confirm(start.groupId); save()
            done(Chat.ENCRYPTED, b64(start.groupId))
        } catch (e: CancellationException) { runCatching { c.abandon(start.groupId) }; save(); throw e
        } catch (e: Exception) {
            runCatching { c.abandon(start.groupId) }; save()
            if (errorCode(e) == "BK_E2EE_EXISTS" && !retried) prepare(conv, fresh = true, retried = true) else done(Chat.PLAIN)
        }
    }

    private fun DeviceKeyPackage.peer() = PeerKeyPackage(profileId, unb64(identityKey), unb64(keyPackage))

    /** Commits from my epoch on, in order. One that adds a stranger is refused by the core; the rest after it wait. */
    private fun applyCommits(c: MlsClient, gid: ByteArray, log: List<Handshake>, members: List<String>) {
        val from = runCatching { c.epoch(gid).toLong() }.getOrDefault(0)
        for (h in log.filter { it.kind == "COMMIT" && it.epoch >= from }.sortedBy { it.epoch }) {
            if (runCatching { c.processCommit(gid, unb64(h.payload), members) }.isFailure) break
        }
        save()
    }

    /** Adds phones in the directory that aren't in the group and removes members whose phone was retired, in one commit. */
    private suspend fun reconcile(conv: String, c: MlsClient, st: ConversationE2ee, gid: ByteArray, members: List<String>, dev: String, retried: Boolean = false) {
        if (dev !in st.mlsDevices) return
        val kps = BackendE2ee.keyPackages(members)
        val inGroup = c.members(gid)
        val add = kps.filter { k -> inGroup.none { it.identityKey.contentEquals(unb64(k.identityKey)) } }
        val remove = inGroup.filter { m -> !m.isMe && kps.none { unb64(it.identityKey).contentEquals(m.identityKey) } }
        if (add.isEmpty() && remove.isEmpty()) return
        val out = runCatching { c.commitChanges(gid, add.map { it.peer() }, remove.map { it.identityKey }) }.getOrElse { return }
        val gone = st.mlsDevices.filter { d -> kps.none { it.deviceId == d } }
        try {
            BackendE2ee.commit(conv, dev, st.mlsGroupId!!, out.fromEpoch.toLong(), b64(out.commit), out.welcome?.let(::b64), add.map { it.deviceId }, gone)
            c.confirm(gid); save()
        } catch (e: CancellationException) { runCatching { c.discard(gid) }; save(); throw e
        } catch (e: Exception) {
            runCatching { c.discard(gid) }; save()
            if (errorCode(e) == "BK_E2EE_EPOCH" && !retried) {
                val fresh = BackendE2ee.state(conv) ?: return
                applyCommits(c, gid, BackendE2ee.handshakes(conv, fresh.mlsGroupId ?: return), members)
                reconcile(conv, c, fresh, gid, members, dev, retried = true)
            }
        }
    }

    /** On opening a chat: set the group up (or join it) before the first message is read or sent. */
    suspend fun open(conv: String) { if (switchOn && E2eeNative.available) withContext(Dispatchers.IO) { runCatching { lock.withLock { prepare(conv, fresh = true) } } } }

    // ---------- reading ----------

    /** The rows the chat shows: envelopes decrypted (in order) or replaced by the fallback text; everything else unchanged. */
    suspend fun display(conv: String, rows: List<MessageRow>): List<MessageRow> {
        if (rows.none { E2eeEnvelope.isEnvelope(it.body) && it.deletedAt == null }) return rows
        return withContext(Dispatchers.IO) { lock.withLock {
            val k = runCatching { prepare(conv) }.getOrNull()
            var synced = false
            rows.map { m ->
                val env = E2eeEnvelope.unwrap(m.body)
                if (env == null || m.deletedAt != null) return@map m
                encryptedIds += m.id
                val p = cached(m.id) ?: decrypt(conv, k, m, env) ?: if (!synced && k?.groupId != null) {
                    synced = true; runCatching { prepare(conv, fresh = true) }.getOrNull()?.let { decrypt(conv, it, m, env) }
                } else null
                if (p != null) shown(m, p) else m.copy(body = fallbackText(), attachment = null, card = null)
            }
        } }
    }

    private fun decrypt(conv: String, k: Known?, m: MessageRow, env: ByteArray): E2eePayload? {
        val c = client ?: return null; val gid = k?.groupId ?: return null
        if (m.senderId == profile) return null
        val d = try { c.decrypt(unb64(gid), env) } catch (e: CryptoException) { return null } finally { save() }
        // The sender MLS authenticated must be the one the server says sent it.
        if (d.senderProfileId != m.senderId) return null
        val p = E2eePayloads.decode(d.plaintext) ?: return null
        remember(m.id, p)
        return p
    }

    private fun fallbackText() = Str.get(if (E2eeText.fallback(E2eeNative.available && client != null) == E2eeFallback.UPDATE) R.string.e2ee_fallback_update else R.string.e2ee_fallback_cant_read)

    private fun shown(m: MessageRow, p: E2eePayload) = m.copy(body = p.text, card = p.card?.json(), attachment = p.file?.json())

    // ---------- sending ----------

    /** Sends [text] encrypted when the chat is; null when it isn't (the caller sends it as today). Throws [NotReady] while the group is set up. */
    suspend fun sendText(conv: String, me: String, text: String, replyTo: String?): MessageRow? = send(conv, me, replyTo) { E2eePayload(text = text) }

    /** Encrypts and uploads [f] to chat-e2ee, then sends its key inside the message. False when the chat isn't encrypted. */
    suspend fun sendFile(conv: String, me: String, f: Picked, caption: String): Boolean = send(conv, me, null) {
        val sealed = E2eeFileCrypto.encrypt(f.bytes)
        val path = "$conv/${UUID.randomUUID()}.bin"
        BackendE2ee.upload(path, sealed.bytes)
        E2eePayload(text = caption, file = E2eeFile(path, f.name, f.mime, f.bytes.size.toLong(), key = b64(sealed.key), nonce = b64(sealed.nonce)))
    } != null

    private suspend fun send(conv: String, me: String, replyTo: String?, payload: suspend () -> E2eePayload): MessageRow? = withContext(Dispatchers.IO) { lock.withLock {
        // Switch off is the kill switch: readable text, as before, even in a chat encrypted earlier.
        if (!switchOn) return@withLock null
        val k = prepare(conv)
        if (!E2eePolicy.encryptOutgoing(k.chat != Chat.PLAIN, switchOn)) return@withLock null
        val c = client; val gid = k.groupId
        if (k.chat != Chat.ENCRYPTED || c == null || gid == null) throw NotReady()
        val p = payload()
        val ct = try { c.encrypt(unb64(gid), E2eePayloads.encode(p)) } finally { save() }
        val row = Backend.send(conv, me, E2eeEnvelope.wrap(ct), replyTo = replyTo)
        encryptedIds += row.id; remember(row.id, p)
        shown(row, p)
    } }

    // ---------- files and safety numbers ----------

    /** The decrypted bytes of an encrypted attachment (the row's attachment as [display] made it). */
    suspend fun fileBytes(path: String, key: String, nonce: String): ByteArray = withContext(Dispatchers.IO) {
        E2eeFileCrypto.decrypt(BackendE2ee.download(path), unb64(key), unb64(nonce))
    }

    /** The safety number with [other] in this chat, or null while the group isn't set up on this phone. */
    suspend fun safetyNumber(conv: String, other: String): String? = withContext(Dispatchers.IO) { lock.withLock {
        val c = client ?: return@withLock null; val me = profile ?: return@withLock null
        val gid = known[conv]?.groupId ?: runCatching { prepare(conv) }.getOrNull()?.groupId ?: return@withLock null
        val ms = runCatching { c.members(unb64(gid)) }.getOrNull() ?: return@withLock null
        val mine = ms.filter { it.isMe }.map { it.identityKey }; val theirs = ms.filter { it.profileId == other }.map { it.identityKey }
        if (mine.isEmpty() || theirs.isEmpty()) null else runCatching { com.bucks.crypto.safetyNumber(me, mine, other, theirs) }.getOrNull()
    } }

    /** After a report of a message is filed: attach what this phone decrypted (encrypted messages only). */
    suspend fun afterReport(kind: String, messageId: String, reportId: String?) {
        if (kind != "MESSAGE" || reportId == null || !isEncrypted(messageId)) return
        val text = plaintextOf(messageId) ?: return
        runCatching { BackendE2ee.attachReportText(reportId, text) }
    }
}
