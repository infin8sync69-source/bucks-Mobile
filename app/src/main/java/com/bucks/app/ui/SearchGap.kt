package com.bucks.app.ui

/**
 * Pure, framework-free classifier and draft builder for contextual invites when a search or
 * locality comes up empty. Kept Android-free so unit tests run directly on the JVM.
 *
 * Security & privacy invariants:
 *  - Never embeds phone numbers, emails, URLs, or malformed noise inside invite drafts.
 *  - Never echoes searched names in PEOPLE, CONTACTS, or EXPLORE drafts (prevents revealing
 *    whether a blocked, private, or minor account exists).
 *  - Distinguishes OFFLINE_NOW (registered locally, currently offline) from NO_LOCAL_SUPPLY.
 *  - Attribution-only links (`?ref=<shortCode_or_uuid>&role=<ROLE>&area=<area>`); no rewards.
 */
enum class SearchGapKind(val role: String) {
    AUTO_DRIVER("DRIVER"),
    CAB_DRIVER("DRIVER"),
    DRIVER("DRIVER"),
    DELIVERY_RIDER("RIDER"),
    SHOP("BUSINESS"),
    SERVICE_PRO("SERVICE"),
    ORGANIZATION("BUSINESS"),
    ASSET("BUSINESS"),
    JOB_EMPLOYER("BUSINESS"),
    PEOPLE("GENERAL"),
    EXPLORE("GENERAL"),
    COLD_AREA("GENERAL"),
}

data class SearchGap(
    val kind: SearchGapKind,
    val headline: String,
    val subtitle: String,
    val ctaLabel: String,
    val place: String,
    val sanitizedQuery: String? = null,
    val serviceKey: String = "",
    val canNotify: Boolean = false,
)

object SearchGapClassifier {
    private val EMAIL_RE = Regex("@")
    private val URL_RE = Regex("""https?://|www\.""", RegexOption.IGNORE_CASE)
    private val DIGIT_RUN_RE = Regex("""\d""")
    private val REPEAT_CHAR_RE = Regex("""(.)\1{3,}""")
    private val LETTER_RE = Regex("""\p{L}""")
    private val SPACE_RE = Regex("""\s+""")

    private val AUTO_WORDS = Regex("""\b(auto|autos|rickshaw|autorickshaw|tuk)\b""", RegexOption.IGNORE_CASE)
    private val CAB_WORDS = Regex("""\b(cab|cabs|taxi|taxis)\b""", RegexOption.IGNORE_CASE)
    private val DELIVERY_WORDS = Regex("""\b(delivery|rider|riders|courier|parcel|pickup)\b""", RegexOption.IGNORE_CASE)
    private val SERVICE_WORDS = Regex(
        """\b(plumber|plumbing|electrician|electrical|carpenter|painter|mason|mechanic|tutor|tuition|cleaner|cleaning|tailor|barber|salon|doctor|clinic|repair|welder|maid|cook|nurse|driver|ac|ro|wifi)\b""",
        RegexOption.IGNORE_CASE
    )
    private val SHOP_SERVICES = setOf("FOOD", "GROCERY", "VEGETABLES", "MEAT", "SHOPPING", "BAKERY", "PHARMACY")

    fun cleanArea(raw: String?): String {
        val part = raw.orEmpty().substringBefore(',').trim().replace(SPACE_RE, " ")
        return if (part.isBlank()) "your area" else part.take(36)
    }

    /** Returns a safe, human-readable query snippet for copy, or null if noisy/private. */
    fun sanitizeQuery(raw: String?): String? {
        val t = raw.orEmpty().trim().replace(SPACE_RE, " ")
        if (t.length < 2 || t.length > 32) return null
        if (EMAIL_RE.containsMatchIn(t) || URL_RE.containsMatchIn(t)) return null
        if ('/' in t || ':' in t) return null
        if (DIGIT_RUN_RE.findAll(t).count() >= 4) return null
        if (LETTER_RE.findAll(t).count() < 2) return null
        if (REPEAT_CHAR_RE.containsMatchIn(t.lowercase())) return null
        return t
    }

    fun classify(
        query: String = "",
        surface: String = "SEARCH",
        kindFilter: String? = null,
        serviceKey: String? = null,
        serviceLabel: String? = null,
        jobTypeLabel: String? = null,
        readinessState: String? = null,
        registeredCount: Int = 0,
        area: String? = null,
    ): SearchGap {
        val place = cleanArea(area)
        val offline = readinessState == "OFFLINE_NOW" && registeredCount > 0
        val sKey = serviceKey.orEmpty().trim().uppercase()

        if (surface == "PEOPLE") {
            return SearchGap(
                kind = SearchGapKind.PEOPLE,
                headline = "Can't find them on Bucks?",
                subtitle = "Invite a friend to join and sync using their Bucks ID.",
                ctaLabel = "Invite a friend",
                place = place,
            )
        }
        if (surface == "CONTACTS") {
            return SearchGap(
                kind = SearchGapKind.PEOPLE,
                headline = "No matching Bucks contacts",
                subtitle = "Send an invite link so they can join you on Bucks.",
                ctaLabel = "Invite a friend",
                place = place,
            )
        }
        if (surface == "EXPLORE") {
            return SearchGap(
                kind = SearchGapKind.EXPLORE,
                headline = "No posts or creators yet",
                subtitle = "Invite friends and local creators to share moments near $place.",
                ctaLabel = "Invite creators",
                place = place,
            )
        }
        if (surface == "JOBS") {
            val jt = jobTypeLabel?.trim()?.lowercase()?.takeIf { it.isNotEmpty() }
            return SearchGap(
                kind = SearchGapKind.JOB_EMPLOYER,
                headline = if (jt != null) "No $jt jobs in $place yet" else "No open jobs in $place yet",
                subtitle = "Know a local shop or employer hiring? Invite them to post free on Bucks.",
                ctaLabel = "Invite an employer",
                place = place,
            )
        }
        if (surface == "DELIVERY") {
            return SearchGap(
                kind = SearchGapKind.DELIVERY_RIDER,
                headline = if (offline) "$registeredCount delivery ${if (registeredCount == 1) "rider" else "riders"} nearby, offline now"
                else "No delivery riders in $place yet",
                subtitle = if (offline) "Order for pickup or invite more riders so deliveries stay fast."
                else "Invite a local rider with a bike or scooter — 0% commission.",
                ctaLabel = if (offline) "Invite more riders" else "Invite a delivery rider",
                place = place,
                serviceKey = sKey,
            )
        }

        val safeQ = sanitizeQuery(query)
        val kind = when {
            surface == "RIDE" && kindFilter == "AUTO" -> SearchGapKind.AUTO_DRIVER
            surface == "RIDE" && kindFilter == "CAB" -> SearchGapKind.CAB_DRIVER
            surface == "RIDE" -> SearchGapKind.DRIVER
            safeQ != null && AUTO_WORDS.containsMatchIn(safeQ) -> SearchGapKind.AUTO_DRIVER
            safeQ != null && CAB_WORDS.containsMatchIn(safeQ) -> SearchGapKind.CAB_DRIVER
            safeQ != null && DELIVERY_WORDS.containsMatchIn(safeQ) -> SearchGapKind.DELIVERY_RIDER
            kindFilter == "DRIVERS" -> SearchGapKind.DRIVER
            kindFilter == "PROS" || kindFilter == "LOCAL_SERVICES" -> SearchGapKind.SERVICE_PRO
            kindFilter == "SHOPS" -> SearchGapKind.SHOP
            kindFilter == "COMPANIES" || kindFilter == "COMMUNITY" || kindFilter == "INSTITUTIONS" -> SearchGapKind.ORGANIZATION
            kindFilter == "ASSETS" -> SearchGapKind.ASSET
            safeQ != null && SERVICE_WORDS.containsMatchIn(safeQ) -> SearchGapKind.SERVICE_PRO
            sKey.isNotEmpty() -> if (sKey in SHOP_SERVICES) SearchGapKind.SHOP else SearchGapKind.SERVICE_PRO
            safeQ != null -> SearchGapKind.SHOP
            else -> SearchGapKind.COLD_AREA
        }

        return when (kind) {
            SearchGapKind.AUTO_DRIVER -> SearchGap(
                kind = kind,
                headline = if (offline) "$registeredCount ${if (registeredCount == 1) "auto" else "autos"} registered nearby, none online"
                else "No autos in $place yet",
                subtitle = if (offline) "Try again shortly, or invite another local auto driver."
                else "Know a local auto driver? Invite them — 0% commission, direct UPI.",
                ctaLabel = if (offline) "Invite more autos" else "Invite an auto driver",
                place = place,
                serviceKey = sKey,
            )
            SearchGapKind.CAB_DRIVER -> SearchGap(
                kind = kind,
                headline = if (offline) "$registeredCount ${if (registeredCount == 1) "cab" else "cabs"} registered nearby, none online"
                else "No cabs in $place yet",
                subtitle = if (offline) "Try again shortly, or invite another local cab driver."
                else "Know a local cab driver? Invite them — 0% commission, direct UPI.",
                ctaLabel = if (offline) "Invite more cabs" else "Invite a cab driver",
                place = place,
                serviceKey = sKey,
            )
            SearchGapKind.DRIVER -> SearchGap(
                kind = kind,
                headline = if (offline) "$registeredCount ${if (registeredCount == 1) "driver" else "drivers"} registered nearby, none online"
                else "No drivers in $place yet",
                subtitle = if (offline) "Try again shortly, or invite more local drivers."
                else "Invite an auto or cab driver near $place — 0% commission.",
                ctaLabel = if (offline) "Invite more drivers" else "Invite a driver",
                place = place,
                serviceKey = sKey,
            )
            SearchGapKind.DELIVERY_RIDER -> SearchGap(
                kind = kind,
                headline = if (offline) "$registeredCount delivery ${if (registeredCount == 1) "rider" else "riders"} nearby, offline now"
                else "No delivery riders in $place yet",
                subtitle = if (offline) "Invite more local riders so deliveries stay fast."
                else "Invite a rider with a bike or scooter — they keep 100% of delivery fees.",
                ctaLabel = if (offline) "Invite more riders" else "Invite a delivery rider",
                place = place,
                serviceKey = sKey,
            )
            SearchGapKind.SERVICE_PRO -> {
                val label = serviceLabel?.trim()?.takeIf { it.isNotEmpty() } ?: safeQ
                val shortLabel = label?.takeIf { it.length <= 16 }?.lowercase()
                SearchGap(
                    kind = kind,
                    headline = if (label != null) "No “$label” listed in $place yet" else "No local services in $place yet",
                    subtitle = "Invite a local professional to join free — 0% commission.",
                    ctaLabel = if (shortLabel != null) "Invite a $shortLabel" else "Invite a local pro",
                    place = place,
                    sanitizedQuery = safeQ ?: serviceLabel?.let(::sanitizeQuery),
                    serviceKey = sKey,
                    canNotify = safeQ != null,
                )
            }
            SearchGapKind.ORGANIZATION -> SearchGap(
                kind = kind,
                headline = if (safeQ != null) "No results for “$safeQ” in $place yet" else "No organizations in $place yet",
                subtitle = "Invite a local company, group or institution to list free on Bucks.",
                ctaLabel = "Invite an organization",
                place = place,
                sanitizedQuery = safeQ,
                serviceKey = sKey,
                canNotify = safeQ != null,
            )
            SearchGapKind.ASSET -> SearchGap(
                kind = kind,
                headline = if (safeQ != null) "No listings for “$safeQ” in $place yet" else "No rentals or properties in $place yet",
                subtitle = "Know an owner or seller? Invite them to list free on Bucks.",
                ctaLabel = "Invite an owner",
                place = place,
                sanitizedQuery = safeQ,
                serviceKey = sKey,
                canNotify = safeQ != null,
            )
            SearchGapKind.SHOP -> SearchGap(
                kind = kind,
                headline = if (safeQ != null) "No results for “$safeQ” in $place yet" else "No shops listed in $place yet",
                subtitle = "Know a local shop that sells this? Invite them free — 0% commission.",
                ctaLabel = "Invite a shop",
                place = place,
                sanitizedQuery = safeQ,
                serviceKey = sKey,
                canNotify = safeQ != null,
            )
            SearchGapKind.COLD_AREA -> SearchGap(
                kind = kind,
                headline = "Bucks is just getting started in $place",
                subtitle = "Invite a neighbour, local shop or driver to help open up $place.",
                ctaLabel = "Invite to Bucks",
                place = place,
            )
            SearchGapKind.PEOPLE, SearchGapKind.EXPLORE, SearchGapKind.JOB_EMPLOYER -> SearchGap(
                kind = kind,
                headline = "Can't find them on Bucks?",
                subtitle = "Invite them to join Bucks near $place.",
                ctaLabel = "Invite a friend",
                place = place,
            )
        }
    }

    /** Builds a clean attribution link (uses shortCode unless full UUID is explicitly opted in). */
    fun referralLink(
        role: String,
        area: String,
        shortCode: String = "",
        uuid: String = "",
        includeUuid: Boolean = false,
        serviceKey: String = "",
        fallbackUrl: String = "",
    ): String {
        val ref = if (includeUuid && uuid.isNotBlank()) uuid.trim().lowercase()
        else shortCode.trim().replace(" ", "").uppercase().ifBlank { uuid.trim().lowercase() }
        if (ref.isBlank()) return fallbackUrl.ifBlank { "https://bucks.app/join" }
        val encArea = area.trim().take(32).replace(" ", "+").replace("&", "")
        return buildString {
            append("https://bucks.app/join?ref=").append(ref)
            append("&role=").append(role.trim().uppercase().ifBlank { "GENERAL" })
            if (serviceKey.isNotBlank()) append("&service=").append(serviceKey.trim().uppercase())
            if (encArea.isNotBlank() && encArea != "your+area") append("&area=").append(encArea)
        }
    }

    fun buildDraft(
        gap: SearchGap,
        shortCode: String = "",
        uuid: String = "",
        includeUuid: Boolean = false,
        fallbackUrl: String = "",
    ): String {
        val lead = when (gap.kind) {
            SearchGapKind.AUTO_DRIVER -> "People in ${gap.place} are looking for autos on Bucks. Join free — keep 100% of your fare (0% commission) with direct UPI payment."
            SearchGapKind.CAB_DRIVER -> "People in ${gap.place} are looking for cabs on Bucks. Join free — keep 100% of your fare (0% commission) with direct UPI payment."
            SearchGapKind.DRIVER -> "People in ${gap.place} are looking for rides on Bucks. Add your auto or cab free — 0% commission and direct UPI payment."
            SearchGapKind.DELIVERY_RIDER -> "Bucks needs delivery riders near ${gap.place}. Use your bike or scooter, go online anytime, and keep 100% of your delivery fee."
            SearchGapKind.SHOP -> {
                val q = gap.sanitizedQuery
                if (q != null) "People in ${gap.place} are searching for \"$q\" on Bucks. List your shop or service free — 0% commission."
                else "List your shop free on Bucks in ${gap.place} — 0% commission and keep 100% of your orders."
            }
            SearchGapKind.SERVICE_PRO -> {
                val q = gap.sanitizedQuery
                if (q != null) "People in ${gap.place} are looking for $q on Bucks. Create your free service profile — 0% commission."
                else "People in ${gap.place} are looking for local pros on Bucks. List your service free — 0% commission."
            }
            SearchGapKind.ORGANIZATION -> "List your company, group or institution free on Bucks in ${gap.place} so locals can discover you."
            SearchGapKind.ASSET -> "Have a property, rental or asset near ${gap.place}? List it free on Bucks with 0% commission."
            SearchGapKind.JOB_EMPLOYER -> "Hiring in ${gap.place}? Post jobs free on Bucks and reach locals nearby."
            SearchGapKind.PEOPLE -> "Hey! I'm on Bucks for local shops, food, rides & updates in ${gap.place}. Join so we can sync and chat."
            SearchGapKind.EXPLORE -> "Share moments, videos and local updates on Bucks in ${gap.place}. Join and sync with me!"
            SearchGapKind.COLD_AREA -> "I'm on Bucks — local shops, food, rides & services in ${gap.place}, run by locals with 0% commission. Join me!"
        }
        val link = referralLink(
            role = gap.kind.role,
            area = gap.place,
            shortCode = shortCode,
            uuid = uuid,
            includeUuid = includeUuid,
            serviceKey = gap.serviceKey,
            fallbackUrl = fallbackUrl,
        )
        val idBlock = buildString {
            val cleanCode = shortCode.trim()
            if (cleanCode.isNotEmpty()) append("Referral ID: ").append(cleanCode)
            if (includeUuid && uuid.isNotBlank()) {
                if (isNotEmpty()) append('\n')
                append("UUID: ").append(uuid.trim().lowercase())
            }
        }
        return buildString {
            append(lead)
            append("\n\n")
            if (idBlock.isNotEmpty()) append(idBlock).append('\n')
            append("Join here: ").append(link)
        }
    }
}
