import SwiftUI
import BucksCore

/// The About tab's editors (Android's ProEditors.kt): intro, and one row of experience, education, skills or certifications.
/// Saves straight to my rows (row-level security lets only me write them), then `onSaved` reloads the tab.
struct ProEditorSheet: View {
    let editor: ProEditor
    let meId: String
    let onSaved: () async -> Void
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var error: String?

    // One set of fields covers every editor; each uses its own.
    @State private var a = ""      // headline · title · course · skill name · certificate name
    @State private var b = ""      // summary · org · institute · issuer
    @State private var c = ""      // location · grade · credential id
    @State private var d = ""      // description
    @State private var years = ""  // years of experience · skill years
    @State private var openTo: Set<String> = []
    @State private var level = "INTERMEDIATE"
    @State private var startY = Calendar.current.component(.year, from: Date())
    @State private var startM = 1
    @State private var endY = Calendar.current.component(.year, from: Date())
    @State private var endM = 1
    @State private var hasStart = true
    @State private var hasEnd = false
    @State private var seeded = false

    private var thisYear: Int { Calendar.current.component(.year, from: Date()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
                fields
                if let error { Notice(error).padding(.top, 12) }
                PrimaryButton(busy ? "Saving…" : "Save", enabled: !busy && valid) { save() }.padding(.top, 18)
                if existingId != nil { GhostButton("Remove") { confirmDelete = true }.padding(.top, 8) }
                GhostButton("Cancel") { dismiss() }.padding(.top, 8)
            }
            .padding(.horizontal, Gutter).padding(.top, 24).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.large])
        .onAppear(perform: seed)
        .bucksConfirm(isPresented: $confirmDelete, title: "Remove this?", message: "It's taken off your profile.", confirmTitle: "Remove", cancelTitle: "Keep", destructive: true) { remove() }
    }

    private var title: String {
        switch editor {
        case .intro(let p): p == nil ? "Your professional profile" : "Edit intro"
        case .experience(let x): x == nil ? "Add experience" : "Edit experience"
        case .education(let x): x == nil ? "Add education" : "Edit education"
        case .skill(let x): x == nil ? "Add a skill" : "Edit skill"
        case .certification(let x): x == nil ? "Add a certification" : "Edit certification"
        }
    }
    private var existingId: String? {
        switch editor {
        case .intro: nil
        case .experience(let x): x?.id
        case .education(let x): x?.id
        case .skill(let x): x?.id
        case .certification(let x): x?.id
        }
    }
    private var valid: Bool {
        switch editor {
        case .intro: true
        case .experience: !trim(a).isEmpty && (!hasEnd || ProDates.iso(endY, endM) >= ProDates.iso(startY, startM))
        case .education: !trim(a).isEmpty && (!hasStart || !hasEnd || endY >= startY)
        case .skill, .certification: !trim(a).isEmpty
        }
    }

    @ViewBuilder private var fields: some View {
        switch editor {
        case .intro:
            BucksField($a, label: "Headline", placeholder: "e.g. Electrician · 8 years")
            BucksField($b, label: "About", placeholder: "What you do and what you're good at", singleLine: false, minLines: 4).padding(.top, 12)
            BucksField($years, label: "Years of experience", placeholder: "e.g. 8", keyboard: .number).padding(.top, 12)
            FieldLabel("Open to").padding(.top, 12)
            FlowLayout(spacing: 8) {
                ForEach(["WORK", "GIGS", "HIRING"], id: \.self) { k in
                    BucksChip(ProText.openTo(k), selected: openTo.contains(k)) { if openTo.contains(k) { openTo.remove(k) } else { openTo.insert(k) } }
                }
            }
        case .experience:
            BucksField($a, label: "Title", placeholder: "e.g. Senior electrician")
            BucksField($b, label: "Company or employer", placeholder: "Optional").padding(.top, 12)
            BucksField($c, label: "Location", placeholder: "Optional").padding(.top, 12)
            monthYear("Started", y: $startY, m: $startM).padding(.top, 12)
            Toggle("I work here now", isOn: Binding(get: { !hasEnd }, set: { hasEnd = !$0 })).tint(BucksColor.primary).padding(.top, 12)
            if hasEnd { monthYear("Ended", y: $endY, m: $endM).padding(.top, 8) }
            BucksField($d, label: "What you did", placeholder: "Optional", singleLine: false, minLines: 3).padding(.top, 12)
        case .education:
            BucksField($a, label: "Course or qualification", placeholder: "e.g. ITI Electrician")
            BucksField($b, label: "School, college or institute", placeholder: "Optional").padding(.top, 12)
            Toggle("Add years", isOn: $hasStart).tint(BucksColor.primary).padding(.top, 12)
            if hasStart {
                yearPicker("From", $startY).padding(.top, 8)
                Toggle("Finished", isOn: $hasEnd).tint(BucksColor.primary).padding(.top, 8)
                if hasEnd { yearPicker("To", $endY).padding(.top, 8) }
            }
            BucksField($c, label: "Grade", placeholder: "Optional").padding(.top, 12)
        case .skill:
            BucksField($a, label: "Skill", placeholder: "e.g. House wiring")
            FieldLabel("Level").padding(.top, 12)
            HStack(spacing: 8) { ForEach(["BEGINNER", "INTERMEDIATE", "EXPERT"], id: \.self) { k in BucksChip(ProText.level(k), selected: level == k) { level = k } } }
            BucksField($years, label: "Years", placeholder: "Optional", keyboard: .number).padding(.top, 12)
        case .certification:
            BucksField($a, label: "Name", placeholder: "e.g. Wireman licence")
            BucksField($b, label: "Issued by", placeholder: "Optional").padding(.top, 12)
            Toggle("Add issue date", isOn: $hasStart).tint(BucksColor.primary).padding(.top, 12)
            if hasStart { monthYear("Issued", y: $startY, m: $startM).padding(.top, 8) }
            Toggle("It expires", isOn: $hasEnd).tint(BucksColor.primary).padding(.top, 8)
            if hasEnd { monthYear("Expires", y: $endY, m: $endM, future: true).padding(.top, 8) }
            BucksField($c, label: "Credential ID", placeholder: "Optional").padding(.top, 12)
        }
    }

    private func monthYear(_ label: String, y: Binding<Int>, m: Binding<Int>, future: Bool = false) -> some View {
        HStack {
            Text(label).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
            Picker(label, selection: m) { ForEach(1...12, id: \.self) { Text(ProDates.months[$0 - 1]).tag($0) } }.labelsHidden()
            Picker(label, selection: y) { ForEach((1960...(thisYear + (future ? 30 : 0))).reversed(), id: \.self) { Text(String($0)).tag($0) } }.labelsHidden()
        }
    }
    private func yearPicker(_ label: String, _ y: Binding<Int>) -> some View {
        HStack {
            Text(label).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
            Picker(label, selection: y) { ForEach((1960...(thisYear + 6)).reversed(), id: \.self) { Text(String($0)).tag($0) } }.labelsHidden()
        }
    }

    private func seed() {
        guard !seeded else { return }; seeded = true
        func set(_ iso: String?, _ y: inout Int, _ m: inout Int) -> Bool { guard let iso, let p = ProDates.parts(iso) else { return false }; y = p.y; m = p.m; return true }
        switch editor {
        case .intro(let p):
            a = p?.headline ?? ""; b = p?.summary ?? ""; years = p?.yearsExperience.map(String.init) ?? ""; openTo = Set(p?.openTo ?? [])
        case .experience(let x):
            hasEnd = false
            if let x { a = x.title; b = x.org; c = x.location; d = x.description; _ = set(x.startMonth, &startY, &startM); hasEnd = set(x.endMonth, &endY, &endM) }
        case .education(let x):
            hasStart = false; hasEnd = false
            if let x { a = x.course; b = x.institute; c = x.grade
                if let s = x.startYear { hasStart = true; startY = s }
                if let e = x.endYear { hasStart = true; hasEnd = true; endY = e } }
        case .skill(let x):
            if let x { a = x.name; level = x.level; years = x.years.map(String.init) ?? "" }
        case .certification(let x):
            hasStart = false; hasEnd = false
            if let x { a = x.name; b = x.issuer; c = x.credentialId; hasStart = set(x.issuedOn, &startY, &startM); hasEnd = set(x.expiresOn, &endY, &endM) }
        }
    }

    private func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func int(_ s: String, max: Int = 60) -> Int? { Int(trim(s)).map { Swift.min(Swift.max($0, 0), max) } }

    private func save() {
        busy = true; error = nil
        Task {
            do {
                let be = Backend.shared
                switch editor {
                case .intro:
                    try await be.saveProProfile(me: meId, ["headline": String(trim(a).prefix(120)), "summary": String(trim(b).prefix(2000)),
                                                          "years_experience": int(years), "open_to": ["WORK", "GIGS", "HIRING"].filter(openTo.contains)])
                case .experience(let x):
                    let f: [String: Any?] = ["title": String(trim(a).prefix(100)), "org": String(trim(b).prefix(100)), "location": String(trim(c).prefix(80)),
                                             "start_month": ProDates.iso(startY, startM), "end_month": hasEnd ? ProDates.iso(endY, endM) : nil, "description": String(trim(d).prefix(1000))]
                    if let x { try await be.editProItem(.experience, id: x.id, f) } else { try await be.addProItem(.experience, me: meId, f) }
                case .education(let x):
                    let f: [String: Any?] = ["course": String(trim(a).prefix(120)), "institute": String(trim(b).prefix(120)), "grade": String(trim(c).prefix(40)),
                                             "start_year": hasStart ? startY : nil, "end_year": hasStart && hasEnd ? endY : nil]
                    if let x { try await be.editProItem(.education, id: x.id, f) } else { try await be.addProItem(.education, me: meId, f) }
                case .skill(let x):
                    let f: [String: Any?] = ["name": String(trim(a).prefix(60)), "level": level, "years": int(years)]
                    if let x { try await be.editProItem(.skills, id: x.id, f) } else { try await be.addProItem(.skills, me: meId, f) }
                case .certification(let x):
                    let f: [String: Any?] = ["name": String(trim(a).prefix(120)), "issuer": String(trim(b).prefix(120)), "credential_id": String(trim(c).prefix(80)),
                                             "issued_on": hasStart ? ProDates.iso(startY, startM) : nil, "expires_on": hasEnd ? ProDates.iso(endY, endM) : nil]
                    if let x { try await be.editProItem(.certifications, id: x.id, f) } else { try await be.addProItem(.certifications, me: meId, f) }
                }
                await onSaved(); session.toast("Saved."); dismiss()
            } catch { self.error = friendlyError(error) }
            busy = false
        }
    }

    private func remove() {
        guard let id = existingId else { return }
        let section: ProSection
        switch editor {
        case .experience: section = .experience
        case .education: section = .education
        case .skill: section = .skills
        case .certification: section = .certifications
        case .intro: return
        }
        busy = true
        Task {
            do { try await Backend.shared.removeProItem(section, id: id); await onSaved(); session.toast("Removed."); dismiss() }
            catch { self.error = friendlyError(error) }
            busy = false
        }
    }
}
