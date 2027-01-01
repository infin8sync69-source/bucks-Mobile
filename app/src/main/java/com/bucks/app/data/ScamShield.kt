package com.bucks.app.data

import java.text.Normalizer

/*
 * Social wave 1, Brief 4 (docs/SOCIAL_WAVE.md): Scam Shield. A pure, on-device check of an incoming chat message. It never calls the
 * network, never logs or stores the text, and never blocks anyone: the chat shows a quiet banner and the person decides.
 *
 * The same rules live in ios/Sources/BucksCore/ScamShield.swift, and both apps run the same cases from
 * testdata/scam_shield_vectors.json. Change both files together. Patterns are ported from supabase/functions/assistant/redact.ts.
 *
 * The signal is being *asked* for an OTP, PIN or card number, not receiving one: "Your OTP is 4821, do not share it" is a normal
 * notice, "send me the OTP" is not. Ordinary payment talk ("my UPI is ravi@okaxis", "I paid ₹500 on GPay") is never flagged.
 */
object ScamShield {
    /** The settings row that turns the banner on (value 1). Missing = off. */
    const val SWITCH = "scam_shield_on"
    val on get() = Features.has(SWITCH)

    /** Why a message looks like a scam. [code] is what the shared test vectors name. */
    enum class Reason(val code: String) {
        PIN_TO_RECEIVE("pin_to_receive"), UPI_LINK("upi_link"), OTP("otp"), PIN("pin"), CARD("card"),
        UPI_PRESSURE("upi_pressure"), LOOKALIKE_LINK("lookalike_link"), SHORT_LINK("short_link");
        /** A warning about a link rather than about sharing a code. */
        val isLink get() = this == LOOKALIKE_LINK || this == SHORT_LINK
    }

    /** Null for an ordinary message, else the strongest reason it looks like a scam. */
    fun check(body: String?): Reason? {
        if (body.isNullOrBlank()) return null
        val t = normalize(body)
        val flat = t.replace('\n', ' ')
        val sentences = t.replace(OTP_DOTTED, "otp").split(SENTENCE).filter { it.isNotBlank() }.map { " " + it.trim() + " " }
        val pinAsked = sentences.any { asked(it, PIN_NOUN) }
        val receiveSentence = sentences.any { PIN_NOUN.containsMatchIn(it) && RECEIVE_STRICT.containsMatchIn(it) && !NEGATION_WORD.containsMatchIn(it) }
        if ((pinAsked && RECEIVE_BROAD.containsMatchIn(flat)) || receiveSentence) return Reason.PIN_TO_RECEIVE
        if (UPI_LINK.containsMatchIn(flat)) return Reason.UPI_LINK
        if (sentences.any { asked(it, OTP_NOUN, entry = false) && !HANDOVER.containsMatchIn(it) }) return Reason.OTP
        if (pinAsked) return Reason.PIN
        if (sentences.any { asked(it, CARD_NOUN) }) return Reason.CARD
        if (UPI_ID.containsMatchIn(flat) && PRESSURE.containsMatchIn(flat)) return Reason.UPI_PRESSURE
        if (lookalike(flat)) return Reason.LOOKALIKE_LINK
        if (SHORTENER.containsMatchIn(flat)) return Reason.SHORT_LINK
        return null
    }

    // ---------------------------------------------------------------- text

    private val DIGIT_ZEROS = intArrayOf(0x0660, 0x06f0, 0x0966, 0x09e6, 0x0a66, 0x0ae6, 0x0b66, 0x0be6, 0x0c66, 0x0ce6, 0x0d66, 0xff10)

    /** Script forms that look the same but are spelt differently: Malayalam chillu letters become letter + virama. NFC first. */
    internal fun script(s: String): String {
        val n = Normalizer.normalize(s, Normalizer.Form.NFC)
        val b = StringBuilder(n.length + 8)
        for (ch in n) when (ch) {
            '\u0d7a' -> b.append("\u0d23\u0d4d"); '\u0d7b' -> b.append("\u0d28\u0d4d"); '\u0d7c' -> b.append("\u0d30\u0d4d")
            '\u0d7d' -> b.append("\u0d32\u0d4d"); '\u0d7e' -> b.append("\u0d33\u0d4d")
            '\u200b', '\u200c', '\u200d', '\u2060', '\ufeff' -> {}
            else -> b.append(ch)
        }
        return b.toString()
    }

    /** Lower case, ASCII digits, one kind of space and apostrophe, one spelling per script. */
    internal fun normalize(s: String): String {
        val b = StringBuilder(s.length)
        for (ch in script(s)) {
            val c = ch.code
            val zero = DIGIT_ZEROS.firstOrNull { c >= it && c <= it + 9 }
            when {
                zero != null -> b.append('0' + (c - zero))
                ch == '\n' || ch == '\r' -> b.append('\n')
                ch == '\u2019' || ch == '\u2018' || ch == '`' -> b.append('\'')
                ch.isWhitespace() || ch == '\u00a0' || ch == '\u202f' -> b.append(' ')
                else -> b.append(ch)
            }
        }
        return b.toString().lowercase().replace(SPACES, " ")
    }

    private fun rx(p: String) = Regex(script(p))

    private val SPACES = Regex(" {2,}")
    private val OTP_DOTTED = Regex("""(?<![a-z0-9])o\.t\.p\.?""")
    private val SENTENCE = Regex("""[.!?\n\u0964\u0965;]+""")

    // ---------------------------------------------------------------- what is asked for

    private val OTP_NOUN = rx("""(?:(?<![a-z0-9])(?:otp|otps|one[ -]?time[ -]?password|verification code|security code|login code|(?:4|6|four|six)[ -]?digit (?:code|otp|number))(?![a-z0-9])|ओटीपी|ओ टी पी|ஓடிபி|ஓ டி பி|ఓటిపి|ఓటీపీ|ಒಟಿಪಿ|ಓಟಿಪಿ|ഒടിപി|ഓടിപി|ওটিপি|ও টি পি)""")
    private val PIN_NOUN = rx("""(?:(?<![a-z0-9])(?<!location )(?<!map )(?<!drop a )(?<!a )(?:(?:upi|atm|debit card|credit card|card|bank|transaction)[ -]?)?(?:m-?)?pin(?! ?code| (?:location|point|drop))(?![a-z0-9])|(?<![a-z0-9])(?:passcode|(?:net ?banking|bank|upi|login) password)(?![a-z0-9])|पिन(?![\u0900-\u097f]| कोड)|(?:யுபிஐ |ஏடிஎம் )பின்|பின் (?:நம்பர்|எண்)|పిన్(?!ని| కోడ్)|ಪಿನ್(?! ಕೋಡ್)|പിൻ(?![\u0d00-\u0d7f])|পিন(?![\u0980-\u09ff]| কোড))""")
    private val CARD_NOUN = rx("""(?:(?<![a-z0-9])(?:cvv|cvv2|cvc|(?:debit |credit |atm )?card (?:number|no|details|detail|ka number|ke number)|expiry date)(?![a-z0-9])|कार्ड (?:नंबर|नम्बर|डिटेल)|सीवीवी|கார்டு (?:எண்|நம்பர்)|కార్డ్ (?:నంబర్|వివరాలు)|ಕಾರ್ಡ್ (?:ನಂಬರ್|ಸಂಖ್ಯೆ)|കാർഡ് (?:നമ്പർ|വിവരങ്ങൾ)|কার্ড (?:নম্বর|নাম্বার))""")

    /** Asking verbs, in either order with the noun: "send the OTP", "OTP bhejo", "ஓடிபியை அனுப்புங்கள்". */
    private const val VERBS_LATIN = """send|share|tell|give|enter|type|forward|provide|submit|read out|reply with|fill in|key in|bhejo|bhej do|bhej de|bhejdo|bhejde|bhejiye|bhej dijiye|batao|bata do|batado|bata de|batade|bataiye|batayiye|bata dijiye|bolo|bol do|de do|dedo|de de|dijiye|daalo|dalo|daal do|daldo|dal do|daliye|daaliye|daalein|dalein|daal dijiye|share karo|share kar do|share kijiye|send karo|send kar do|send kijiye|enter karo|enter kar do|enter kijiye|type karo|type kar do|forward karo|kya aaya|kya aya|kitna aaya|sollunga|sollungal|anuppunga|kudunga|cheppandi|pampandi|heli|kalisi|kalsi|parayu|paranju tharu|ayakku|ayachu tharu|bolun|pathao"""
    private const val VERBS_INDIC = """भेजो|भेज दो|भेज दें|भेज दीजिए|भेजें|भेजिए|भेजिये|बताओ|बता दो|बता दें|बता दीजिए|बताएं|बताएँ|बताइए|बताइये|बोलो|दे दो|दे दें|दीजिए|दीजिये|डालो|डालें|डालिए|डाल दो|डाल दें|शेयर करो|शेयर करें|शेयर कीजिए|शेयर कर दो|साझा करें|साझा करो|दर्ज करें|दर्ज करो|एंटर करें|एंटर करो|एंटर कीजिए|टाइप करें|அனுப்புங்கள்|அனுப்புங்க|அனுப்பவும்|அனுப்பு|சொல்லுங்கள்|சொல்லுங்க|சொல்லவும்|சொல்லு|கூறுங்கள்|கூறவும்|பகிருங்கள்|பகிரவும்|கொடுங்கள்|கொடுங்க|கொடு|தாருங்கள்|உள்ளிடவும்|உள்ளிடுங்கள்|ஷேர் பண்ணுங்க|ஷேர் செய்யவும்|ஷேர் செய்யுங்கள்|పంపించండి|పంపండి|చెప్పండి|ఇవ్వండి|ఇచ్చేయండి|షేర్ చేయండి|షేర్ చెయ్యండి|ఎంటర్ చేయండి|నమోదు చేయండి|ಕಳುಹಿಸಿ|ಕಳಿಸಿ|ಹೇಳಿ|ಕೊಡಿ|ಶೇರ್ ಮಾಡಿ|ಹಂಚಿಕೊಳ್ಳಿ|ನಮೂದಿಸಿ|ಎಂಟರ್ ಮಾಡಿ|ತಿಳಿಸಿ|അയച്ചു തരൂ|അയച്ചുതരൂ|അയക്കൂ|അയയ്ക്കൂ|പറഞ്ഞു തരൂ|പറഞ്ഞുതരൂ|പറയൂ|തരൂ|ഷെയർ ചെയ്യൂ|നൽകൂ|കൊടുക്കൂ|എന്റർ ചെയ്യൂ|পাঠিয়ে দিন|পাঠিয়ে দাও|পাঠাও|পাঠান|বলে দিন|বলে দাও|বলুন|বলো|দিয়ে দিন|দিয়ে দাও|শেয়ার করুন|শেয়ার করো|জানান|লিখুন"""
    /** Only before the noun: "what is the OTP". */
    private const val VERBS_PRE = """what is|what's|whats|wat is|what was"""
    private val VERB = rx("""(?<![a-z0-9'])(?:$VERBS_PRE|$VERBS_LATIN)(?![a-z0-9'])|(?<![\u0900-\u0dff])(?:$VERBS_INDIC)(?![\u0900-\u0dff])""")
    private val VERB_PRE_ONLY = Regex("""^(?:$VERBS_PRE)$""")
    /** Typing a code into an app is what an OTP is for, so these ask only for a PIN or card ("enter your PIN", "pin daalo"). */
    private val VERB_ENTRY = rx("""^(?:enter|type|fill in|key in|daalo|dalo|daal do|daldo|dal do|daliye|daaliye|daalein|dalein|daal dijiye|enter karo|enter kar do|enter kijiye|type karo|type kar do|डालो|डालें|डालिए|डाल दो|डाल दें|दर्ज करें|दर्ज करो|एंटर करें|एंटर करो|एंटर कीजिए|टाइप करें|உள்ளிடவும்|உள்ளிடுங்கள்|ఎంటర్ చేయండి|నమోదు చేయండి|ನಮೂದಿಸಿ|ಎಂಟರ್ ಮಾಡಿ|എന്റർ ചെയ്യൂ|লিখুন)$""")
    /** "Share the OTP with the delivery partner": handing a delivery or ride code over at the door, not to the sender. */
    private val HANDOVER = Regex("""(?<![a-z0-9])with (?:the |your |our )?(?:delivery (?:partner|agent|boy|person|executive)|driver|rider|captain)(?![a-z0-9])""")
    /** Words that may sit between a verb and its noun: "send me the 6 digit OTP". */
    private const val FILLER = """me|us|him|her|them|your|ur|yr|the|that|this|my|a|an|it|its|you|received|got|just|please|pls|plz|quickly|fast|now|back|over|here|jaldi|mujhe|hume|humein|hamein|bhi|wo|woh|vo|new|same|correct|sms|aaya|hua|to|mere|apna|apni|4|6|four|six|digit|number|code"""
    private val NEG_BEFORE = rx("""(?:^|[^a-z0-9'\u0900-\u0dff])(?:don't|dont|do not|never|not|no need to|mat|na|nahi|nahin|kabhi|kabhi bhi|मत|न|ना|नहीं|कभी|কখনো|কখনও)(?: [^ ,]+)? ?$""")
    private val NEG_AFTER = rx("""^ ?(?:mat|nahi|nahin|मत|नहीं|வேண்டாம்|வேணாம்|கூடாது|వద్దు|ಬೇಡ|വേണ്ട|না)(?![a-z0-9\u0900-\u0dff])""")
    private val FIRST_PERSON = Regex("""(?:^|[^a-z0-9'])(?:i|i'll|ill|i will|i'd|i can|i'm|im|i am|i have|i've|we|we'll|we will|we can|let me|lemme|will|shall|did you|have you|did u|you already)(?: (?:just|also|now|soon|then|later|definitely|surely|quickly|again))? ?$""")
    private val nounFirst = HashMap<Regex, Regex>(); private val verbFirst = HashMap<Regex, Regex>()

    /** True when [s] (one sentence, padded with spaces) asks the reader for [noun]. */
    private fun asked(s: String, noun: Regex, entry: Boolean = true): Boolean {
        if (!noun.containsMatchIn(s)) return false
        val after = verbFirst.getOrPut(noun) { Regex("""^(?:[ ,:\-]+(?:$FILLER)(?![a-z0-9])){0,5}[ ,:\-]*(?:${noun.pattern})""") }
        val before = nounFirst.getOrPut(noun) { Regex("""(?:${noun.pattern})[^ ,:\-]*(?:[ ,:\-]+[^ ,:\-]+){0,4}[ ,:\-]*$""") }
        for (v in VERB.findAll(s)) {
            val head = s.substring(0, v.range.first); val tail = s.substring(v.range.last + 1)
            if (!entry && VERB_ENTRY.matches(v.value)) continue
            if (NEG_BEFORE.containsMatchIn(head) || NEG_AFTER.containsMatchIn(tail) || FIRST_PERSON.containsMatchIn(head)) continue
            if (after.containsMatchIn(tail)) return true
            if (!VERB_PRE_ONLY.matches(v.value) && before.containsMatchIn(head)) return true
        }
        return false
    }

    // ---------------------------------------------------------------- receiving money never needs a PIN

    private val RECEIVE_STRICT = rx("""(?<![a-z0-9])(?:to receive|for receiving|receiving (?:the )?(?:money|payment|amount)|receive (?:the |your |a )?(?:money|payment|amount|funds|refund|cashback|prize|reward|rs|inr)|to get (?:the |your )?(?:money|payment|amount|refund|cashback|prize|reward)|to claim|to accept (?:the )?(?:money|payment)|paise (?:lene|paane|milne|receive)|lene ke liye|paane ke liye|milne ke liye|receive karne)(?![a-z0-9])|receive (?:the |your |a )?₹|पाने के लिए|प्राप्त करने|पैसे लेने|பணம் பெற|பெறுவதற்கு|பெற்றுக்கொள்ள|పొందడానికి|స్వీకరించడానికి|ಪಡೆಯಲು|ಸ್ವೀಕರಿಸಲು|ലഭിക്കാൻ|സ്വീകരിക്കാൻ|টাকা পেতে|গ্রহণ করতে""")
    private val RECEIVE_BROAD = rx("""(?:${RECEIVE_STRICT.pattern})|(?<![a-z0-9])(?:refund|cashback|cash back|prize|reward|lottery|you have won|you won|credited|milenge|milega|aa jayenge|aa jaenge|aa jayega)(?![a-z0-9])|मिलेंगे|मिलेगा|रिफंड|कैशबैक|इनाम|लॉटरी""")
    private val NEGATION_WORD = rx("""(?<![a-z0-9'])(?:never|not|no|don't|doesn't|dont|doesnt|isn't|bina|nahi|nahin|mat)(?![a-z0-9'])|कभी|नहीं|बिना|मत|வேண்டாம்|தேவையில்லை|అవసరం లేదు|ಅಗತ್ಯವಿಲ್ಲ|ആവശ്യമില്ല|লাগে না|দরকার নেই""")

    // ---------------------------------------------------------------- UPI

    private val UPI_LINK = Regex("""(?<![a-z0-9])(?:upi|tez|gpay|phonepe|paytmmp|paytm|bhim|credpay)://""")
    /** name@bank, not name@domain.tld (an e-mail address). */
    private val UPI_ID = Regex("""(?<![a-z0-9._-])[a-z0-9][a-z0-9._-]{1,63}@[a-z][a-z0-9]{1,30}(?![a-z0-9@]|\.[a-z])""")
    private val PRESSURE = rx("""(?<![a-z0-9])(?:urgent|urgently|immediately|within [0-9]+ ?(?:min|mins|minutes|hour|hours|hrs)|approve|collect request|payment request|accept (?:the |my |this )?request|request (?:bheja|bheji|bhej|sent)|refund|cashback|cash back|prize|lottery|won(?!')|winner|reward|kyc|blocked|block ho|suspended|suspend|penalty|arrest|police|customs|verify|verification|turant|warna|varna|nahi to)(?![a-z0-9])|तुरंत|वरना|इनाम|रिफंड|कैशबैक|लॉटरी|ब्लॉक|केवाईसी|அவசரம்|உடனே|వెంటనే|ತಕ್ಷಣ|ഉടനെ|এখনই|জরুরি""")

    // ---------------------------------------------------------------- links

    private val SHORTENER = Regex("""(?<![a-z0-9.-])(?:bit\.ly|tinyurl\.com|goo\.gl|rb\.gy|cutt\.ly|is\.gd|ow\.ly|shorturl\.at|tiny\.cc|t\.ly|v\.gd|s\.id|bl\.ink|rebrand\.ly|short\.gy|shorte\.st|adf\.ly|t\.co|tny\.im|qrco\.de|shrtco\.de|surl\.li|urlz\.fr|clck\.ru|tiny\.one|u\.to)/[a-z0-9]""")
    private val HOST = Regex("""(?<![\p{L}\p{M}0-9@._-])(https?://)?((?:[\p{L}\p{M}0-9-]+\.)+[\p{L}\p{M}][\p{L}\p{M}0-9-]*)""")
    private val IP_LINK = Regex("""https?://[0-9]{1,3}(?:\.[0-9]{1,3}){3}(?![0-9])""")
    private val EMAIL_NAME = Regex("""^[a-z0-9._-]*@""")
    private val ASCII_TLD = Regex("""^[a-z]{2,}$""")
    private val MIXED_SCRIPT = Regex("""[a-z].*[\u0370-\u03ff\u0400-\u052f]|[\u0370-\u03ff\u0400-\u052f].*[a-z]""")
    private val KNOWN_TLDS = setOf("com", "in", "net", "org", "co", "io", "app", "help", "xyz", "top", "info", "online", "site", "link", "click", "live",
        "me", "ly", "cc", "tk", "ml", "ga", "cf", "gq", "pw", "biz", "pro", "club", "fun", "store", "shop", "support", "services", "vip", "buzz",
        "icu", "cfd", "sbs", "win", "loan", "monster", "quest", "cyou", "rest", "cam", "ws", "su", "us", "uk", "dev", "ai", "pay", "money", "bank",
        "finance", "sbi", "bike", "gov", "today", "space", "website", "tech", "digital", "page", "care", "center", "cloud", "email", "id", "to", "gd", "gl", "gy", "at")
    private val SUSPICIOUS_TLDS = setOf("xyz", "top", "click", "site", "online", "vip", "buzz", "icu", "cfd", "sbs", "tk", "ml", "ga", "cf", "gq", "pw",
        "loan", "win", "monster", "quest", "cyou", "rest", "cam", "link", "help", "support", "live", "info", "biz", "club", "fun", "services", "today")
    private val PHISH_WORDS = setOf("kyc", "refund", "reward", "rewards", "cashback", "lottery", "prize", "claim", "verify", "verification", "bonus", "gift", "winner", "update", "unblock", "login", "secure")
    /** Official domains (and their subdomains) a brand name may appear in. */
    private val OFFICIAL = listOf("bucks.app", "paytm.com", "paytm.in", "paytm.me", "paytmbank.com", "paytmmall.com", "paytmmoney.com", "phonepe.com", "phon.pe", "google.com", "google.co.in", "gpay.app.goo.gl",
        "googleusercontent.com", "googleapis.com", "bhimupi.org.in", "npci.org.in", "sbi", "sbi.co.in", "onlinesbi.sbi", "hdfcbank.com", "hdfc.com",
        "icicibank.com", "axisbank.com", "axisbank.co.in", "kotak.com", "yesbank.in", "pnbindia.in", "canarabank.com", "airtel.in", "airtel.com", "jio.com",
        "rbi.org.in", "irctc.co.in", "irctctourism.com", "whatsapp.com", "whatsapp.net", "swiggy.com", "swiggy.in", "zomato.com", "flipkart.com", "flipkart.net", "amazon.in", "amazon.com",
        "amazonaws.com", "uber.com", "rapido.bike", "olacabs.com", "meesho.com", "myntra.com", "vodafone.in", "myvi.in",
        "bank.in", "gov.in", "nic.in")
    /** Brand name -> may it match inside a longer word (paytmkyc) or only as a whole part (bucks-app, not starbucks). */
    private val BRANDS = linkedMapOf("bucks" to false, "paytm" to true, "phonepe" to true, "gpay" to true, "googlepay" to true, "google" to false,
        "bhim" to false, "npci" to true, "upi" to false, "sbi" to false, "onlinesbi" to true, "hdfc" to false, "icici" to false, "axisbank" to true,
        "axis" to false, "kotak" to false, "yesbank" to true, "canara" to false, "airtel" to false, "jio" to false, "vodafone" to false, "rbi" to false,
        "incometax" to true, "irctc" to true, "whatsapp" to true, "swiggy" to true, "zomato" to true, "flipkart" to true, "amazon" to false,
        "uber" to false, "rapido" to true, "olacabs" to true, "meesho" to true, "myntra" to true, "aadhaar" to true, "uidai" to true, "epfo" to true)
    /** Brands whose one-letter misspellings are caught (phonpe, flipkrat); the rest have real words one letter away. */
    private val TYPO_BRANDS = setOf("paytm", "phonepe", "flipkart", "whatsapp", "googlepay", "amazon", "google", "onlinesbi", "swiggy", "meesho", "irctc")

    private fun lookalike(t: String): Boolean {
        if (IP_LINK.containsMatchIn(t)) return true
        for (m in HOST.findAll(t)) {
            val host = m.groupValues[2].trim('-')
            val rest = t.substring(m.range.last + 1)
            if (EMAIL_NAME.containsMatchIn(rest)) continue   // the name part of an e-mail or UPI id
            val labels = host.split('.').filter { it.isNotEmpty() }
            if (labels.size < 2) continue
            if (OFFICIAL.any { host == it || host.endsWith(".$it") }) continue
            if (labels.any { it.startsWith("xn--") } || MIXED_SCRIPT.containsMatchIn(host)) return true
            val tld = labels.last()
            if (!ASCII_TLD.matches(tld) || (m.groupValues[1].isEmpty() && tld !in KNOWN_TLDS)) continue
            val names = labels.dropLast(1).filterNot { it in setOf("co", "gov", "org", "net", "ac", "www") }
            val parts = names.flatMap { it.split('-', '_') }.filter { it.isNotEmpty() }
            for ((brand, inside) in BRANDS) {
                if (parts.any { it == brand }) return true
                if (inside && names.any { it.contains(brand) }) return true
                if (parts.any { it != brand && leet(it) == brand }) return true
                if (brand in TYPO_BRANDS && parts.any { it != brand && osa(it, brand) == 1 }) return true
            }
            if (tld in SUSPICIOUS_TLDS && parts.any { it in PHISH_WORDS }) return true
        }
        return false
    }

    private fun leet(s: String) = s.replace("rn", "m").replace("vv", "w").map { when (it) { '0' -> 'o'; '1' -> 'l'; '3' -> 'e'; '4' -> 'a'; '5' -> 's'; '7' -> 't'; else -> it } }.joinToString("")

    /** Edit distance with adjacent swaps (optimal string alignment). */
    internal fun osa(a: String, b: String): Int {
        if (kotlin.math.abs(a.length - b.length) > 1) return 2
        val d = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) d[i][0] = i
        for (j in 0..b.length) d[0][j] = j
        for (i in 1..a.length) for (j in 1..b.length) {
            val cost = if (a[i - 1] == b[j - 1]) 0 else 1
            d[i][j] = minOf(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
            if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i][j] = minOf(d[i][j], d[i - 2][j - 2] + 1)
        }
        return d[a.length][b.length]
    }
}
