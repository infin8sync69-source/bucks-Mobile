import SwiftUI
import BucksCore

/// Two-step picker across all 5 PageGroups and 13 PageTypes (shops, local services,
/// IT & non-IT companies, NGOs/communities, schools/colleges/institutions) plus Skill.
struct PageTypePickerSheet: View {
    var selected: String?
    var onPick: (PageType) -> Void
    var onPickSkill: (() -> Void)? = nil
    var onDismiss: () -> Void

    @State private var groupKey: String?

    init(initialGroup: String? = nil, selected: String? = nil, onPick: @escaping (PageType) -> Void, onPickSkill: (() -> Void)? = nil, onDismiss: @escaping () -> Void) {
        self.selected = selected
        self.onPick = onPick
        self.onPickSkill = onPickSkill
        self.onDismiss = onDismiss
        _groupKey = State(initialValue: initialGroup)
    }

    private var activeGroup: PageGroup? { groupKey.flatMap { PageTypes.group($0) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let g = activeGroup {
                            Muted(g.examples).padding(.bottom, 4)
                            ForEach(PageTypes.inGroup(g.key)) { t in
                                PageTypeOptionCard(type: t, selected: t.key == selected) { onPick(t) }
                            }
                        } else {
                            Muted("Pick the kind of business, company, school, institution, or community page you want to run.").padding(.bottom, 4)
                            ForEach(PageTypes.groups) { g in
                                BucksCard(onTap: { groupKey = g.key }, padding: 14) {
                                    HStack(spacing: 12) {
                                        Avatar(systemImage: g.symbol, size: 44)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(g.label).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                            Muted(g.examples, maxLines: 2)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                                    }
                                }
                            }
                            if let onPickSkill {
                                BucksCard(onTap: onPickSkill, padding: 14) {
                                    HStack(spacing: 12) {
                                        Avatar(systemImage: "wrench.and.screwdriver.fill", size: 44)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Individual skill profile").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                            Muted("Plumber, tutor, IT developer, designer, repair technician, CA.", maxLines: 2)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Gutter).padding(.bottom, 28)
                }
            }
            .bucksBackground()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if activeGroup != nil {
                GlassIconButton("chevron.left", label: "All groups") { groupKey = nil }
            }
            Text(activeGroup?.label ?? "What are you creating?")
                .glass(.section)
                .foregroundStyle(BucksColor.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            GlassIconButton("xmark", label: "Close", action: onDismiss)
        }
        .padding(.horizontal, Gutter).padding(.top, 12).padding(.bottom, 8)
    }
}

private struct PageTypeOptionCard: View {
    let type: PageType
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        BucksCard(tint: selected, onTap: onTap, padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                Avatar(systemImage: type.symbol, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(type.label).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Spacer(minLength: 0)
                        if selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(BucksColor.primary)
                        }
                    }
                    Muted(type.blurb, maxLines: 3)
                    PillPurple(type.outcomeSummary).padding(.top, 4)
                }
            }
        }
    }
}

/// Compact summary card inside ListingEditScreen showing the chosen PageType and an option to switch it while pending.
struct PageTypeCard: View {
    let type: PageType
    let locked: Bool
    let onChange: () -> Void

    var body: some View {
        BucksCard(padding: 12) {
            HStack(spacing: 12) {
                Avatar(systemImage: type.symbol, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(type.label).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Muted(locked ? "Page type is locked once live." : type.blurb, maxLines: 2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !locked {
                    SmallButton("Change", tonal: true, action: onChange)
                }
            }
        }
        .padding(.bottom, 14)
    }
}

/// Dropdown-styled trigger button that opens CategoryPickerSheet.
struct CategoryField: View {
    let label: String
    let value: String
    var placeholder: String = "Choose category"
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label)
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Text(value.isEmpty ? placeholder : value)
                        .glass(.body)
                        .foregroundStyle(value.isEmpty ? BucksColor.glassMuted : BucksColor.onSurface)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BucksColor.onSurfaceVariant)
                }
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surface))
                .overlay(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label): \(value.isEmpty ? placeholder : value)")
        }
        .padding(.bottom, 12)
    }
}

/// Searchable sector-wide + custom free-text category picker (IT, Non-IT, Schools, Institutions, Services, Shops).
struct CategoryPickerSheet: View {
    let kind: String
    let initial: String
    var typeGroup: String? = nil
    let onPick: (String) -> Void
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var serverHits: [CategorySuggestion] = []

    private var orderedGroups: [(group: String, items: [String])] {
        let base = kind == "SKILL" ? CategoryCatalog.skillGroups : CategoryCatalog.businessGroups
        guard kind == "BUSINESS", let typeGroup else { return base }
        let preferred: [String]
        switch typeGroup {
        case "COMPANIES": preferred = ["IT and digital", "Non-IT & corporate services", "Manufacturing & B2B"]
        case "INSTITUTIONS": preferred = ["Education & schools", "Community & institutions", "Health and care"]
        case "COMMUNITY": preferred = ["Community & institutions", "Education & schools"]
        case "LOCAL_SERVICES": preferred = ["Beauty and wellness", "Repair and home services", "Health and care", "IT and digital", "Non-IT & corporate services"]
        default: preferred = ["Food and drink", "Grocery and daily needs", "Fresh produce", "Meat and fish", "Fashion and lifestyle", "Home and electronics", "Automotive", "Property"]
        }
        let first = base.filter { preferred.contains($0.group) }
        let rest = base.filter { !preferred.contains($0.group) }
        return first + rest
    }

    private var filteredGroups: [(group: String, items: [String])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return orderedGroups }
        return orderedGroups.compactMap { g in
            let matches = g.group.lowercased().contains(q)
                ? g.items
                : g.items.filter { $0.lowercased().contains(q) }
            return matches.isEmpty ? nil : (g.group, matches)
        }
    }

    private var customCandidate: String? {
        guard let cleaned = CategoryCatalog.clean(query) else { return nil }
        let allKnown = Set(orderedGroups.flatMap(\.items).map { $0.lowercased() })
        return allKnown.contains(cleaned.lowercased()) ? nil : cleaned
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(kind == "SKILL" ? "Pick a skill area" : "Pick or enter a category")
                        .glass(.section)
                        .foregroundStyle(BucksColor.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GlassIconButton("xmark", label: "Close", action: onDismiss)
                }
                .padding(.horizontal, Gutter).padding(.top, 12).padding(.bottom, 8)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(BucksColor.onSurfaceVariant)
                    TextField("Search IT, CBSE school, CA firm, clinic… or type your own", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(BucksColor.onSurfaceVariant)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surfaceContainerHigh))
                .padding(.horizontal, Gutter).padding(.bottom, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let custom = customCandidate {
                            BucksCard(tint: true, onTap: { onPick(custom) }, padding: 14) {
                                HStack(spacing: 12) {
                                    Avatar(systemImage: "plus.circle.fill", size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Use \"\(custom)\"").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                        Muted("Any niche, organization type, or specialized institution works.")
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }

                        if !serverHits.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionTitle("Popular on Bucks")
                                FlowChips(serverHits.map(\.category), selected: Set([initial])) { onPick($0) }
                            }
                        }

                        ForEach(filteredGroups, id: \.group) { g in
                            VStack(alignment: .leading, spacing: 8) {
                                SectionTitle(g.group)
                                FlowChips(g.items, selected: Set([initial])) { onPick($0) }
                            }
                        }

                        if filteredGroups.isEmpty && customCandidate == nil {
                            Muted("Type at least 2 letters to add your own category.").padding(.top, 8)
                        }
                    }
                    .padding(.horizontal, Gutter).padding(.bottom, 28)
                }
            }
            .bucksBackground()
        }
        .task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let rows = try? await Backend.shared.categorySuggestions(kind: kind, q: trimmed)
            if !Task.isCancelled, let rows { serverHits = rows }
        }
    }
}

/// Customizable catalogue tab heading & allowed item kinds (Products, Services, Programs, Events).
struct CatalogueTabEditor: View {
    let kind: String
    let type: PageType?
    @Binding var label: String
    @Binding var kinds: [String]

    private var defaults: [String] { PageTypes.defaultKinds(kind: kind, type: type) }
    private var activeKinds: [String] { kinds.isEmpty ? defaults : kinds }
    private var placeholder: String { PageTypes.defaultLabel(kind: kind, type: type, kinds: activeKinds) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Profile catalogue tab").padding(.top, 6)
            BucksField(
                Binding(get: { label }, set: { label = String($0.prefix(PageTypes.catalogueLabelMax)) }),
                label: "Tab heading",
                placeholder: placeholder
            )
            FieldLabel("What you list under this tab")
            FlowChips(PageTypes.itemKinds.map(PageTypes.kindPlural), selected: Set(activeKinds.map(PageTypes.kindPlural))) { plural in
                guard let key = PageTypes.itemKinds.first(where: { PageTypes.kindPlural($0) == plural }) else { return }
                var next = activeKinds
                if let idx = next.firstIndex(of: key) {
                    if next.count > 1 { next.remove(at: idx) }
                } else {
                    next.append(key)
                }
                kinds = next
            }
            Muted("Shown on your public page as \"\(label.trimmingCharacters(in: .whitespaces).isEmpty ? placeholder : label)\".")
                .padding(.top, 2).padding(.bottom, 10)
        }
    }
}
