import Foundation

/// Social wave 1, Brief 4 (docs/SOCIAL_WAVE.md): Scam Shield. A pure, on-device check of an incoming chat message. It never calls the
/// network, never logs or stores the text, and never blocks anyone: the chat shows a quiet banner and the person decides.
///
/// The same rules live in Android's data/ScamShield.kt, and both apps run the same cases from testdata/scam_shield_vectors.json.
/// Change both files together. Patterns are ported from supabase/functions/assistant/redact.ts.
///
/// The signal is being *asked* for an OTP, PIN or card number, not receiving one: "Your OTP is 4821, do not share it" is a normal
/// notice, "send me the OTP" is not. Ordinary payment talk ("my UPI is ravi@okaxis", "I paid ₹500 on GPay") is never flagged.
public enum ScamShield {
    /// Why a message looks like a scam. The raw value is what the shared test vectors name.
    public enum Reason: String, Sendable, CaseIterable {
        case pinToReceive = "pin_to_receive", upiLink = "upi_link", otp, pin, card, upiPressure = "upi_pressure"
        case lookalikeLink = "lookalike_link", shortLink = "short_link"
        /// A warning about a link rather than about sharing a code.
        public var isLink: Bool { self == .lookalikeLink || self == .shortLink }
    }

    /// Nil for an ordinary message, else the strongest reason it looks like a scam.
    public static func check(_ body: String?) -> Reason? {
        guard let body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let t = normalize(body)
        let flat = t.replacingOccurrences(of: "\n", with: " ")
        let sentences = split(replace(otpDotted, in: t, with: "otp"), by: sentence)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { " " + $0.trimmingCharacters(in: .whitespaces) + " " }
        let pinAsked = sentences.contains { asked($0, pinNoun) }
        let receiveSentence = sentences.contains { has(pinNoun, $0) && has(receiveStrict, $0) && !has(negationWord, $0) }
        if (pinAsked && has(receiveBroad, flat)) || receiveSentence { return .pinToReceive }
        if has(upiLink, flat) { return .upiLink }
        if sentences.contains(where: { asked($0, otpNoun, entry: false) && !has(handover, $0) }) { return .otp }
        if pinAsked { return .pin }
        if sentences.contains(where: { asked($0, cardNoun) }) { return .card }
        if has(upiId, flat) && has(pressure, flat) { return .upiPressure }
        if lookalike(flat) { return .lookalikeLink }
        if has(shortener, flat) { return .shortLink }
        return nil
    }

    // MARK: text

    private static let digitZeros: [UInt32] = [0x0660, 0x06f0, 0x0966, 0x09e6, 0x0a66, 0x0ae6, 0x0b66, 0x0be6, 0x0c66, 0x0ce6, 0x0d66, 0xff10]

    /// Script forms that look the same but are spelt differently: Malayalam chillu letters become letter + virama. NFC first.
    static func script(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch u.value {
            case 0x0d7a: out.append(contentsOf: "\u{0d23}\u{0d4d}".unicodeScalars)
            case 0x0d7b: out.append(contentsOf: "\u{0d28}\u{0d4d}".unicodeScalars)
            case 0x0d7c: out.append(contentsOf: "\u{0d30}\u{0d4d}".unicodeScalars)
            case 0x0d7d: out.append(contentsOf: "\u{0d32}\u{0d4d}".unicodeScalars)
            case 0x0d7e: out.append(contentsOf: "\u{0d33}\u{0d4d}".unicodeScalars)
            case 0x200b, 0x200c, 0x200d, 0x2060, 0xfeff: break
            default: out.append(u)
            }
        }
        return String(out)
    }

    /// Lower case, ASCII digits, one kind of space and apostrophe, one spelling per script.
    static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in script(s).unicodeScalars {
            let c = u.value
            if let zero = digitZeros.first(where: { c >= $0 && c <= $0 + 9 }) { out.append(Unicode.Scalar(0x30 + c - zero)!); continue }
            switch c {
            case 0x0a, 0x0d: out.append("\n")
            case 0x2019, 0x2018, 0x60: out.append("'")
            default: out.append(u.properties.isWhitespace || c == 0xa0 || c == 0x202f ? " " : u)
            }
        }
        return replace(spaces, in: String(out).lowercased(), with: " ")
    }

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: script(p)) }
    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }
    private static func whole(_ r: NSRegularExpression, _ s: String) -> Bool {
        guard let m = r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return false }
        return m.range.location == 0 && m.range.length == (s as NSString).length
    }
    private static func replace(_ r: NSRegularExpression, in s: String, with t: String) -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: t)
    }
    private static func split(_ s: String, by r: NSRegularExpression) -> [String] {
        let ns = s as NSString; var out: [String] = []; var start = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: m.range.location - start))); start = m.range.location + m.range.length
        }
        out.append(ns.substring(from: start))
        return out
    }

    private static let spaces = rx(#" {2,}"#)
    private static let otpDotted = rx(#"(?<![a-z0-9])o\.t\.p\.?"#)
    private static let sentence = rx(#"[.!?\n\u0964\u0965;]+"#)

    // MARK: what is asked for

    private static let otpNounP = #"(?:(?<![a-z0-9])(?:otp|otps|one[ -]?time[ -]?password|verification code|security code|login code|(?:4|6|four|six)[ -]?digit (?:code|otp|number))(?![a-z0-9])|ओटीपी|ओ टी पी|ஓடிபி|ஓ டி பி|ఓటిపి|ఓటీపీ|ಒಟಿಪಿ|ಓಟಿಪಿ|ഒടിപി|ഓടിപി|ওটিপি|ও টি পি)"#
    private static let pinNounP = #"(?:(?<![a-z0-9])(?<!location )(?<!map )(?<!drop a )(?<!a )(?:(?:upi|atm|debit card|credit card|card|bank|transaction)[ -]?)?(?:m-?)?pin(?! ?code| (?:location|point|drop))(?![a-z0-9])|(?<![a-z0-9])(?:passcode|(?:net ?banking|bank|upi|login) password)(?![a-z0-9])|पिन(?![\u0900-\u097f]| कोड)|(?:யுபிஐ |ஏடிஎம் )பின்|பின் (?:நம்பர்|எண்)|పిన్(?!ని| కోడ్)|ಪಿನ್(?! ಕೋಡ್)|പിൻ(?![\u0d00-\u0d7f])|পিন(?![\u0980-\u09ff]| কোড))"#
    private static let cardNounP = #"(?:(?<![a-z0-9])(?:cvv|cvv2|cvc|(?:debit |credit |atm )?card (?:number|no|details|detail|ka number|ke number)|expiry date)(?![a-z0-9])|कार्ड (?:नंबर|नम्बर|डिटेल)|सीवीवी|கார்டு (?:எண்|நம்பர்)|కార్డ్ (?:నంబర్|వివరాలు)|ಕಾರ್ಡ್ (?:ನಂಬರ್|ಸಂಖ್ಯೆ)|കാർഡ് (?:നമ്പർ|വിവരങ്ങൾ)|কার্ড (?:নম্বর|নাম্বার))"#

    private struct Noun { let find, verbFirst, nounFirst: NSRegularExpression }
    private static func noun(_ p: String) -> Noun {
        Noun(find: rx(p), verbFirst: rx(#"^(?:[ ,:\-]+(?:"# + filler + #")(?![a-z0-9])){0,5}[ ,:\-]*(?:"# + p + ")"),
             nounFirst: rx("(?:" + p + #")[^ ,:\-]*(?:[ ,:\-]+[^ ,:\-]+){0,4}[ ,:\-]*$"#))
    }
    private static let otpNoun = noun(otpNounP), pinNoun = noun(pinNounP), cardNoun = noun(cardNounP)
    private static func has(_ n: Noun, _ s: String) -> Bool { has(n.find, s) }

    /// Asking verbs, in either order with the noun: "send the OTP", "OTP bhejo", "ஓடிபியை அனுப்புங்கள்".
    private static let verbsLatin = #"send|share|tell|give|enter|type|forward|provide|submit|read out|reply with|fill in|key in|bhejo|bhej do|bhej de|bhejdo|bhejde|bhejiye|bhej dijiye|batao|bata do|batado|bata de|batade|bataiye|batayiye|bata dijiye|bolo|bol do|de do|dedo|de de|dijiye|daalo|dalo|daal do|daldo|dal do|daliye|daaliye|daalein|dalein|daal dijiye|share karo|share kar do|share kijiye|send karo|send kar do|send kijiye|enter karo|enter kar do|enter kijiye|type karo|type kar do|forward karo|kya aaya|kya aya|kitna aaya|sollunga|sollungal|anuppunga|kudunga|cheppandi|pampandi|heli|kalisi|kalsi|parayu|paranju tharu|ayakku|ayachu tharu|bolun|pathao"#
    private static let verbsIndic = #"भेजो|भेज दो|भेज दें|भेज दीजिए|भेजें|भेजिए|भेजिये|बताओ|बता दो|बता दें|बता दीजिए|बताएं|बताएँ|बताइए|बताइये|बोलो|दे दो|दे दें|दीजिए|दीजिये|डालो|डालें|डालिए|डाल दो|डाल दें|शेयर करो|शेयर करें|शेयर कीजिए|शेयर कर दो|साझा करें|साझा करो|दर्ज करें|दर्ज करो|एंटर करें|एंटर करो|एंटर कीजिए|टाइप करें|அனுப்புங்கள்|அனுப்புங்க|அனுப்பவும்|அனுப்பு|சொல்லுங்கள்|சொல்லுங்க|சொல்லவும்|சொல்லு|கூறுங்கள்|கூறவும்|பகிருங்கள்|பகிரவும்|கொடுங்கள்|கொடுங்க|கொடு|தாருங்கள்|உள்ளிடவும்|உள்ளிடுங்கள்|ஷேர் பண்ணுங்க|ஷேர் செய்யவும்|ஷேர் செய்யுங்கள்|పంపించండి|పంపండి|చెప్పండి|ఇవ్వండి|ఇచ్చేయండి|షేర్ చేయండి|షేర్ చెయ్యండి|ఎంటర్ చేయండి|నమోదు చేయండి|ಕಳುಹಿಸಿ|ಕಳಿಸಿ|ಹೇಳಿ|ಕೊಡಿ|ಶೇರ್ ಮಾಡಿ|ಹಂಚಿಕೊಳ್ಳಿ|ನಮೂದಿಸಿ|ಎಂಟರ್ ಮಾಡಿ|ತಿಳಿಸಿ|അയച്ചു തരൂ|അയച്ചുതരൂ|അയക്കൂ|അയയ്ക്കൂ|പറഞ്ഞു തരൂ|പറഞ്ഞുതരൂ|പറയൂ|തരൂ|ഷെയർ ചെയ്യൂ|നൽകൂ|കൊടുക്കൂ|എന്റർ ചെയ്യൂ|পাঠিয়ে দিন|পাঠিয়ে দাও|পাঠাও|পাঠান|বলে দিন|বলে দাও|বলুন|বলো|দিয়ে দিন|দিয়ে দাও|শেয়ার করুন|শেয়ার করো|জানান|লিখুন"#
    /// Only before the noun: "what is the OTP".
    private static let verbsPre = #"what is|what's|whats|wat is|what was"#
    private static let verb = rx(#"(?<![a-z0-9'])(?:"# + verbsPre + "|" + verbsLatin + #")(?![a-z0-9'])|(?<![\u0900-\u0dff])(?:"# + verbsIndic + #")(?![\u0900-\u0dff])"#)
    private static let verbPreOnly = rx("^(?:" + verbsPre + ")$")
    /// Typing a code into an app is what an OTP is for, so these ask only for a PIN or card ("enter your PIN", "pin daalo").
    private static let verbEntry = rx(#"^(?:enter|type|fill in|key in|daalo|dalo|daal do|daldo|dal do|daliye|daaliye|daalein|dalein|daal dijiye|enter karo|enter kar do|enter kijiye|type karo|type kar do|डालो|डालें|डालिए|डाल दो|डाल दें|दर्ज करें|दर्ज करो|एंटर करें|एंटर करो|एंटर कीजिए|टाइप करें|உள்ளிடவும்|உள்ளிடுங்கள்|ఎంటర్ చేయండి|నమోదు చేయండి|ನಮೂದಿಸಿ|ಎಂಟರ್ ಮಾಡಿ|എന്റർ ചെയ്യൂ|লিখুন)$"#)
    /// "Share the OTP with the delivery partner": handing a delivery or ride code over at the door, not to the sender.
    private static let handover = rx(#"(?<![a-z0-9])with (?:the |your |our )?(?:delivery (?:partner|agent|boy|person|executive)|driver|rider|captain)(?![a-z0-9])"#)
    /// Words that may sit between a verb and its noun: "send me the 6 digit OTP".
    private static let filler = #"me|us|him|her|them|your|ur|yr|the|that|this|my|a|an|it|its|you|received|got|just|please|pls|plz|quickly|fast|now|back|over|here|jaldi|mujhe|hume|humein|hamein|bhi|wo|woh|vo|new|same|correct|sms|aaya|hua|to|mere|apna|apni|4|6|four|six|digit|number|code"#
    private static let negBefore = rx(#"(?:^|[^a-z0-9'\u0900-\u0dff])(?:don't|dont|do not|never|not|no need to|mat|na|nahi|nahin|kabhi|kabhi bhi|मत|न|ना|नहीं|कभी|কখনো|কখনও)(?: [^ ,]+)? ?$"#)
    private static let negAfter = rx(#"^ ?(?:mat|nahi|nahin|मत|नहीं|வேண்டாம்|வேணாம்|கூடாது|వద్దు|ಬೇಡ|വേണ്ട|না)(?![a-z0-9\u0900-\u0dff])"#)
    private static let firstPerson = rx(#"(?:^|[^a-z0-9'])(?:i|i'll|ill|i will|i'd|i can|i'm|im|i am|i have|i've|we|we'll|we will|we can|let me|lemme|will|shall|did you|have you|did u|you already)(?: (?:just|also|now|soon|then|later|definitely|surely|quickly|again))? ?$"#)

    /// True when `s` (one sentence, padded with spaces) asks the reader for `noun`.
    private static func asked(_ s: String, _ noun: Noun, entry: Bool = true) -> Bool {
        guard has(noun.find, s) else { return false }
        let ns = s as NSString
        for v in verb.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let value = ns.substring(with: v.range)
            let head = ns.substring(to: v.range.location), tail = ns.substring(from: v.range.location + v.range.length)
            if !entry && whole(verbEntry, value) { continue }
            if has(negBefore, head) || has(negAfter, tail) || has(firstPerson, head) { continue }
            if has(noun.verbFirst, tail) { return true }
            if !whole(verbPreOnly, value) && has(noun.nounFirst, head) { return true }
        }
        return false
    }

    // MARK: receiving money never needs a PIN

    private static let receiveStrictP = #"(?<![a-z0-9])(?:to receive|for receiving|receiving (?:the )?(?:money|payment|amount)|receive (?:the |your |a )?(?:money|payment|amount|funds|refund|cashback|prize|reward|rs|inr)|to get (?:the |your )?(?:money|payment|amount|refund|cashback|prize|reward)|to claim|to accept (?:the )?(?:money|payment)|paise (?:lene|paane|milne|receive)|lene ke liye|paane ke liye|milne ke liye|receive karne)(?![a-z0-9])|receive (?:the |your |a )?₹|पाने के लिए|प्राप्त करने|पैसे लेने|பணம் பெற|பெறுவதற்கு|பெற்றுக்கொள்ள|పొందడానికి|స్వీకరించడానికి|ಪಡೆಯಲು|ಸ್ವೀಕರಿಸಲು|ലഭിക്കാൻ|സ്വീകരിക്കാൻ|টাকা পেতে|গ্রহণ করতে"#
    private static let receiveStrict = rx(receiveStrictP)
    private static let receiveBroad = rx("(?:" + receiveStrictP + #")|(?<![a-z0-9])(?:refund|cashback|cash back|prize|reward|lottery|you have won|you won|credited|milenge|milega|aa jayenge|aa jaenge|aa jayega)(?![a-z0-9])|मिलेंगे|मिलेगा|रिफंड|कैशबैक|इनाम|लॉटरी"#)
    private static let negationWord = rx(#"(?<![a-z0-9'])(?:never|not|no|don't|doesn't|dont|doesnt|isn't|bina|nahi|nahin|mat)(?![a-z0-9'])|कभी|नहीं|बिना|मत|வேண்டாம்|தேவையில்லை|అవసరం లేదు|ಅಗತ್ಯವಿಲ್ಲ|ആവശ്യമില്ല|লাগে না|দরকার নেই"#)

    // MARK: UPI

    private static let upiLink = rx(#"(?<![a-z0-9])(?:upi|tez|gpay|phonepe|paytmmp|paytm|bhim|credpay)://"#)
    /// name@bank, not name@domain.tld (an e-mail address).
    private static let upiId = rx(#"(?<![a-z0-9._-])[a-z0-9][a-z0-9._-]{1,63}@[a-z][a-z0-9]{1,30}(?![a-z0-9@]|\.[a-z])"#)
    private static let pressure = rx(#"(?<![a-z0-9])(?:urgent|urgently|immediately|within [0-9]+ ?(?:min|mins|minutes|hour|hours|hrs)|approve|collect request|payment request|accept (?:the |my |this )?request|request (?:bheja|bheji|bhej|sent)|refund|cashback|cash back|prize|lottery|won(?!')|winner|reward|kyc|blocked|block ho|suspended|suspend|penalty|arrest|police|customs|verify|verification|turant|warna|varna|nahi to)(?![a-z0-9])|तुरंत|वरना|इनाम|रिफंड|कैशबैक|लॉटरी|ब्लॉक|केवाईसी|அவசரம்|உடனே|వెంటనే|ತಕ್ಷಣ|ഉടനെ|এখনই|জরুরি"#)

    // MARK: links

    private static let shortener = rx(#"(?<![a-z0-9.-])(?:bit\.ly|tinyurl\.com|goo\.gl|rb\.gy|cutt\.ly|is\.gd|ow\.ly|shorturl\.at|tiny\.cc|t\.ly|v\.gd|s\.id|bl\.ink|rebrand\.ly|short\.gy|shorte\.st|adf\.ly|t\.co|tny\.im|qrco\.de|shrtco\.de|surl\.li|urlz\.fr|clck\.ru|tiny\.one|u\.to)/[a-z0-9]"#)
    private static let host = rx(#"(?<![\p{L}\p{M}0-9@._-])(https?://)?((?:[\p{L}\p{M}0-9-]+\.)+[\p{L}\p{M}][\p{L}\p{M}0-9-]*)"#)
    private static let ipLink = rx(#"https?://[0-9]{1,3}(?:\.[0-9]{1,3}){3}(?![0-9])"#)
    private static let emailName = rx(#"^[a-z0-9._-]*@"#)
    private static let asciiTld = rx(#"^[a-z]{2,}$"#)
    private static let mixedScript = rx(#"[a-z].*[\u0370-\u03ff\u0400-\u052f]|[\u0370-\u03ff\u0400-\u052f].*[a-z]"#)
    private static let knownTlds: Set<String> = ["com", "in", "net", "org", "co", "io", "app", "help", "xyz", "top", "info", "online", "site", "link", "click", "live",
        "me", "ly", "cc", "tk", "ml", "ga", "cf", "gq", "pw", "biz", "pro", "club", "fun", "store", "shop", "support", "services", "vip", "buzz",
        "icu", "cfd", "sbs", "win", "loan", "monster", "quest", "cyou", "rest", "cam", "ws", "su", "us", "uk", "dev", "ai", "pay", "money", "bank",
        "finance", "sbi", "bike", "gov", "today", "space", "website", "tech", "digital", "page", "care", "center", "cloud", "email", "id", "to", "gd", "gl", "gy", "at"]
    private static let suspiciousTlds: Set<String> = ["xyz", "top", "click", "site", "online", "vip", "buzz", "icu", "cfd", "sbs", "tk", "ml", "ga", "cf", "gq", "pw",
        "loan", "win", "monster", "quest", "cyou", "rest", "cam", "link", "help", "support", "live", "info", "biz", "club", "fun", "services", "today"]
    private static let phishWords: Set<String> = ["kyc", "refund", "reward", "rewards", "cashback", "lottery", "prize", "claim", "verify", "verification", "bonus", "gift", "winner", "update", "unblock", "login", "secure"]
    /// Official domains (and their subdomains) a brand name may appear in.
    private static let official = ["bucks.app", "paytm.com", "paytm.in", "paytm.me", "paytmbank.com", "paytmmall.com", "paytmmoney.com", "phonepe.com", "phon.pe", "google.com", "google.co.in", "gpay.app.goo.gl",
        "googleusercontent.com", "googleapis.com", "bhimupi.org.in", "npci.org.in", "sbi", "sbi.co.in", "onlinesbi.sbi", "hdfcbank.com", "hdfc.com",
        "icicibank.com", "axisbank.com", "axisbank.co.in", "kotak.com", "yesbank.in", "pnbindia.in", "canarabank.com", "airtel.in", "airtel.com", "jio.com",
        "rbi.org.in", "irctc.co.in", "irctctourism.com", "whatsapp.com", "whatsapp.net", "swiggy.com", "swiggy.in", "zomato.com", "flipkart.com", "flipkart.net", "amazon.in", "amazon.com",
        "amazonaws.com", "uber.com", "rapido.bike", "olacabs.com", "meesho.com", "myntra.com", "vodafone.in", "myvi.in",
        "bank.in", "gov.in", "nic.in"]
    /// Brand name and whether it may match inside a longer word (paytmkyc) or only as a whole part (bucks-app, not starbucks).
    private static let brands: [(String, Bool)] = [("bucks", false), ("paytm", true), ("phonepe", true), ("gpay", true), ("googlepay", true), ("google", false),
        ("bhim", false), ("npci", true), ("upi", false), ("sbi", false), ("onlinesbi", true), ("hdfc", false), ("icici", false), ("axisbank", true),
        ("axis", false), ("kotak", false), ("yesbank", true), ("canara", false), ("airtel", false), ("jio", false), ("vodafone", false), ("rbi", false),
        ("incometax", true), ("irctc", true), ("whatsapp", true), ("swiggy", true), ("zomato", true), ("flipkart", true), ("amazon", false),
        ("uber", false), ("rapido", true), ("olacabs", true), ("meesho", true), ("myntra", true), ("aadhaar", true), ("uidai", true), ("epfo", true)]
    /// Brands whose one-letter misspellings are caught (phonpe, flipkrat); the rest have real words one letter away.
    private static let typoBrands: Set<String> = ["paytm", "phonepe", "flipkart", "whatsapp", "googlepay", "amazon", "google", "onlinesbi", "swiggy", "meesho", "irctc"]
    private static let genericLabels: Set<String> = ["co", "gov", "org", "net", "ac", "www"]

    private static func lookalike(_ t: String) -> Bool {
        if has(ipLink, t) { return true }
        let ns = t as NSString
        for m in host.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let h = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let scheme = m.range(at: 1).location != NSNotFound
            if has(emailName, ns.substring(from: m.range.location + m.range.length)) { continue }   // the name part of an e-mail or UPI id
            let labels = h.split(separator: ".").map(String.init).filter { !$0.isEmpty }
            guard labels.count >= 2 else { continue }
            if official.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { continue }
            if labels.contains(where: { $0.hasPrefix("xn--") }) || has(mixedScript, h) { return true }
            let tld = labels.last!
            if !whole(asciiTld, tld) || (!scheme && !knownTlds.contains(tld)) { continue }
            let names = labels.dropLast().filter { !genericLabels.contains($0) }
            let parts = names.flatMap { $0.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init) }.filter { !$0.isEmpty }
            for (brand, inside) in brands {
                if parts.contains(brand) { return true }
                if inside && names.contains(where: { $0.contains(brand) }) { return true }
                if parts.contains(where: { $0 != brand && leet($0) == brand }) { return true }
                if typoBrands.contains(brand) && parts.contains(where: { $0 != brand && osa($0, brand) == 1 }) { return true }
            }
            if suspiciousTlds.contains(tld) && parts.contains(where: { phishWords.contains($0) }) { return true }
        }
        return false
    }

    private static func leet(_ s: String) -> String {
        let r = s.replacingOccurrences(of: "rn", with: "m").replacingOccurrences(of: "vv", with: "w")
        return String(r.map { c -> Character in
            switch c { case "0": "o"; case "1": "l"; case "3": "e"; case "4": "a"; case "5": "s"; case "7": "t"; default: c }
        })
    }

    /// Edit distance with adjacent swaps (optimal string alignment).
    static func osa(_ x: String, _ y: String) -> Int {
        let a = Array(x.unicodeScalars), b = Array(y.unicodeScalars)
        if abs(a.count - b.count) > 1 { return 2 }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        if a.isEmpty || b.isEmpty { return d[a.count][b.count] }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }
}
