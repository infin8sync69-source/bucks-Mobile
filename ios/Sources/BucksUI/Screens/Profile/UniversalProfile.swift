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

/// One action tile. `share` makes it a share sheet instead of a button.
struct ProfileAction {
    var systemImage: String
    var label: String
    var on = false
    var busy = false
    var share: String? = nil
    /// Share through the Bucks share drawer (social wave 1); `share` is the phone's share sheet text while it is switched off.
    var shareTarget: ShareTarget? = nil
    var action: () -> Void = {}
}

struct ProfileCoverButton {
    var systemImage: String
    var label: String
    /// An unread dot (the inbox).
    var dot = false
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

private struct ProfileTopInsetKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

struct UniversalProfile<BottomEnd: View, Extra: View, Content: View>: View {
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
    let hasMoments: Bool
    let onOpenMoments: (() -> Void)?
    /// My own profile: a "+" on the photo that starts a Moment (the photo itself changes in Edit profile).
    let onAddMoment: (() -> Void)?
    let bottomEnd: BottomEnd
    let extra: Extra
    let content: (String) -> Content
    @Environment(\.openMedia) private var openMedia
    @State private var topInset: CGFloat = 0

    init(coverPhoto: URL? = nil, onBack: (() -> Void)? = nil, coverButtons: [ProfileCoverButton] = [], initials: String, photo: URL? = nil, square: Bool = false,
         name: String, line: String, verified: Bool = false, trust: ProfileTrust? = nil, stats: [ProfileStat], actions: [ProfileAction],
         tabs: [(key: String, label: String)], tab: Binding<String>, onEditPhoto: (() -> Void)? = nil, onEditCover: (() -> Void)? = nil,
         hasMoments: Bool = false, onOpenMoments: (() -> Void)? = nil, onAddMoment: (() -> Void)? = nil,
         @ViewBuilder bottomEnd: () -> BottomEnd, @ViewBuilder extra: () -> Extra, @ViewBuilder content: @escaping (String) -> Content) {
        self.coverPhoto = coverPhoto; self.onBack = onBack; self.coverButtons = coverButtons; self.initials = initials; self.photo = photo; self.square = square
        self.name = name; self.line = line; self.verified = verified; self.trust = trust; self.stats = stats; self.actions = actions
        self.tabs = tabs; self._tab = tab; self.onEditPhoto = onEditPhoto; self.onEditCover = onEditCover; self.hasMoments = hasMoments; self.onOpenMoments = onOpenMoments; self.onAddMoment = onAddMoment; self.bottomEnd = bottomEnd(); self.extra = extra(); self.content = content
    }

    /// The open tab; an unknown key (a hidden type tab) falls back to the first.
    private var current: String { tabs.contains { $0.key == tab } ? tab : (tabs.first?.key ?? "feed") }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.frame(height: 1)
                .background(GeometryReader { g in
                    Color.clear.preference(key: ProfileTopInsetKey.self, value: g.safeAreaInsets.top)
                })
                .accessibilityHidden(true)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cover(top: topInset).zIndex(0)
                    header.zIndex(1)
                    ProfileTabStrip(tabs: tabs, current: current) { tab = $0 }
                        .padding(.top, BucksSpace.m)
                        .background(BucksColor.surfaceVariant)
                        .zIndex(2)
                    content(current).zIndex(0)
                    Spacer(minLength: 24)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .ignoresSafeArea(edges: .top)
        }
        .onPreferenceChange(ProfileTopInsetKey.self) { topInset = $0 }
        .background(BucksColor.surfaceVariant.ignoresSafeArea())
    }

    // MARK: cover

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    private func cover(top: CGFloat) -> some View {
        let headerTitle: String? = name.isEmpty ? nil : name
        return ZStack(alignment: .bottomLeading) {
            ZStack(alignment: .top) {
                coverBackground(top: top, headerTitle: headerTitle)
                    .zIndex(0)

                HStack(spacing: BucksSpace.s) {
                    if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
                    Spacer()
                    ForEach(Array(coverButtons.enumerated()), id: \.offset) { _, b in GlassIconButton(b.systemImage, label: b.label, dot: b.dot, action: b.action) }
                }
                .padding(.horizontal, Gutter).padding(.top, top + BucksSpace.s)
                .zIndex(2)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .overlay(alignment: .bottomTrailing) {
                if let onEditCover {
                    CameraBadge(label: coverPhoto == nil ? "Add a cover photo" : "Change cover photo", action: onEditCover)
                        .padding(.trailing, Gutter - 7).padding(.bottom, 3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            HStack(alignment: .bottom, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    let showMoments = hasMoments && onOpenMoments != nil
                    Group {
                        if showMoments, let onOpenMoments {
                            Button(action: onOpenMoments) {
                                avatarFace
                                    .overlay {
                                        if let photo {
                                            Color.clear.frame(width: 84, height: 84)
                                                .overlay { RemotePhoto(url: photo) { face } }
                                                .clipped()
                                        }
                                    }
                                    .frame(width: 84, height: 84)
                                    .clipShape(shape)
                                    .contentShape(shape)
                            }
                            .buttonStyle(.plain)
                            .frame(width: 84, height: 84)
                            .contentShape(shape)
                            .accessibilityLabel("View moments")
                        } else if let photo {
                            Button { openMedia?(.remote(url: photo, title: headerTitle)) } label: {
                                avatarFace
                                    .overlay {
                                        Color.clear.frame(width: 84, height: 84)
                                            .overlay { RemotePhoto(url: photo) { face } }
                                            .clipped()
                                    }
                                    .frame(width: 84, height: 84)
                                    .clipShape(shape)
                                    .contentShape(shape)
                            }
                            .buttonStyle(.plain)
                            .frame(width: 84, height: 84)
                            .contentShape(shape)
                            .accessibilityLabel("View profile photo")
                        } else {
                            avatarFace
                        }
                    }
                    .frame(width: 84, height: 84)
                    .clipShape(shape)
                    .padding(showMoments ? 2 : 4)
                    .background(shape.fill(BucksColor.background))
                    .padding(showMoments ? 2.5 : 0)
                    .background(shape.fill(showMoments ? BucksColor.primary : BucksColor.surfaceVariant))

                    if let onEditPhoto {
                        CameraBadge(label: photo == nil ? "Add a profile photo" : "Change profile photo", action: onEditPhoto)
                            .padding(2)
                    } else if let onAddMoment {
                        Button(action: onAddMoment) {
                            Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(BucksColor.onPrimary)
                                .frame(width: 28, height: 28).background(Circle().fill(BucksColor.primary))
                                .overlay(Circle().stroke(BucksColor.background, lineWidth: 2))
                                .padding(8).contentShape(Circle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Add to your Moment")
                    }
                }
                Spacer(minLength: 0)
                bottomEnd.padding(.bottom, 4)
            }
            .padding(.horizontal, Gutter)
            .zIndex(3)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 176 + top)
        .clipped()
    }

    @ViewBuilder
    private func coverBackground(top: CGFloat, headerTitle: String?) -> some View {
        // Use Color.clear as the layout anchor so aspectFill cover photos NEVER expand hit-testing past 140 + top!
        let banner = Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 140 + top)
            .background(BucksColor.glassWash)
            .overlay {
                if let coverPhoto {
                    RemotePhoto(url: coverPhoto) { Color.clear }
                }
            }
            .overlay(alignment: .top) {
                if coverPhoto != nil {
                    LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .center)
                        .frame(height: 90 + top)
                        .allowsHitTesting(false)
                }
            }
            .clipped()

        if let coverPhoto {
            Button { openMedia?(.remote(url: coverPhoto, title: headerTitle)) } label: {
                banner
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .frame(height: 140 + top)
            .clipped()
            .contentShape(Rectangle())
            .accessibilityLabel("View cover photo")
        } else {
            banner.accessibilityHidden(true)
        }
    }

    private var avatarFace: some View {
        ZStack { shape.fill(BucksColor.secondary); face }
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
                        if let t = a.shareTarget {
                            BucksShareButton(target: t) { ProfileActionFace(systemImage: a.systemImage, label: a.label) }.buttonStyle(.plain)
                        } else if let text = a.share {
                            ShareLink(item: text) { ProfileActionFace(systemImage: a.systemImage, label: a.label) }.buttonStyle(.plain)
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

extension UniversalProfile where BottomEnd == EmptyView {
    init(coverPhoto: URL? = nil, onBack: (() -> Void)? = nil, coverButtons: [ProfileCoverButton] = [], initials: String, photo: URL? = nil, square: Bool = false,
         name: String, line: String, verified: Bool = false, trust: ProfileTrust? = nil, stats: [ProfileStat], actions: [ProfileAction],
         tabs: [(key: String, label: String)], tab: Binding<String>, onEditPhoto: (() -> Void)? = nil, onEditCover: (() -> Void)? = nil,
         hasMoments: Bool = false, onOpenMoments: (() -> Void)? = nil,
         @ViewBuilder extra: () -> Extra, @ViewBuilder content: @escaping (String) -> Content) {
        self.init(coverPhoto: coverPhoto, onBack: onBack, coverButtons: coverButtons, initials: initials, photo: photo, square: square,
                  name: name, line: line, verified: verified, trust: trust, stats: stats, actions: actions,
                  tabs: tabs, tab: tab, onEditPhoto: onEditPhoto, onEditCover: onEditCover,
                  hasMoments: hasMoments, onOpenMoments: onOpenMoments,
                  bottomEnd: { EmptyView() }, extra: extra, content: content)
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
                        Text(t.label)
                            .font(.bucks(.labelLarge))
                            .fontWeight(on ? .heavy : .semibold)
                            .foregroundStyle(on ? BucksColor.onSurface : BucksColor.onSurfaceVariant)
                            .lineLimit(1)
                            .frame(height: 44)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(on ? BucksColor.onSurface : .clear).frame(height: 2)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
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
