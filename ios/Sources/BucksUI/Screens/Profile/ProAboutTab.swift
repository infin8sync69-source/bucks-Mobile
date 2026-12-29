import SwiftUI
import BucksCore

/// A person's About tab as a professional profile, LinkedIn style (QA BUG-058; Android's ProAboutTab in ProProfileScreen.kt).
/// Area, Bucks ID and bio first; then headline, what they're open to, about, experience, education, skills, certifications and the
/// services they offer. On my own profile every section is edited right here. What others see is up to row-level security.
struct ProAboutTab: View {
    let profileId: String?
    let name: String, area: String, bio: String, code: String?
    let mine: Bool
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var data: ProBundle?
    @State private var failed = false
    @State private var editor: ProEditor?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PersonAboutTab(name: name, area: area, bio: bio, code: code)
            content.padding(.horizontal, Gutter).padding(.bottom, 24)
        }
        .task(id: profileId) { await load() }
        .sheet(item: $editor) { e in
            ProEditorSheet(editor: e, meId: session.me?.id ?? "") { await load() }
                .environment(session)
        }
    }

    @ViewBuilder private var content: some View {
        if let d = data {
            if let p = d.profile { sections(p, d) }
            else if mine { startCard }
        } else if failed {
            VStack(alignment: .leading, spacing: 10) {
                Muted("Couldn't load the professional profile.")
                SmallButton("Try again") { Task { await load() } }.fixedSize()
            }
        } else { SkeletonLines(lines: 4).padding(.top, 8) }
    }

    private func load() async {
        guard let id = profileId else { return }
        failed = false
        do { data = try await Backend.shared.proBundle(profileId: id, mine: mine) } catch is CancellationError {} catch { failed = data == nil }
    }

    private var startCard: some View {
        BucksCard(tint: true) {
            Text("Add your professional profile").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted("Your headline, experience, education and skills, like a CV people can see on your profile. You choose who sees it.").padding(.top, 4)
            PrimaryButton("Start") { editor = .intro(nil) }.padding(.top, 14)
        }
    }

    private func sections(_ p: ProProfileRow, _ d: ProBundle) -> some View {
        let hidden = Set(p.hiddenSections)
        func shown(_ k: String) -> Bool { mine || !hidden.contains(k) }
        return VStack(alignment: .leading, spacing: 14) {
            header(p)
            if !p.summary.isEmpty || mine {
                card("About", icon: "text.alignleft", action: mine ? { editor = .intro(p) } : nil, actionIcon: "pencil") {
                    if p.summary.isEmpty { Muted("Say what you do and what you're good at.") }
                    else { Text(p.summary).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if shown("EXPERIENCE") && (mine || !d.experience.isEmpty) {
                card("Experience", icon: "briefcase", action: mine ? { editor = .experience(nil) } : nil, hiddenNote: mine && hidden.contains("EXPERIENCE")) {
                    if d.experience.isEmpty { Muted("Add where you've worked.") }
                    ForEach(Array(d.experience.enumerated()), id: \.element.id) { i, x in
                        if i > 0 { BucksDivider().padding(.vertical, 10) }
                        item(editable: mine, onTap: { editor = .experience(x) }) {
                            Text(x.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            let where_ = [x.org, x.location].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !where_.isEmpty { Muted(where_) }
                            Muted(ProDates.range(x.startMonth, x.endMonth))
                            if !x.description.isEmpty { Text(x.description).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).padding(.top, 4).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
            }
            if shown("EDUCATION") && (mine || !d.education.isEmpty) {
                card("Education", icon: "graduationcap", action: mine ? { editor = .education(nil) } : nil, hiddenNote: mine && hidden.contains("EDUCATION")) {
                    if d.education.isEmpty { Muted("Add your school, college or training.") }
                    ForEach(Array(d.education.enumerated()), id: \.element.id) { i, x in
                        if i > 0 { BucksDivider().padding(.vertical, 10) }
                        item(editable: mine, onTap: { editor = .education(x) }) {
                            Text(x.course).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            if !x.institute.isEmpty { Muted(x.institute) }
                            let years = [x.startYear, x.endYear].compactMap { $0 }.map(String.init).joined(separator: " – ")
                            let line = [years.isEmpty ? nil : years, x.grade.isEmpty ? nil : x.grade].compactMap { $0 }.joined(separator: " · ")
                            if !line.isEmpty { Muted(line) }
                        }
                    }
                }
            }
            if shown("SKILLS") && (mine || !d.skills.isEmpty) {
                card("Skills", icon: "hammer", action: mine ? { editor = .skill(nil) } : nil, hiddenNote: mine && hidden.contains("SKILLS")) {
                    if d.skills.isEmpty { Muted("Add what you can do, and how well.") }
                    FlowLayout(spacing: 8) {
                        ForEach(d.skills) { s in
                            Button { if mine { editor = .skill(s) } } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: s.level == "EXPERT" ? "cellularbars" : s.level == "INTERMEDIATE" ? "chart.bar" : "chart.bar.xaxis").font(.system(size: 12))
                                    Text(s.years.map { "\(s.name) · \($0) yr" } ?? s.name).bucks(.labelLarge)
                                }
                                .foregroundStyle(BucksColor.onSurface).padding(.horizontal, 12).frame(minHeight: 36)
                                .background(Capsule().strokeBorder(BucksColor.outline, lineWidth: 1))
                            }.buttonStyle(.plain).disabled(!mine).accessibilityLabel("\(s.name), \(ProText.level(s.level))")
                        }
                    }
                }
            }
            if shown("CERTIFICATIONS") && (mine || !d.certifications.isEmpty) {
                card("Certifications", icon: "rosette", action: mine ? { editor = .certification(nil) } : nil, hiddenNote: mine && hidden.contains("CERTIFICATIONS")) {
                    if d.certifications.isEmpty { Muted("Add licences and certificates.") }
                    ForEach(Array(d.certifications.enumerated()), id: \.element.id) { i, x in
                        if i > 0 { BucksDivider().padding(.vertical, 10) }
                        item(editable: mine, onTap: { editor = .certification(x) }) {
                            Text(x.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            let line = [x.issuer.isEmpty ? nil : x.issuer, x.issuedOn.map { "Issued \(ProDates.month($0))" },
                                        x.expiresOn.map { ProDates.expired($0) ? "Expired \(ProDates.month($0))" : "Valid till \(ProDates.month($0))" }].compactMap { $0 }.joined(separator: " · ")
                            if !line.isEmpty { Muted(line) }
                            if !x.credentialId.isEmpty { Muted("Credential ID \(x.credentialId)") }
                        }
                    }
                }
            }
            if shown("SERVICES") && (mine || !d.services.isEmpty) {
                card("Services", icon: "wrench.and.screwdriver", action: mine ? { router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) } : nil, hiddenNote: mine && hidden.contains("SERVICES")) {
                    if d.services.isEmpty { Muted("Make a page for a service you offer.") }
                    ForEach(d.services) { l in
                        Button { router.push(.listing(l.id)) } label: {
                            HStack(spacing: 12) {
                                Avatar(systemImage: "wrench.and.screwdriver", size: 40, tinted: false)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(l.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                    Muted([l.category, l.area].filter { !$0.isEmpty }.joined(separator: " · "))
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if l.status != "LIVE" { PillWarn("Not live") }
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func header(_ p: ProProfileRow) -> some View {
        let avatarUrl: String? = mine ? session.me?.photoUrl : profileId.flatMap { session.social.photoOf($0) }
        return BucksCard(tint: true) {
            HStack(alignment: .center, spacing: 12) {
                Avatar(initials: initials(name.isEmpty ? "?" : name), size: 52, photoUrl: avatarUrl)
                VStack(alignment: .leading, spacing: 2) {
                    if !p.headline.isEmpty { Text(p.headline).bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader) }
                    else if mine { Muted("Add a headline, like \"Electrician · 8 years\".") }
                    let facts = [p.yearsExperience.map { "\($0) year\($0 == 1 ? "" : "s") experience" }, area.isEmpty ? nil : area,
                                 p.languages.isEmpty ? nil : p.languages.joined(separator: ", ")].compactMap { $0 }
                    if !facts.isEmpty { Muted(facts.joined(separator: " · ")) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let pid = profileId {
                    Button { router.push(.moments(pid)) } label: {
                        Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.primary)
                            .frame(width: 40, height: 40).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("View moments")
                }
                if mine { SmallButton("Edit", tonal: true) { editor = .intro(p) }.fixedSize() }
            }
            if !p.openTo.isEmpty {
                FlowLayout(spacing: 6) { ForEach(p.openTo, id: \.self) { PillGood(ProText.openTo($0)) } }.padding(.top, 10)
            }
        }
    }

    private func card<C: View>(_ title: String, icon: String, action: (() -> Void)?, actionIcon: String = "plus", hiddenNote: Bool = false, @ViewBuilder content: () -> C) -> some View {
        BucksCard {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.primary)
                Text(title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader).frame(maxWidth: .infinity, alignment: .leading)
                if hiddenNote { PillGrey("Hidden") }
                if let action {
                    Button(action: action) {
                        Image(systemName: actionIcon).font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurface).frame(width: 40, height: 40).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(actionIcon == "plus" ? "Add to \(title)" : "Edit \(title)")
                }
            }
            VStack(alignment: .leading, spacing: 0, content: content).padding(.top, 6)
        }
    }

    private func item<C: View>(editable: Bool, onTap: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: onTap) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1, content: content).frame(maxWidth: .infinity, alignment: .leading)
                if editable { Image(systemName: "pencil").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!editable)
    }
}

/// Which editor is open on the About tab.
enum ProEditor: Identifiable {
    case intro(ProProfileRow?), experience(ProExperience?), education(ProEducation?), skill(ProSkill?), certification(ProCertification?)
    var id: String {
        switch self {
        case .intro: "intro"
        case .experience(let x): "ex-\(x?.id ?? "new")"
        case .education(let x): "ed-\(x?.id ?? "new")"
        case .skill(let x): "sk-\(x?.id ?? "new")"
        case .certification(let x): "ce-\(x?.id ?? "new")"
        }
    }
}

/// Month and year text for the Pro profile (dates are YYYY-MM-DD).
enum ProDates {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static func parts(_ iso: String) -> (y: Int, m: Int)? {
        let p = iso.prefix(10).split(separator: "-"); guard p.count >= 2, let y = Int(p[0]), let m = Int(p[1]), (1...12).contains(m) else { return nil }
        return (y, m)
    }
    static func month(_ iso: String) -> String { parts(iso).map { "\(months[$0.m - 1]) \($0.y)" } ?? iso }
    static func range(_ start: String, _ end: String?) -> String { "\(month(start)) – \(end.map(month) ?? "Present")" }
    static func expired(_ iso: String) -> Bool { String(iso.prefix(10)) < ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate]) }
    static func iso(_ y: Int, _ m: Int) -> String { String(format: "%04d-%02d-01", y, m) }
}

enum ProText {
    static func openTo(_ k: String) -> String { ["WORK": "Open to work", "GIGS": "Open to gigs", "HIRING": "Hiring"][k] ?? k }
    static func level(_ k: String) -> String { ["EXPERT": "Expert", "INTERMEDIATE": "Intermediate", "BEGINNER": "Beginner"][k] ?? k }
}
