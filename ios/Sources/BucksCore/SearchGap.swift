import Foundation

/// Pure, cross-platform classifier and draft builder for contextual invites when a search or
/// locality comes up empty (mirror of Android's `SearchGap.kt`).
///
/// Security & privacy invariants:
///  - Never embeds phone numbers, emails, URLs, or malformed noise inside invite drafts.
///  - Never echoes searched names in PEOPLE, CONTACTS, or EXPLORE drafts.
///  - Distinguishes OFFLINE_NOW (registered locally, currently offline) from NO_LOCAL_SUPPLY.
///  - Attribution-only links (`?ref=<shortCode_or_uuid>&role=<ROLE>&area=<area>`); no rewards.
public enum InviteLang: String, CaseIterable, Identifiable, Sendable {
    case en = "EN"
    case kn = "ಕನ್ನಡ"
    case hi = "हिन्दी"
    case ml = "മലയാളം"
    case ta = "தமிழ்"
    public var id: String { rawValue }
}

public enum SearchGapKind: String, Sendable {
    case autoDriver, cabDriver, driver, deliveryRider
    case shop, servicePro, organization, asset, jobEmployer
    case people, explore, coldArea

    public var role: String {
        switch self {
        case .autoDriver, .cabDriver, .driver: "DRIVER"
        case .deliveryRider: "RIDER"
        case .shop, .organization, .asset, .jobEmployer: "BUSINESS"
        case .servicePro: "SERVICE"
        case .people, .explore, .coldArea: "GENERAL"
        }
    }
}

public struct SearchGap: Equatable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue)|\(headline)|\(ctaLabel)|\(serviceKey)" }
    public let kind: SearchGapKind
    public let headline: String
    public let subtitle: String
    public let ctaLabel: String
    public let place: String
    public let sanitizedQuery: String?
    public let serviceKey: String
    public let canNotify: Bool

    public init(
        kind: SearchGapKind,
        headline: String,
        subtitle: String,
        ctaLabel: String,
        place: String,
        sanitizedQuery: String? = nil,
        serviceKey: String = "",
        canNotify: Bool = false
    ) {
        self.kind = kind
        self.headline = headline
        self.subtitle = subtitle
        self.ctaLabel = ctaLabel
        self.place = place
        self.sanitizedQuery = sanitizedQuery
        self.serviceKey = serviceKey
        self.canNotify = canNotify
    }
}

public enum SearchGapClassifier {
    private static let urlRegex = try? NSRegularExpression(pattern: #"https?://|www\."#, options: .caseInsensitive)
    private static let repeatRegex = try? NSRegularExpression(pattern: #"(.)\1{3,}"#, options: [])
    private static let autoWords = try? NSRegularExpression(pattern: #"\b(auto|autos|rickshaw|autorickshaw|tuk)\b"#, options: .caseInsensitive)
    private static let cabWords = try? NSRegularExpression(pattern: #"\b(cab|cabs|taxi|taxis)\b"#, options: .caseInsensitive)
    private static let deliveryWords = try? NSRegularExpression(pattern: #"\b(delivery|rider|riders|courier|parcel|pickup)\b"#, options: .caseInsensitive)
    private static let serviceWords = try? NSRegularExpression(
        pattern: #"\b(plumber|plumbing|electrician|electrical|carpenter|painter|mason|mechanic|tutor|tuition|cleaner|cleaning|tailor|barber|salon|doctor|clinic|repair|welder|maid|cook|nurse|driver|ac|ro|wifi)\b"#,
        options: .caseInsensitive
    )
    private static let shopServices: Set<String> = ["FOOD", "GROCERY", "VEGETABLES", "MEAT", "SHOPPING", "BAKERY", "PHARMACY"]

    private static func matches(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    public static func cleanArea(_ raw: String?) -> String {
        let first = (raw ?? "").split(separator: ",").first.map(String.init) ?? ""
        let normalized = first.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalized.isEmpty ? "your area" : String(normalized.prefix(36))
    }

    /// Returns a safe, human-readable query snippet for copy, or nil if noisy/private.
    public static func sanitizeQuery(_ raw: String?) -> String? {
        let t = (raw ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard t.count >= 2, t.count <= 32 else { return nil }
        if t.contains("@") || t.contains("/") || t.contains(":") || matches(urlRegex, t) { return nil }
        if t.filter(\.isNumber).count >= 4 { return nil }
        if t.filter(\.isLetter).count < 2 { return nil }
        if matches(repeatRegex, t.lowercased()) { return nil }
        return t
    }

    public static func classify(
        query: String = "",
        surface: String = "SEARCH",
        kindFilter: String? = nil,
        serviceKey: String? = nil,
        serviceLabel: String? = nil,
        jobTypeLabel: String? = nil,
        readinessState: String? = nil,
        registeredCount: Int = 0,
        area: String? = nil
    ) -> SearchGap {
        let place = cleanArea(area)
        let offline = readinessState == "OFFLINE_NOW" && registeredCount > 0
        let sKey = (serviceKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        if surface == "PEOPLE" {
            return SearchGap(kind: .people, headline: "Can't find them on Bucks?", subtitle: "Invite a friend to join and sync using their Bucks ID.", ctaLabel: "Invite a friend", place: place)
        }
        if surface == "CONTACTS" {
            return SearchGap(kind: .people, headline: "No matching Bucks contacts", subtitle: "Send an invite link so they can join you on Bucks.", ctaLabel: "Invite a friend", place: place)
        }
        if surface == "EXPLORE" {
            return SearchGap(kind: .explore, headline: "No posts or creators yet", subtitle: "Invite friends and local creators to share moments near \(place).", ctaLabel: "Invite creators", place: place)
        }
        if surface == "JOBS" {
            let jt = jobTypeLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanJt = (jt?.isEmpty == false) ? jt : nil
            return SearchGap(
                kind: .jobEmployer,
                headline: cleanJt.map { "No \($0) jobs in \(place) yet" } ?? "No open jobs in \(place) yet",
                subtitle: "Know a local shop or employer hiring? Invite them to post free on Bucks.",
                ctaLabel: "Invite an employer",
                place: place
            )
        }
        if surface == "DELIVERY" {
            let word = registeredCount == 1 ? "rider" : "riders"
            return SearchGap(
                kind: .deliveryRider,
                headline: offline ? "\(registeredCount) delivery \(word) nearby, offline now" : "No delivery riders in \(place) yet",
                subtitle: offline ? "Order for pickup or invite more riders so deliveries stay fast." : "Invite a local rider with a bike or scooter — 0% commission.",
                ctaLabel: offline ? "Invite more riders" : "Invite a delivery rider",
                place: place,
                serviceKey: sKey
            )
        }

        let safeQ = sanitizeQuery(query)
        let kind: SearchGapKind = {
            if surface == "RIDE" && kindFilter == "AUTO" { return .autoDriver }
            if surface == "RIDE" && kindFilter == "CAB" { return .cabDriver }
            if surface == "RIDE" { return .driver }
            if let q = safeQ, matches(autoWords, q) { return .autoDriver }
            if let q = safeQ, matches(cabWords, q) { return .cabDriver }
            if let q = safeQ, matches(deliveryWords, q) { return .deliveryRider }
            if kindFilter == "DRIVERS" { return .driver }
            if kindFilter == "PROS" || kindFilter == "LOCAL_SERVICES" { return .servicePro }
            if kindFilter == "SHOPS" { return .shop }
            if kindFilter == "COMPANIES" || kindFilter == "COMMUNITY" || kindFilter == "INSTITUTIONS" { return .organization }
            if kindFilter == "ASSETS" { return .asset }
            if let q = safeQ, matches(serviceWords, q) { return .servicePro }
            if !sKey.isEmpty { return shopServices.contains(sKey) ? .shop : .servicePro }
            if safeQ != nil { return .shop }
            return .coldArea
        }()

        switch kind {
        case .autoDriver:
            let w = registeredCount == 1 ? "auto" : "autos"
            return SearchGap(
                kind: kind,
                headline: offline ? "\(registeredCount) \(w) registered nearby, none online" : "No autos in \(place) yet",
                subtitle: offline ? "Try again shortly, or invite another local auto driver." : "Know a local auto driver? Invite them — 0% commission, direct UPI.",
                ctaLabel: offline ? "Invite more autos" : "Invite an auto driver",
                place: place, serviceKey: sKey
            )
        case .cabDriver:
            let w = registeredCount == 1 ? "cab" : "cabs"
            return SearchGap(
                kind: kind,
                headline: offline ? "\(registeredCount) \(w) registered nearby, none online" : "No cabs in \(place) yet",
                subtitle: offline ? "Try again shortly, or invite another local cab driver." : "Know a local cab driver? Invite them — 0% commission, direct UPI.",
                ctaLabel: offline ? "Invite more cabs" : "Invite a cab driver",
                place: place, serviceKey: sKey
            )
        case .driver:
            let w = registeredCount == 1 ? "driver" : "drivers"
            return SearchGap(
                kind: kind,
                headline: offline ? "\(registeredCount) \(w) registered nearby, none online" : "No drivers in \(place) yet",
                subtitle: offline ? "Try again shortly, or invite more local drivers." : "Invite an auto or cab driver near \(place) — 0% commission.",
                ctaLabel: offline ? "Invite more drivers" : "Invite a driver",
                place: place, serviceKey: sKey
            )
        case .deliveryRider:
            let w = registeredCount == 1 ? "rider" : "riders"
            return SearchGap(
                kind: kind,
                headline: offline ? "\(registeredCount) delivery \(w) nearby, offline now" : "No delivery riders in \(place) yet",
                subtitle: offline ? "Invite more local riders so deliveries stay fast." : "Invite a rider with a bike or scooter — they keep 100% of delivery fees.",
                ctaLabel: offline ? "Invite more riders" : "Invite a delivery rider",
                place: place, serviceKey: sKey
            )
        case .servicePro:
            let trimmedSvc = serviceLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (trimmedSvc?.isEmpty == false ? trimmedSvc : nil) ?? safeQ
            let shortLabel = label.flatMap { $0.count <= 16 ? $0.lowercased() : nil }
            return SearchGap(
                kind: kind,
                headline: label.map { "No “\($0)” listed in \(place) yet" } ?? "No local services in \(place) yet",
                subtitle: "Invite a local professional to join free — 0% commission.",
                ctaLabel: shortLabel.map { "Invite a \($0)" } ?? "Invite a local pro",
                place: place,
                sanitizedQuery: safeQ ?? serviceLabel.flatMap(sanitizeQuery),
                serviceKey: sKey,
                canNotify: safeQ != nil
            )
        case .organization:
            return SearchGap(
                kind: kind,
                headline: safeQ.map { "No results for “\($0)” in \(place) yet" } ?? "No organizations in \(place) yet",
                subtitle: "Invite a local company, group or institution to list free on Bucks.",
                ctaLabel: "Invite an organization",
                place: place, sanitizedQuery: safeQ, serviceKey: sKey, canNotify: safeQ != nil
            )
        case .asset:
            return SearchGap(
                kind: kind,
                headline: safeQ.map { "No listings for “\($0)” in \(place) yet" } ?? "No rentals or properties in \(place) yet",
                subtitle: "Know an owner or seller? Invite them to list free on Bucks.",
                ctaLabel: "Invite an owner",
                place: place, sanitizedQuery: safeQ, serviceKey: sKey, canNotify: safeQ != nil
            )
        case .shop:
            return SearchGap(
                kind: kind,
                headline: safeQ.map { "No results for “\($0)” in \(place) yet" } ?? "No shops listed in \(place) yet",
                subtitle: "Know a local shop that sells this? Invite them free — 0% commission.",
                ctaLabel: "Invite a shop",
                place: place, sanitizedQuery: safeQ, serviceKey: sKey, canNotify: safeQ != nil
            )
        case .coldArea:
            return SearchGap(
                kind: kind,
                headline: "Bucks is just getting started in \(place)",
                subtitle: "Invite a neighbour, local shop or driver to help open up \(place).",
                ctaLabel: "Invite to Bucks",
                place: place
            )
        case .people, .explore, .jobEmployer:
            return SearchGap(
                kind: kind,
                headline: "Can't find them on Bucks?",
                subtitle: "Invite them to join Bucks near \(place).",
                ctaLabel: "Invite a friend",
                place: place
            )
        }
    }

    /// Builds a clean attribution link (uses shortCode unless full UUID is explicitly opted in).
    public static func referralLink(
        role: String,
        area: String,
        shortCode: String = "",
        uuid: String = "",
        includeUuid: Bool = false,
        serviceKey: String = "",
        fallbackUrl: String = ""
    ) -> String {
        let compactCode = shortCode.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "").uppercased()
        let cleanUuid = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ref = (includeUuid && !cleanUuid.isEmpty) ? cleanUuid : (compactCode.isEmpty ? cleanUuid : compactCode)
        guard !ref.isEmpty else { return fallbackUrl.isEmpty ? BucksQr.playStoreUrl : fallbackUrl }
        let r = role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var referrer = "ref=\(ref)&role=\(r.isEmpty ? "GENERAL" : r)"
        let svc = serviceKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !svc.isEmpty { referrer += "&service=\(svc)" }
        let encArea = String(area.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "&", with: "")
        if !encArea.isEmpty && encArea != "your+area" { referrer += "&area=\(encArea)" }
        return "\(BucksQr.playStoreUrl)&referrer=\(BucksQr.encodeReferrer(referrer))"
    }

    public static func buildDraft(
        gap: SearchGap,
        shortCode: String = "",
        uuid: String = "",
        includeUuid: Bool = false,
        fallbackUrl: String = "",
        lang: InviteLang = .en
    ) -> String {
        let lead: String = {
            switch lang {
            case .kn:
                switch gap.kind {
                case .autoDriver: return "\(gap.place) ನಲ್ಲಿ ಆಟೋ ಬೇಕಾದವರು Bucks ನಲ್ಲಿದ್ದಾರೆ. ಉಚಿತವಾಗಿ ಸೇರಿ — 0% ಕಮಿಷನ್, ನೇರ UPI ಪಾವತಿ."
                case .cabDriver: return "\(gap.place) ನಲ್ಲಿ ಕ್ಯಾಬ್ ಬೇಕಾದವರು Bucks ನಲ್ಲಿದ್ದಾರೆ. ಉಚಿತವಾಗಿ ಸೇರಿ — 0% ಕಮಿಷನ್, ನೇರ UPI ಪಾವತಿ."
                case .driver: return "\(gap.place) ನಲ್ಲಿ ರೈಡ್‌ಗಳಿಗಾಗಿ ನಿಮ್ಮ ಆಟೋ/ಕ್ಯಾಬ್ ಸೇರಿಸಿ — 0% ಕಮಿಷನ್, ನೇರ UPI."
                case .deliveryRider: return "\(gap.place) ಹತ್ತಿರ ಡೆಲಿವರಿ ರೈಡರ್‌ಗಳ ಅಗತ್ಯವಿದೆ. ಬೈಕ್/ಸ್ಕೂಟರ್‌ನೊಂದಿಗೆ ಸೇರಿ, 100% ಡೆಲಿವರಿ ಶುಲ್ಕ ನಿಮಗೆ."
                case .jobEmployer: return "\(gap.place) ನಲ್ಲಿ ಸಿಬ್ಬಂದಿ ಬೇಕೇ? Bucks ನಲ್ಲಿ ಉಚಿತವಾಗಿ ಉದ್ಯೋಗ ಪ್ರಕಟಿಸಿ."
                case .people, .explore, .coldArea: return "ನಾನು \(gap.place) ನಲ್ಲಿ ಸ್ಥಳೀಯ ಅಂಗಡಿಗಳು, ಆಹಾರ ಮತ್ತು ರೈಡ್‌ಗಳಿಗಾಗಿ Bucks ಬಳಸುತ್ತಿದ್ದೇನೆ. ಬನ್ನಿ, ಸೇರಿ!"
                default:
                    if let q = gap.sanitizedQuery { return "\(gap.place) ನಲ್ಲಿ ಜನರು \"\(q)\" ಹುಡುಕುತ್ತಿದ್ದಾರೆ. ನಿಮ್ಮ ಅಂಗಡಿ/ಸೇವೆಯನ್ನು Bucks ನಲ್ಲಿ ಉಚಿತವಾಗಿ ಸೇರಿಸಿ (0% ಕಮಿಷನ್)." }
                    return "\(gap.place) ನಲ್ಲಿ ನಿಮ್ಮ ಅಂಗಡಿ ಅಥವಾ ಸೇವೆಯನ್ನು Bucks ನಲ್ಲಿ ಉಚಿತವಾಗಿ ಸೇರಿಸಿ — 0% ಕಮಿಷನ್."
                }
            case .hi:
                switch gap.kind {
                case .autoDriver: return "\(gap.place) में लोग Bucks पर ऑटो ढूँढ रहे हैं। मुफ़्त जुड़ें — 0% कमीशन, सीधा UPI पेमेंट।"
                case .cabDriver: return "\(gap.place) में लोग Bucks पर कैब ढूँढ रहे हैं। मुफ़्त जुड़ें — 0% कमीशन, सीधा UPI पेमेंट।"
                case .driver: return "\(gap.place) में अपना ऑटो या कैब Bucks पर जोड़ें — 0% कमीशन, सीधा UPI।"
                case .deliveryRider: return "\(gap.place) के पास डिलीवरी राइडर चाहिए। बाइक/स्कूटर से जुड़ें और 100% डिलीवरी फ़ीस रखें।"
                case .jobEmployer: return "\(gap.place) में स्टाफ़ चाहिए? Bucks पर मुफ़्त जॉब पोस्ट करें।"
                case .people, .explore, .coldArea: return "मैं \(gap.place) में लोकल दुकानों, खाने और राइड के लिए Bucks इस्तेमाल कर रहा हूँ। आप भी जुड़ें!"
                default:
                    if let q = gap.sanitizedQuery { return "\(gap.place) में लोग Bucks पर \"\(q)\" ढूँढ रहे हैं। अपनी दुकान या सर्विस मुफ़्त जोड़ें (0% कमीशन)।" }
                    return "\(gap.place) में अपनी दुकान या सर्विस Bucks पर मुफ़्त जोड़ें — 0% कमीशन।"
                }
            case .ml:
                switch gap.kind {
                case .autoDriver: return "\(gap.place) ൽ ആളുകൾ Bucks-ൽ ഓട്ടോ തിരയുന്നു. സൗജന്യമായി ചേരൂ — 0% കമ്മീഷൻ, നേരിട്ടുള്ള UPI."
                case .cabDriver: return "\(gap.place) ൽ ആളുകൾ Bucks-ൽ ക്യാബ് തിരയുന്നു. സൗജന്യമായി ചേരൂ — 0% കമ്മീഷൻ, നേരിട്ടുള്ള UPI."
                case .driver: return "\(gap.place) ൽ നിങ്ങളുടെ ഓട്ടോ/ക്യാബ് Bucks-ൽ ചേർക്കൂ — 0% കമ്മീഷൻ, നേരിട്ടുള്ള UPI."
                case .deliveryRider: return "\(gap.place) സമീപം ഡെലിവറി റൈഡർമാരെ ആവശ്യമുണ്ട്. 100% ഡെലിവറി ഫീസും നിങ്ങൾക്ക് തന്നെ."
                case .jobEmployer: return "\(gap.place) ൽ ജോലിക്കാരെ ആവശ്യമുണ്ടോ? Bucks-ൽ സൗജന്യമായി പോസ്റ്റ് ചെയ്യൂ."
                case .people, .explore, .coldArea: return "\(gap.place) ലെ കടകൾക്കും യാത്രകൾക്കും ഞാൻ Bucks ഉപയോഗിക്കുന്നു. നിങ്ങളും ചേരൂ!"
                default:
                    if let q = gap.sanitizedQuery { return "\(gap.place) ൽ ആളുകൾ Bucks-ൽ \"\(q)\" തിരയുന്നു. നിങ്ങളുടെ കട/സേവനം സൗജന്യമായി ചേർക്കൂ (0% കമ്മീഷൻ)." }
                    return "\(gap.place) ൽ നിങ്ങളുടെ കട അല്ലെങ്കിൽ സേവനം Bucks-ൽ സൗജന്യമായി ചേർക്കൂ — 0% കമ്മീഷൻ."
                }
            case .ta:
                switch gap.kind {
                case .autoDriver: return "\(gap.place) பகுதியில் மக்கள் Bucks-ல் ஆட்டோ தேடுகிறார்கள். இலவசமாக இணையுங்கள் — 0% கமிஷன், நேரடி UPI."
                case .cabDriver: return "\(gap.place) பகுதியில் மக்கள் Bucks-ல் கேப் தேடுகிறார்கள். இலவசமாக இணையுங்கள் — 0% கமிஷன், நேரடி UPI."
                case .driver: return "\(gap.place) பகுதியில் உங்கள் ஆட்டோ/கேப்பை Bucks-ல் சேர்க்கவும் — 0% கமிஷன், நேரடி UPI."
                case .deliveryRider: return "\(gap.place) அருகில் டெலிவரி ரைடர்கள் தேவை. 100% டெலிவரி கட்டணமும் உங்களுக்கே."
                case .jobEmployer: return "\(gap.place) பகுதியில் ஆள் தேவையா? Bucks-ல் இலவசமாக வேலை பதிவு செய்யுங்கள்."
                case .people, .explore, .coldArea: return "\(gap.place) உள்ளூர் கடைகள் மற்றும் பயணங்களுக்கு நான் Bucks பயன்படுத்துகிறேன். நீங்களும் இணையுங்கள்!"
                default:
                    if let q = gap.sanitizedQuery { return "\(gap.place) பகுதியில் மக்கள் Bucks-ல் \"\(q)\" தேடுகிறார்கள். உங்கள் கடை/சேவையை இலவசமாக சேர்க்கவும் (0% கமிஷன்)." }
                    return "\(gap.place) பகுதியில் உங்கள் கடை அல்லது சேவையை Bucks-ல் இலவசமாக சேர்க்கவும் — 0% கமிஷன்."
                }
            case .en:
                switch gap.kind {
                case .autoDriver: return "People in \(gap.place) are looking for autos on Bucks. Join free — keep 100% of your fare (0% commission) with direct UPI payment."
                case .cabDriver: return "People in \(gap.place) are looking for cabs on Bucks. Join free — keep 100% of your fare (0% commission) with direct UPI payment."
                case .driver: return "People in \(gap.place) are looking for rides on Bucks. Add your auto or cab free — 0% commission and direct UPI payment."
                case .deliveryRider: return "Bucks needs delivery riders near \(gap.place). Use your bike or scooter, go online anytime, and keep 100% of your delivery fee."
                case .shop:
                    if let q = gap.sanitizedQuery { return "People in \(gap.place) are searching for \"\(q)\" on Bucks. List your shop or service free — 0% commission." }
                    return "List your shop free on Bucks in \(gap.place) — 0% commission and keep 100% of your orders."
                case .servicePro:
                    if let q = gap.sanitizedQuery { return "People in \(gap.place) are looking for \(q) on Bucks. Create your free service profile — 0% commission." }
                    return "People in \(gap.place) are looking for local pros on Bucks. List your service free — 0% commission."
                case .organization: return "List your company, group or institution free on Bucks in \(gap.place) so locals can discover you."
                case .asset: return "Have a property, rental or asset near \(gap.place)? List it free on Bucks with 0% commission."
                case .jobEmployer: return "Hiring in \(gap.place)? Post jobs free on Bucks and reach locals nearby."
                case .people: return "Hey! I'm on Bucks for local shops, food, rides & updates in \(gap.place). Join so we can sync and chat."
                case .explore: return "Share moments, videos and local updates on Bucks in \(gap.place). Join and sync with me!"
                case .coldArea: return "I'm on Bucks — local shops, food, rides & services in \(gap.place), run by locals with 0% commission. Join me!"
                }
            }
        }()
        let link = referralLink(role: gap.kind.role, area: gap.place, shortCode: shortCode, uuid: uuid, includeUuid: includeUuid, serviceKey: gap.serviceKey, fallbackUrl: fallbackUrl)
        var idLines: [String] = []
        let cleanCode = shortCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCode.isEmpty { idLines.append("Referral ID: \(cleanCode)") }
        let cleanUuid = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if includeUuid && !cleanUuid.isEmpty { idLines.append("UUID: \(cleanUuid)") }
        let idBlock = idLines.isEmpty ? "" : idLines.joined(separator: "\n") + "\n"
        return "\(lead)\n\n\(idBlock)Join here: \(link)"
    }
}
