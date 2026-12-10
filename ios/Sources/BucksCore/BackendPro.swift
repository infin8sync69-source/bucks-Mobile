import Foundation

/*
 * The Pro profile (supabase/migrations/pro_profile.sql; Android's BackendPro.kt): one professional profile per adult and its sections.
 * Row-level security decides what anyone else sees (visibility, hidden sections, blocks). CV files stay on Android for now.
 */

public struct ProProfileRow: Codable, Hashable, Sendable {
    public var profileId: String
    public var headline: String
    public var summary: String
    /// WORK, GIGS, HIRING.
    public var openTo: [String]
    public var yearsExperience: Int?
    public var languages: [String]
    /// EVERYONE (signed in), SYNCED or ONLY_ME.
    public var visibility: String
    /// EXPERIENCE, EDUCATION, SKILLS, CERTIFICATIONS, PREFERENCES, SERVICES.
    public var hiddenSections: [String]
    public var updatedAt: String?

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        profileId = try c.decode(String.self, forKey: .profileId)
        headline = (try? c.decodeIfPresent(String.self, forKey: .headline)) ?? ""
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        openTo = (try? c.decodeIfPresent([String].self, forKey: .openTo)) ?? []
        yearsExperience = try? c.decodeIfPresent(Int.self, forKey: .yearsExperience)
        languages = (try? c.decodeIfPresent([String].self, forKey: .languages)) ?? []
        visibility = (try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? "EVERYONE"
        hiddenSections = (try? c.decodeIfPresent([String].self, forKey: .hiddenSections)) ?? []
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

/// `startMonth` and `endMonth` are dates (YYYY-MM-01); `endMonth` nil means "still there".
public struct ProExperience: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var org: String
    public var location: String
    public var startMonth: String
    public var endMonth: String?
    public var description: String
}
public struct ProEducation: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var course: String
    public var institute: String
    public var startYear: Int?
    public var endYear: Int?
    public var grade: String
}
/// `level`: BEGINNER, INTERMEDIATE or EXPERT.
public struct ProSkill: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var level: String
    public var years: Int?
}
public struct ProCertification: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var issuer: String
    public var issuedOn: String?
    public var expiresOn: String?
    public var credentialId: String
}

/// Everything an About tab shows. `profile` nil: none yet (or not visible to me).
public struct ProBundle: Sendable {
    public var profile: ProProfileRow?
    public var experience: [ProExperience]
    public var education: [ProEducation]
    public var skills: [ProSkill]
    public var certifications: [ProCertification]
    public var services: [ListingRow]
    public static let empty = ProBundle(profile: nil, experience: [], education: [], skills: [], certifications: [], services: [])
}

public enum ProSection: String, Sendable {
    case experience = "pro_experience", education = "pro_education", skills = "pro_skills", certifications = "pro_certifications"
}

extension Backend {
    public func proBundle(profileId: String, mine: Bool) async throws -> ProBundle {
        let by: [Filter] = [.eq("profile_id", profileId)]
        async let p: ProProfileRow? = selectOne("pro_profiles", filters: by)
        async let ex: [ProExperience] = select(ProSection.experience.rawValue, filters: by)
        async let ed: [ProEducation] = select(ProSection.education.rawValue, filters: by)
        async let sk: [ProSkill] = select(ProSection.skills.rawValue, filters: by)
        async let ce: [ProCertification] = select(ProSection.certifications.rawValue, filters: by)
        // Services: the person's skill pages (live ones for others; all of mine but deleted, so I see what's in review).
        async let sv: [ListingRow] = select("listings", filters: [.eq("owner_id", profileId), .eq("kind", "SKILL"), mine ? .raw("status", "neq.DELETED") : .eq("status", "LIVE")])
        let rank = ["EXPERT": 0, "INTERMEDIATE": 1]
        return ProBundle(
            profile: try await p,
            experience: try await ex.sorted { a, b in (a.endMonth == nil) != (b.endMonth == nil) ? a.endMonth == nil : a.startMonth > b.startMonth },
            education: try await ed.sorted { ($0.endYear ?? $0.startYear ?? 0) > ($1.endYear ?? $1.startYear ?? 0) },
            skills: try await sk.sorted { (rank[$0.level] ?? 2, $0.name.lowercased()) < (rank[$1.level] ?? 2, $1.name.lowercased()) },
            certifications: try await ce.sorted { ($0.issuedOn ?? "") > ($1.issuedOn ?? "") },
            services: (try? await sv) ?? [])
    }
    /// Creates or updates my Pro profile's own fields (`fields` holds only the columns being set).
    public func saveProProfile(me: String, _ fields: [String: Any?]) async throws {
        var row = fields; row["profile_id"] = me
        try await upsert("pro_profiles", row)
    }
    public func addProItem(_ section: ProSection, me: String, _ fields: [String: Any?]) async throws {
        var row = fields; row["profile_id"] = me
        try await insertVoid(section.rawValue, row)
    }
    public func editProItem(_ section: ProSection, id: String, _ fields: [String: Any?]) async throws {
        try await update(section.rawValue, fields, filters: [.eq("id", id)])
    }
    public func removeProItem(_ section: ProSection, id: String) async throws {
        try await delete(section.rawValue, filters: [.eq("id", id)])
    }
}
