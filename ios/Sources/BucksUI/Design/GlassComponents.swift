import SwiftUI
import BucksCore

// The ten building blocks of the "Components" board. Buttons (7), the list row (6) and the sheet (9) are the existing
// PrimaryButton / DarkButton / TintButton / BadButton, ListRow and Sheet in Components.swift, restyled to the glass tokens.
// This file adds the rest: header (1), segmented control (2), filter chips (3), dropdown field (4), money input (5),
// pinned action bar (8), sheet sizes (9) and the verified badge (10), plus the round glass icon button they share.

// MARK: - Round glass button

/// A round icon-only button on glass (back, inbox, map controls). Always has a spoken label.
public struct GlassIconButton: View {
    let systemImage: String; let label: String; var size: CGFloat; var tier: GlassTier; var dot: Bool; var busy: Bool; let action: () -> Void
    public init(_ systemImage: String, label: String, size: CGFloat = 44, tier: GlassTier = .regular, dot: Bool = false, busy: Bool = false, action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = label; self.size = size; self.tier = tier; self.dot = dot; self.busy = busy; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            ZStack {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: systemImage).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(BucksColor.glassInk) }
            }
            .frame(width: size, height: size)
            .bucksGlass(tier, in: Circle())
            .overlay(alignment: .topTrailing) {
                if dot { Circle().fill(BucksColor.unread).frame(width: 10, height: 10).overlay(Circle().stroke(.white, lineWidth: 2)).padding(size * 0.2) }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(busy).accessibilityLabel(label)
    }
}

/// Clean flat top-bar icon button (no circle/capsule backdrop) for Search, Cart, and Inbox.
public struct HeaderIconButton: View {
    let systemImage: String; let label: String; var size: CGFloat; var dot: Bool; let action: () -> Void
    public init(_ systemImage: String, label: String, size: CGFloat = 44, dot: Bool = false, action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = label; self.size = size; self.dot = dot; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(BucksColor.onSurface)
                .frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    if dot { Circle().fill(BucksColor.unread).frame(width: 9, height: 9).overlay(Circle().stroke(BucksColor.surface, lineWidth: 1.5)).padding(8) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Consistent squircle user avatar button opening Your Hub across all 4 discovery tabs.
public struct ProHubButton: View {
    @Environment(AppSession.self) private var session: AppSession?
    var dot: Bool = false
    var photoUrl: String?
    var name: String
    let action: () -> Void
    public init(dot: Bool = false, photoUrl: String? = nil, name: String = "", action: @escaping () -> Void) {
        self.dot = dot; self.photoUrl = photoUrl; self.name = name; self.action = action
    }
    public var body: some View {
        let resolvedPhoto = photoUrl ?? session?.me?.photoUrl
        let resolvedName = name.isEmpty ? (session?.me?.name ?? session?.user?.name ?? "") : name
        Button(action: action) {
            Group {
                if resolvedPhoto != nil || !resolvedName.isEmpty {
                    Avatar(initials: initials(resolvedName.isEmpty ? "?" : resolvedName), size: 44, photoUrl: resolvedPhoto)
                } else {
                    Avatar(systemImage: "person.fill", size: 44, tinted: false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if dot { Circle().fill(BucksColor.good).frame(width: 9, height: 9).overlay(Circle().stroke(BucksColor.background, lineWidth: 1.5)).padding(3) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityLabel("Your Hub")
    }
}

// MARK: - 1 · Header

/// Large title on tab roots, back + title inside a tab, back + progress in multi-step forms.
public struct GlassHeader<Trailing: View>: View {
    private enum Mode { case large, back, progress(step: Int, of: Int) }
    private let mode: Mode
    let title: String
    var onBack: (() -> Void)?
    var onPro: (() -> Void)?
    var proDot: Bool = false
    let trailing: Trailing

    /// Tab root: "Services", "Explore", "Feed".
    public init(large title: String, onPro: (() -> Void)? = nil, proDot: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        mode = .large; self.title = title; self.onPro = onPro; self.proDot = proDot; self.trailing = trailing()
    }
    /// Inside a tab: a glass back button and the title.
    public init(_ title: String, onBack: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) { mode = .back; self.title = title; self.onBack = onBack; self.trailing = trailing() }
    /// A multi-step form: back, the progress bar and "1 of 2".
    public init(step: Int, of total: Int, onBack: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        mode = .progress(step: step, of: total); title = ""; self.onBack = onBack; self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: BucksSpace.m) {
            switch mode {
            case .large:
                if let onPro { ProHubButton(dot: proDot, action: onPro) }
                Text(title).glass(.title).foregroundStyle(BucksColor.onSurface).lineLimit(2).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            case .back:
                if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
                Text(title).glass(.section).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            case .progress(let step, let total):
                if let onBack { GlassIconButton("arrow.left", label: "Back", action: onBack) }
                ProgressBar(value: total > 0 ? Double(step) / Double(total) : 0)
                Text("\(step) of \(total)").glass(.caption).foregroundStyle(BucksColor.glassMuted).fixedSize()
            }
            trailing
        }
        .padding(.horizontal, BucksSpace.edge).padding(.top, BucksSpace.s).padding(.bottom, BucksSpace.m)
        .frame(maxWidth: .infinity, minHeight: 56)
        .accessibilityElement(children: .contain)
    }
}
public extension GlassHeader where Trailing == EmptyView {
    init(large title: String) { self.init(large: title) { EmptyView() } }
    init(_ title: String, onBack: @escaping () -> Void) { self.init(title, onBack: onBack) { EmptyView() } }
    init(step: Int, of total: Int, onBack: @escaping () -> Void) { self.init(step: step, of: total, onBack: onBack) { EmptyView() } }
}

private struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(BucksColor.outline)
                Capsule().fill(BucksColor.glassInk).frame(width: g.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 6).frame(maxWidth: .infinity)
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}

// MARK: - 2 · Segmented control

/// Two to four views of the same list, one at a time (Inbox, Feed, Shop). The selected segment is raised and bolder, not only recoloured.
public struct SegmentedControl<Value: Hashable>: View {
    let items: [(value: Value, label: String)]
    @Binding var selection: Value
    @Namespace private var ns
    public init(_ items: [(value: Value, label: String)], selection: Binding<Value>) { self.items = items; self._selection = selection }
    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let it = items[i]; let on = it.value == selection
                Button { withAnimation(.snappy(duration: 0.22)) { selection = it.value } } label: {
                    Text(it.label).font(.bucks(on ? .labelLarge : .titleSmall)).lineLimit(2).multilineTextAlignment(.center)
                        .foregroundStyle(on ? BucksColor.onSurface : BucksColor.glassMuted)
                        .padding(.horizontal, BucksSpace.s).frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if on {
                                Capsule().fill(BucksColor.surface).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3).frame(minHeight: 44)
        .background(Capsule().fill(BucksColor.glassWash))
    }
}

// MARK: - 3 · Filter chips

/// Narrow a list; several can be on. Wraps onto more lines, never scrolls sideways. A selected chip is filled and shows a tick.
public struct FilterChips: View {
    let items: [String]; let selected: Set<String>; let onToggle: (String) -> Void
    public init(_ items: [String], selected: Set<String>, onToggle: @escaping (String) -> Void) { self.items = items; self.selected = selected; self.onToggle = onToggle }
    public var body: some View {
        FlowLayout(spacing: BucksSpace.s) {
            ForEach(items, id: \.self) { i in BucksChip(i, selected: selected.contains(i)) { onToggle(i) } }
        }
    }
}

// MARK: - 4 · Dropdown field

/// A labelled field that opens a bottom-sheet list (iOS). Rows are at least 56 high; the chosen one has a tick.
public struct DropdownField<Value: Hashable>: View {
    let label: String; let options: [(value: Value, label: String)]; @Binding var selection: Value?; var placeholder: String
    @State private var open = false
    public init(_ label: String, options: [(value: Value, label: String)], selection: Binding<Value?>, placeholder: String = "Choose") {
        self.label = label; self.options = options; self._selection = selection; self.placeholder = placeholder
    }
    private var chosen: String? { options.first { $0.value == selection }?.label }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(label)
            Button { open = true } label: {
                HStack(spacing: BucksSpace.s) {
                    Text(chosen ?? placeholder).bucks(.titleMedium).foregroundStyle(chosen == nil ? BucksColor.onSurfaceVariant : BucksColor.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                }
                .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: BucksCorner.small + 4, style: .continuous).fill(BucksColor.surface))
                .overlay(RoundedRectangle(cornerRadius: BucksCorner.small + 4, style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label).accessibilityValue(chosen ?? "Not chosen").accessibilityHint("Opens a list")
        }
        .padding(.bottom, 14)
        .sheet(isPresented: $open) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).padding(.horizontal, BucksSpace.edge).padding(.vertical, BucksSpace.l)
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(options.indices, id: \.self) { i in
                            let o = options[i]; let on = o.value == selection
                            Button { selection = o.value; open = false } label: {
                                HStack {
                                    Text(o.label).bucks(on ? .labelLarge : .titleMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                                    if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(BucksColor.onSurface) }
                                }
                                .padding(.horizontal, BucksSpace.edge).frame(minHeight: 56).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                            BucksDivider().padding(.leading, BucksSpace.edge)
                        }
                    }
                }
            }
            .bucksSheet(options.count > 6 ? .large : .medium)
        }
    }
}

// MARK: - 5 · Money input

/// An amount with its currency. The currency comes from the area or listing being priced (pass its ISO code), never hard-coded.
public struct MoneyInput: View {
    let label: String; let currency: String; @Binding var amount: String
    public init(_ label: String, currency: String, amount: Binding<String>) { self.label = label; self.currency = currency; self._amount = amount }
    private var symbol: String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = currency
        return f.currencySymbol ?? currency
    }
    public var body: some View {
        HStack(spacing: BucksSpace.s) {
            Text("\(label) \(symbol)").bucks(.titleSmall).foregroundStyle(BucksColor.glassMuted).fixedSize()
            TextField("", text: $amount, prompt: Text("0").foregroundStyle(BucksColor.onSurfaceVariant))
                .font(.bucks(.headlineSmall)).foregroundStyle(BucksColor.onSurface).bucksKeyboard(.decimal)
        }
        .padding(.horizontal, 14).frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: BucksCorner.small + 4, style: .continuous).fill(BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: BucksCorner.small + 4, style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
        .accessibilityElement(children: .combine).accessibilityLabel("\(label), \(currency)")
    }
}

// MARK: - 6 · List row leading icon

/// The 40 pt round outline icon that leads a list row.
public struct RowIcon: View {
    let systemImage: String; var square: Bool
    public init(_ systemImage: String, square: Bool = false) { self.systemImage = systemImage; self.square = square }
    public var body: some View {
        Image(systemName: systemImage).font(.system(size: 17, weight: .medium)).foregroundStyle(BucksColor.glassInk)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: square ? BucksCorner.small : 20, style: .continuous).fill(BucksColor.surfaceVariant))
            .accessibilityHidden(true)
    }
}

/// Initials in the same 40 pt slot (businesses use the rounded square).
public struct RowInitials: View {
    let text: String; var square: Bool
    public init(_ name: String, square: Bool = false) { text = initials(name); self.square = square }
    public var body: some View {
        Text(text.isEmpty ? "?" : text).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurface)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: square ? BucksCorner.small : 20, style: .continuous).fill(BucksColor.surfaceVariant))
            .accessibilityHidden(true)
    }
}

/// Small caps section label in lists ("PLACES", "ON BUCKS").
public struct GlassSectionLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text.uppercased()).font(.bucks(.labelMedium)).tracking(0.8).foregroundStyle(BucksColor.glassMuted)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - 8 · Pinned action bar

public extension View {
    /// Keeps the screen's one primary button fixed on glass at the bottom; the content scrolls under it.
    func pinnedActionBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let b = bar()
        return safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: BucksSpace.s) { b }
                .padding(10)
                .bucksGlass(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, BucksSpace.edge).padding(.bottom, BucksSpace.s)
        }
    }
}

// MARK: - 9 · Sheet sizes

/// Small, medium and large heights for system sheets (map screens and pickers).
public enum GlassSheetSize: Sendable { case small, medium, large }

public extension View {
    /// Presents this sheet content on thick glass with the 28 pt sheet corner and a visible handle.
    func bucksSheet(_ size: GlassSheetSize) -> some View {
        let detents: Set<PresentationDetent> = switch size {
        case .small: [.height(280)]
        case .medium: [.medium, .large]
        case .large: [.large]
        }
        return presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(BucksCorner.sheet)
            .presentationBackground(.thickMaterial)
    }
}

// MARK: - 10 · Verified badge

/// Trust mark for a check the server records. Green is reserved for verified, never decoration. Spec v1.2: there is no Bucks Protect
/// (no held payments) in this release, so the protection variant is gone and no screen promises payment protection.
public struct VerifiedBadge: View {
    let text: String
    public init(checked text: String) { self.text = text }
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.good)
            Text(text).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurface)
        }
        .padding(.horizontal, 10).frame(minHeight: 30)
        .background(Capsule().fill(BucksColor.surface)).overlay(Capsule().strokeBorder(BucksColor.outline, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Screen states

/// The four states every data screen has (design board "States"): location off, nothing found and no connection use this;
/// loading uses skeletons shaped like the real layout. An icon tile, a title, a line of help, then one ink button and an
/// optional secondary.
public struct StateView: View {
    let icon: String; let title: String; let message: String
    var primary: (title: String, action: () -> Void)?
    var secondary: (title: String, action: () -> Void)?
    public init(icon: String, title: String, message: String, primary: (title: String, action: () -> Void)? = nil, secondary: (title: String, action: () -> Void)? = nil) {
        self.icon = icon; self.title = title; self.message = message; self.primary = primary; self.secondary = secondary
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: BucksSpace.l) {
            Image(systemName: icon).font(.system(size: 26, weight: .regular)).foregroundStyle(BucksColor.onSurface)
                .frame(width: 64, height: 64).background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.surfaceVariant))
                .accessibilityHidden(true)
            Text(title).font(.bucks(.headlineSmall)).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message).font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
            if let primary { DarkButton(primary.title, action: primary.action).padding(.top, BucksSpace.s) }
            if let secondary { TintButton(secondary.title, action: secondary.action) }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).fill(BucksColor.surface))
        .overlay(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
    }
}
