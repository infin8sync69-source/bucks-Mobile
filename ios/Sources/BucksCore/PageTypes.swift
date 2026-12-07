import Foundation

/// A group of Business / Organization page types: one Home/Services tile and discovery group.
public struct PageGroup: Hashable, Sendable, Identifiable {
    public var key: String
    public var label: String
    public var examples: String
    public var symbol: String
    public var services: [String]
    public var id: String { key }
}

/// What a BUSINESS listing can be (mirrors `supabase/migrations/page_types.sql` and Android `ui/PageTypes.kt`):
/// retail shops, online D2C stores, local services, IT/software companies, non-IT firms, manufacturers,
/// schools/colleges, hospitals, NGOs, community groups, places of worship, and associations.
public struct PageType: Hashable, Sendable, Identifiable {
    public var key: String
    public var group: String
    public var label: String
    public var blurb: String
    public var symbol: String
    public var service: String
    public var tabs: [String]
    public var catalogueLabel: String?
    public var itemKinds: [String]
    public var cta: String
    public var ctaLabel: String
    public var reviews: Bool
    public var docs: [String]
    public var id: String { key }

    public var isShop: Bool { group == "SHOPS" }
    public var sellsProducts: Bool { itemKinds.contains("PRODUCT") }
    public var newItemKind: String { itemKinds.first ?? "SERVICE" }

    public var outcomeSummary: String {
        switch cta {
        case "CART": "Add items to cart and order with delivery or pickup."
        case "BOOK": "Browse services and book a visit or slot."
        case "QUOTE": "View services or catalogue and request a quote."
        case "ENQUIRE": key == "SCHOOL_COLLEGE" ? "Explore courses, campus, and send an admission enquiry." : "Review services and send an enquiry."
        case "VOLUNTEER": "See active programs and volunteer or support."
        case "JOIN": "See events and join the community or association."
        case "HIRE": "Meet the team, view capabilities, and hire."
        default: "View timings, events, updates, and directions."
        }
    }

    public var namePlaceholder: String {
        switch group {
        case "SHOPS": "Sri Lakshmi Stores"
        case "LOCAL_SERVICES": "Glow Family Salon"
        case "COMPANIES": key == "IT_COMPANY" ? "Nimbus Software Pvt Ltd" : "Apex Advisory & Partners"
        case "COMMUNITY": "Sunrise Foundation"
        default: key == "SCHOOL_COLLEGE" ? "St Mary's School & College" : key == "HOSPITAL" ? "City Care Hospital" : "Greenwood Residents Association"
        }
    }

    public var categoryLabel: String {
        switch group {
        case "SHOPS": "Type of business"
        case "LOCAL_SERVICES": "Type of service"
        case "COMPANIES": "Industry or practice area"
        case "COMMUNITY": "Focus area"
        default: "Institution type"
        }
    }

    public var registrationLabel: String {
        key == "SCHOOL_COLLEGE" ? "Affiliation or registration no." : "Registration / GSTIN / Udyam"
    }
}

/// Registry of all 13 business/organization page types plus searchable multi-sector categories (IT, Non-IT, Schools, Institutions, etc.).
public enum PageTypes {
    public static let itemKinds = ["PRODUCT", "SERVICE", "PROGRAM", "EVENT"]
    public static let catalogueLabelMax = 24

    public static let groups: [PageGroup] = [
        PageGroup(key: "SHOPS", label: "Shops & stores", examples: "Restaurants, kirana, bakeries, clothing, electronics, D2C brands", symbol: "storefront.fill", services: ["FOOD", "GROCERY", "VEGETABLES", "MEAT", "SHOPPING"]),
        PageGroup(key: "LOCAL_SERVICES", label: "Local services", examples: "Salons, clinics, repair shops, gyms, laundry, tutors", symbol: "scissors", services: ["LOCAL_SERVICES"]),
        PageGroup(key: "COMPANIES", label: "Companies & firms", examples: "IT / software companies, startups, agencies, CA/legal firms, manufacturers", symbol: "building.2.fill", services: ["BIZ_PRO"]),
        PageGroup(key: "COMMUNITY", label: "NGOs & community", examples: "NGOs, charitable trusts, foundations, clubs, social groups", symbol: "person.3.fill", services: ["COMMUNITY"]),
        PageGroup(key: "INSTITUTIONS", label: "Schools & institutions", examples: "Schools, colleges, coaching institutes, hospitals, associations, temples", symbol: "building.columns.fill", services: ["INSTITUTIONS"]),
    ]

    public static let all: [PageType] = [
        PageType(key: "RETAIL_SHOP", group: "SHOPS", label: "Shop", blurb: "Restaurant, grocery, retail store. Products with prices, orders and delivery nearby.", symbol: "storefront.fill", service: "SHOPPING",
                 tabs: ["products", "feed", "about", "jobs", "reviews"], catalogueLabel: "Products", itemKinds: ["PRODUCT"], cta: "CART", ctaLabel: "Add to cart", reviews: true, docs: ["OWNER_ID", "GSTIN", "FSSAI", "SHOP_EST", "TRADE_LICENCE"]),
        PageType(key: "D2C_STORE", group: "SHOPS", label: "Online store", blurb: "Ships across India by courier. Products, orders and tracking.", symbol: "shippingbox.fill", service: "SHOPPING",
                 tabs: ["products", "about", "feed", "reviews"], catalogueLabel: "Products", itemKinds: ["PRODUCT"], cta: "CART", ctaLabel: "Add to cart", reviews: true, docs: ["OWNER_ID", "GSTIN", "UDYAM"]),
        PageType(key: "LOCAL_SERVICE", group: "LOCAL_SERVICES", label: "Local service", blurb: "Salon, dental clinic, AC repair, laundry, fitness centre. Customers book visits or services.", symbol: "scissors", service: "LOCAL_SERVICES",
                 tabs: ["services", "photos", "about", "feed", "reviews"], catalogueLabel: "Services", itemKinds: ["SERVICE"], cta: "BOOK", ctaLabel: "Book", reviews: true, docs: ["OWNER_ID", "GSTIN", "TRADE_LICENCE", "SHOP_EST"]),
        PageType(key: "IT_COMPANY", group: "COMPANIES", label: "IT & software company", blurb: "Software, SaaS, AI/data, cloud, mobile/web apps, cybersecurity, digital agencies.", symbol: "chevron.left.forwardslash.chevron.right", service: "BIZ_PRO",
                 tabs: ["services", "photos", "about", "team", "jobs", "reviews", "feed"], catalogueLabel: "Services", itemKinds: ["SERVICE"], cta: "QUOTE", ctaLabel: "Get a quote", reviews: true, docs: ["OWNER_ID", "GSTIN", "UDYAM"]),
        PageType(key: "COLLECTIVE", group: "COMPANIES", label: "Agency / collective", blurb: "Creative studio, engineering collective, consultants working together.", symbol: "person.2.fill", service: "BIZ_PRO",
                 tabs: ["team", "services", "photos", "about", "reviews", "feed"], catalogueLabel: "Services", itemKinds: ["SERVICE"], cta: "HIRE", ctaLabel: "Hire us", reviews: true, docs: ["OWNER_ID", "GSTIN"]),
        PageType(key: "PRO_FIRM", group: "COMPANIES", label: "Non-IT / professional firm", blurb: "Accounting, CA, legal, architecture, HR/recruitment, consulting, corporate office.", symbol: "briefcase.fill", service: "BIZ_PRO",
                 tabs: ["services", "about", "team", "reviews", "feed"], catalogueLabel: "Services", itemKinds: ["SERVICE"], cta: "ENQUIRE", ctaLabel: "Enquire", reviews: true, docs: ["OWNER_ID", "GSTIN", "UDYAM"]),
        PageType(key: "MANUFACTURER", group: "COMPANIES", label: "Manufacturer / wholesaler", blurb: "Factory, industrial supplier, B2B distributor. Per-unit catalogue with quote requests.", symbol: "cube.box.fill", service: "BIZ_PRO",
                 tabs: ["services", "about", "jobs", "reviews", "feed"], catalogueLabel: "Catalogue", itemKinds: ["SERVICE"], cta: "QUOTE", ctaLabel: "Get a quote", reviews: true, docs: ["OWNER_ID", "GSTIN", "UDYAM"]),
        PageType(key: "NGO_CHARITY", group: "COMMUNITY", label: "NGO / charity", blurb: "Non-profit organization, charitable trust, or foundation. Programs, volunteers, updates.", symbol: "heart.circle.fill", service: "COMMUNITY",
                 tabs: ["about", "programs", "jobs", "team", "feed", "reviews"], catalogueLabel: "Programs", itemKinds: ["PROGRAM"], cta: "VOLUNTEER", ctaLabel: "Volunteer", reviews: true, docs: ["OWNER_ID", "NGO_REG"]),
        PageType(key: "COMMUNITY_GROUP", group: "COMMUNITY", label: "Community group", blurb: "Clubs, civic groups, interest communities hosting events and updates.", symbol: "person.3.fill", service: "COMMUNITY",
                 tabs: ["about", "events", "feed", "team"], catalogueLabel: "Events", itemKinds: ["EVENT", "SERVICE"], cta: "JOIN", ctaLabel: "Join", reviews: false, docs: ["OWNER_ID"]),
        PageType(key: "SCHOOL_COLLEGE", group: "INSTITUTIONS", label: "School / college", blurb: "K-12 schools, colleges, universities, coaching centres, preschools, academies.", symbol: "graduationcap.fill", service: "INSTITUTIONS",
                 tabs: ["about", "programs", "photos", "team", "jobs", "feed", "reviews"], catalogueLabel: "Programs", itemKinds: ["PROGRAM"], cta: "ENQUIRE", ctaLabel: "Admission enquiry", reviews: true, docs: ["OWNER_ID", "NGO_REG", "AFFILIATION"]),
        PageType(key: "HOSPITAL", group: "INSTITUTIONS", label: "Hospital / medical centre", blurb: "Hospitals, specialty clinics, diagnostics, and wellness institutions.", symbol: "cross.case.fill", service: "INSTITUTIONS",
                 tabs: ["about", "services", "team", "feed", "reviews"], catalogueLabel: "Services", itemKinds: ["SERVICE"], cta: "BOOK", ctaLabel: "Book a visit", reviews: true, docs: ["OWNER_ID", "GSTIN"]),
        PageType(key: "WORSHIP_PLACE", group: "INSTITUTIONS", label: "Place of worship", blurb: "Temple, mosque, church, gurudwara, prayer centre. Timings, events, and updates.", symbol: "building.columns.fill", service: "INSTITUTIONS",
                 tabs: ["about", "events", "photos", "feed"], catalogueLabel: "Events", itemKinds: ["EVENT"], cta: "DIRECTIONS", ctaLabel: "Directions", reviews: false, docs: ["OWNER_ID", "NGO_REG"]),
        PageType(key: "ASSOCIATION", group: "INSTITUTIONS", label: "Association / society", blurb: "Resident welfare association (RWA), alumni network, or trade society.", symbol: "person.badge.shield.checkmark.fill", service: "INSTITUTIONS",
                 tabs: ["about", "events", "team", "jobs", "feed"], catalogueLabel: "Events", itemKinds: ["EVENT", "SERVICE"], cta: "JOIN", ctaLabel: "Join", reviews: false, docs: ["OWNER_ID", "NGO_REG"]),
    ]

    public static func byKey(_ key: String?) -> PageType? { all.first { $0.key == key } }
    public static func group(_ key: String?) -> PageGroup? { groups.first { $0.key == key } }
    public static func inGroup(_ group: String) -> [PageType] { all.filter { $0.group == group } }

    public static func of(_ l: ListingRow) -> PageType? {
        guard l.kind == "BUSINESS" else { return nil }
        return byKey(l.typeKey) ?? byKey(l.details["ships_india"]?.bool == true ? "D2C_STORE" : "RETAIL_SHOP")
    }

    public static func of(_ h: SearchHit) -> PageType? {
        guard h.kind == "BUSINESS" else { return nil }
        return byKey(h.typeKey) ?? byKey(h.details["ships_india"]?.bool == true ? "D2C_STORE" : "RETAIL_SHOP")
    }

    public static func badge(kind: String, typeKey: String?, ships: Bool = false) -> String {
        guard kind == "BUSINESS" else { return kindLabel(kind) }
        return (byKey(typeKey) ?? byKey(ships ? "D2C_STORE" : "RETAIL_SHOP"))?.label ?? "Business"
    }

    public static func kindLabel(_ kind: String) -> String {
        switch kind { case "BUSINESS": "Business"; case "SKILL": "Skill"; case "DRIVER": "Driver"; case "ASSET": "Asset"; default: "Listing" }
    }

    public static func kindPlural(_ k: String) -> String {
        switch k { case "PRODUCT": "Products"; case "PROGRAM": "Programs"; case "EVENT": "Events"; default: "Services" }
    }

    public static func kindNoun(_ k: String) -> String {
        switch k { case "PRODUCT": "product"; case "PROGRAM": "program"; case "EVENT": "event"; default: "service" }
    }

    public static func defaultKinds(kind: String, type: PageType?) -> [String] {
        if let type { return type.itemKinds }
        return kind == "SKILL" ? ["SERVICE"] : []
    }

    public static func defaultLabel(kind: String, type: PageType?, kinds: [String]) -> String {
        if kind == "ASSET" { return "Pricing" }
        if kind == "DRIVER" { return "Rides" }
        if let type, kinds == type.itemKinds, let label = type.catalogueLabel { return label }
        let names = kinds.map(kindPlural)
        switch names.count {
        case 0: return "Services"
        case 1: return names[0]
        case 2: return "\(names[0]) & \(names[1])"
        case 3: return "\(names[0]), \(names[1]) & \(names[2])"
        default: return "\(names[0]), \(names[1]), \(names[2]) & \(names[3])"
        }
    }
}

/// Multi-sector searchable category catalog covering IT, Non-IT corporate, Schools/Colleges, Institutions, NGOs, Services & Shops.
public enum CategoryCatalog {
    public static let businessGroups: [(group: String, items: [String])] = [
        ("IT and digital", ["IT services", "Software company", "SaaS startup", "Mobile app agency", "Web design agency", "Digital marketing", "Cloud and hosting", "Cybersecurity", "AI and data", "IT training", "Cyber cafe", "Computer sales"]),
        ("Non-IT & corporate services", ["Non-IT corporate", "Accounting and tax", "Legal", "Business consulting", "BPO and operations", "HR and recruitment", "Insurance", "Financial advisor", "Architect", "Event management", "Travel agency", "Photography studio", "Notary"]),
        ("Education & schools", ["School", "College", "University", "Coaching centre", "Tuition centre", "Preschool", "Skill training", "Language institute", "Music school", "Driving school", "Library"]),
        ("Health and care", ["Hospital", "Clinic", "Dental clinic", "Diagnostic lab", "Physiotherapy", "Ayurveda", "Eye care", "Veterinary clinic", "Pet shop"]),
        ("Community & institutions", ["NGO", "Charity trust", "Community group", "Resident association", "Place of worship", "Club", "Foundation", "Self-help group", "Cooperative", "Alumni association"]),
        ("Beauty and wellness", ["Salon", "Spa", "Barber", "Beauty parlour", "Gym", "Yoga studio", "Dance studio", "Meditation centre"]),
        ("Repair and home services", ["Mobile repair", "Appliance repair", "Computer repair", "Tailor", "Laundry and dry cleaning", "Cleaning service", "Pest control", "Packers and movers", "Interior design", "Construction", "Security services", "Courier", "Printing and xerox"]),
        ("Food and drink", ["Restaurant", "Cafe", "Bakery", "Sweets", "Cloud kitchen", "Tiffin", "Catering", "Juice bar", "Ice cream", "Street food", "Food truck"]),
        ("Grocery and daily needs", ["Grocery", "Supermarket", "Dairy", "Kirana", "Organic store"]),
        ("Fresh produce", ["Vegetables", "Fruits"]),
        ("Meat and fish", ["Chicken", "Mutton", "Fish", "Eggs"]),
        ("Fashion and lifestyle", ["Clothing", "Footwear", "Jewellery", "Bags and accessories", "Handloom and crafts", "Gifts", "Toys", "Books", "Stationery", "Cosmetics store", "Optical"]),
        ("Home and electronics", ["Electronics", "Mobile and accessories", "Appliances", "Furniture", "Hardware", "Paint and tiles", "Kitchenware", "Home decor", "Lighting"]),
        ("Automotive", ["Garage", "Car wash", "Showroom", "Spare parts", "Tyre shop", "Bike repair"]),
        ("Manufacturing & B2B", ["Manufacturing unit", "Wholesale trader", "Import and export", "Logistics hub", "Printing press", "Packaging", "Fabrication", "Farm produce", "Nursery and plants"]),
        ("Property", ["Property owner", "Real estate agent", "Builder"]),
    ]

    public static let skillGroups: [(group: String, items: [String])] = [
        ("IT and software", ["Software developer", "Web developer", "Mobile app developer", "UI/UX designer", "Data analyst", "Data scientist", "AI and ML engineer", "DevOps and cloud", "Cybersecurity", "QA tester", "IT support", "Digital marketer", "SEO specialist"]),
        ("Business and professional", ["Accountant", "Tax consultant", "Lawyer", "Architect", "Civil engineer", "Business consultant", "Recruiter", "Insurance agent", "Financial planner", "Notary"]),
        ("Teaching and training", ["Tutor", "Maths tutor", "Science tutor", "English tutor", "Language teacher", "Music teacher", "Art teacher", "Yoga instructor", "Fitness trainer", "Coding instructor", "Exam coach"]),
        ("Home services", ["Plumber", "Electrician", "Carpenter", "Painter", "Cleaner", "AC technician", "Appliance technician", "Mason", "Welder", "Gardener", "Pest control", "Handyman", "Interior designer", "CCTV installer"]),
        ("Design and creative", ["Designer", "Graphic designer", "Illustrator", "Video editor", "Animator", "Photographer", "Videographer", "Content writer", "Translator", "Makeup artist"]),
        ("Health and care", ["Doctor", "Nurse", "Physiotherapist", "Dietitian", "Counsellor", "Caregiver", "Veterinarian"]),
        ("Food and events", ["Chef", "Cook", "Caterer", "Baker", "Wedding planner", "Event host", "Decorator"]),
        ("Beauty and wellness", ["Beautician", "Hair stylist", "Barber", "Massage therapist"]),
        ("Drivers and logistics", ["Driver", "Delivery partner", "Mover"]),
        ("Other trades", ["Tailor", "Mechanic", "Bike mechanic", "Tow operator"]),
    ]

    /// Clean user-entered category: collapsed whitespace, title-cased first letter, 2–40 safe chars.
    public static func clean(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard (2...40).contains(s.count) else { return nil }
        let ok = s.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) || " &/,'.()+-".unicodeScalars.contains($0) }
        guard ok else { return nil }
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

public struct CategorySuggestion: Codable, Hashable, Sendable {
    public var category: String
    public var uses: Int
    public init(category: String, uses: Int = 1) {
        self.category = category
        self.uses = uses
    }
}

public extension Backend {
    func categorySuggestions(kind: String, q: String = "") async throws -> [CategorySuggestion] {
        try await rpcList("category_suggestions", ["p_kind": kind, "p_q": q])
    }
}
