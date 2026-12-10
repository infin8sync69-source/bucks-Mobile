import SwiftUI
import BucksCore

// The universal profile (board "Universal profile system", handoff §6a): one component for people, businesses and skill pages.
// Shared header, top to bottom: cover, photo (round for people and skills, rounded square for businesses), name and one line, the
// "% recommend" badge with ↑ n / ↓ n (pages only: no person % until person trust exists), stats (synced · posts · one type stat),
// actions (Sync · Message · Share + one type action), then an extra slot (My pages on my own profile, notices on a page).
// Tabs come from `ProfileTabs.of` (BucksCore): Feed · About · [tabs for the kind of profile] · Recommendations.

struct ProfileStat {
    var value: String
    var label: String
    var go: (() -> Void)? = nil
}

/// One action tile. `share` makes it a share sheet instead of a button; `action` then runs alongside the sheet, never instead of it
/// (a listing counts the share for the search it came from).
struct ProfileAction {
    var systemImage: String
    var label: String
    var on = false
    var busy = false
    var share: String? = nil
    var action: () -> Void = {}
}

struct ProfileCoverButton {
    var systemImage: String
    var label: String
    var action: () -> Void
}

/// The page's own vote: the badge and the compact ↑ / ↓ beside it.
struct ProfileTrust {
    var up: Int
    var down: Int
    var mine: Int?
    var canVote: Bool
    var subject: String
    var onVote: (Int) -> Void
}

struct UniversalProfile<Extra: View, Content: View>: View {
    let coverPhoto: URL?
    let onBack: (() -> Void)?
    let coverButtons: [ProfileCoverButton]
    let initials: String
    let photo: URL?
    let square: Bool
    let name: String
    let line: String
    let verified: Bool
    let trust: ProfileTrust?
    let stats: [ProfileStat]
    let actions: [ProfileAction]
    let tabs: [(key: String, label: String)]
    @Binding var tab: String
    /// My own profile: a small camera button on the photo and on the cover opens these (QA BUG-038 / BUG-069). Nil hides them.
    let onEditPhoto: (() -> Void)?
    let onEditCover: (() -> Void)?
    let extra: Extra
    let content: (String) -> Content

    init(coverPhoto: URL? = nil, onBack: (() -> Void)? = nil, coverButtons: [ProfileCoverButton] = [], initials: String, photo: URL? = nil, square: Bool = false,
         name: String, line: String, verified: Bool = false, trust: ProfileTrust? = nil, stats: [ProfileStat], actions: [ProfileAction],
         tabs: [(key: String, label: String)], tab: Binding<String>, onEditPhoto: (() -> Void)? = nil, onEditCover: (() -> Void)? = nil,
         @ViewBuilder extra: () -> Extra, @ViewBuilder content: @escaping (String) -> Content) {
        self.coverPhoto = coverPhoto; self.onBack = onBack; self.coverButtons = coverButtons; self.initials = initials; self.photo = photo; self.square = square
        self.name = name; self.line = line; self.verified = verified; self.trust = trust; self.stats = stats; self.actions = actions
        self.tabs = tabs; self._tab = tab; self.onEditPhoto = onEditPhoto; self.onEditCover = onEditCover; self.extra = extra(); self.content = content
    }

    /// The open tab; an unknown key (a hidden type tab) falls back to the first.
    private var current: String { tabs.contains { $0.key == tab } ? tab : (tabs.first?.key ?? "feed") }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cover(top: geo.safeAreaInsets.top)
                    header
                    ProfileTabStrip(tabs: tabs, current: current) { tab = $0 }.padding(.top, BucksSpace.m)
                    content(current)
                    Spacer(minLength: 24)
                }
                // Swipe sideways to the next or previous tab, as well as tapping the strip (QA BUG-039).
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { v in
                    let dx = v.translation.width
                    guard abs(dx) > 60, abs(dx) > abs(v.translation.height) * 2,
                          let i = tabs.firstIndex(where: { $0.key == current }) else { return }
                    let j = dx < 0 ? i + 1 : i - 1
                    if tabs.indices.contains(j) { withAnimation(.easeOut(duration: 0.2)) { tab = tabs[j].key } }
                })
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
        }
        .background(BucksColor.surfaceVariant.ignoresSafeArea())
    }

    // MARK: cover

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: square ? 22 : 44, style: .continuous) }

    private func cover(top: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                BucksColor.glassWash
                if let coverPhoto {
                    RemotePhoto(url: coverPhoto) { Color.clear }
                    LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .center)
                }
            }
            .frame(height: 140 + top).frame(maxWidth: .infinity).clipped()
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityHidden(true)
            HStack(spacing: BucksSpace.s) {
                if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
                Spacer()
                ForEach(Array(coverButtons.enumerated()), id: \.offset) { _, b in GlassIconButton(b.systemImage, label: b.label, action: b.action) }
            }
            .padding(.horizontal, Gutter).padding(.top, top + BucksSpace.s)
            .frame(maxHeight: .infinity, alignment: .top)
            if let onEditCover {
                HStack { Spacer(); CameraBadge(label: coverPhoto == nil ? "Add a cover photo" : "Change cover photo", action: onEditCover) }
                    .padding(.trailing, Gutter - 7).padding(.bottom, 36)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            ZStack {
                shape.fill(BucksColor.secondary)
                // Sized before it is clipped: a photo filling its own (tall or wide) frame spilled over the name and the back button.
                if let photo { RemotePhoto(url: photo) { face }.frame(width: 84, height: 84).clipShape(shape) } else { face }
            }
            .frame(width: 84, height: 84)
            .clipShape(shape)
            .padding(4).background(shape.fill(BucksColor.surfaceVariant))
            .accessibilityHidden(true)
            .overlay(alignment: .bottomTrailing) {
                if let onEditPhoto { CameraBadge(label: photo == nil ? "Add a profile photo" : "Change profile photo", action: onEditPhoto).offset(x: 12, y: 10) }
            }
            .padding(.leading, Gutter)
        }
        .frame(height: 176 + top)
    }

    private var face: some View {
        Text(initials.isEmpty ? "?" : initials).font(.bucks(.headlineSmall)).fontWeight(.heavy).foregroundStyle(BucksColor.onSecondary)
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name.isEmpty ? " " : name).glass(.section).foregroundStyle(BucksColor.onSurface).lineLimit(2).accessibilityAddTraits(.isHeader)
                    // Green is kept for verified: a live page was vouched for in person by locals.
                    if verified { Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(BucksColor.good).accessibilityLabel("Verified by locals") }
                }
                if !line.isEmpty { Text(line).glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(3) }
            }
            if let t = trust {
                HStack(spacing: 10) {
                    TrustBadge(up: t.up, down: t.down, compact: true)
                    Spacer(minLength: 0)
                    ArrowVotes(up: t.up, down: t.down, mine: t.mine, enabled: t.canVote, subject: t.subject, onVote: t.onVote)
                }
            }
            if !stats.isEmpty { statsStrip }
            if !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, a in
                        if let text = a.share {
                            ShareLink(item: text) { ProfileActionFace(systemImage: a.systemImage, label: a.label) }.buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { _ in a.action() })
                        } else {
                            Button(action: a.action) { ProfileActionFace(systemImage: a.systemImage, label: a.label, on: a.on, busy: a.busy) }
                                .buttonStyle(.plain).disabled(a.busy)
                        }
                    }
                }
            }
            extra
        }
        .padding(.horizontal, Gutter).padding(.top, BucksSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statsStrip: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(BucksColor.outlineVariant).frame(width: 1).padding(.vertical, 4) }
                if let go = s.go {
                    Button(action: go) { stat(s) }.buttonStyle(.plain).accessibilityHint("Opens \(s.label)")
                } else { stat(s) }
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
    }

    private func stat(_ s: ProfileStat) -> some View {
        VStack(spacing: 2) {
            Text(s.value).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).monospacedDigit()
            Text(s.label).glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant).multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One action tile: icon over a label, white on the page, ink when `on` (selected is also announced, never colour alone).
struct ProfileActionFace: View {
    let systemImage: String; let label: String; var on = false; var busy = false
    var body: some View {
        VStack(spacing: 3) {
            if busy { ProgressView().controlSize(.small).frame(height: 18) }
            else { Image(systemName: systemImage).font(.system(size: 17, weight: .medium)).frame(height: 18).accessibilityHidden(true) }
            Text(label).font(.bucks(.labelSmall)).fontWeight(.bold).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
        }
        .foregroundStyle(on ? BucksColor.onSecondary : BucksColor.onSurface)
        .padding(.horizontal, 4).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? BucksColor.secondary : BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Color.clear : BucksColor.outlineVariant, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The profile tabs: left-aligned, scrolling sideways when they don't fit, the open one heavier with a 2 pt ink line.
struct ProfileTabStrip: View {
    let tabs: [(key: String, label: String)]
    let current: String
    var onSelect: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(tabs, id: \.key) { t in
                    let on = t.key == current
                    Button { withAnimation(.easeOut(duration: 0.2)) { onSelect(t.key) } } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Text(t.label).font(.bucks(.labelLarge)).fontWeight(on ? .heavy : .semibold).foregroundStyle(on ? BucksColor.onSurface : BucksColor.onSurfaceVariant).lineLimit(1)
                            Spacer(minLength: 0)
                            Rectangle().fill(on ? BucksColor.onSurface : .clear).frame(height: 2)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, Gutter)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(BucksColor.outlineVariant).frame(height: 1) }
    }
}

/// The small round camera button on a profile's photo and cover: 30 pt to look at, 44 pt to tap.
private struct CameraBadge: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "camera.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                .frame(width: 30, height: 30)
                .background(Circle().fill(BucksColor.surface))
                .overlay(Circle().stroke(BucksColor.outline, lineWidth: 1))
                .padding(7).contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}
