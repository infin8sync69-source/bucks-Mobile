import SwiftUI
import BucksCore

// MARK: - Text

/// Screen headline (headlineMedium).
public struct Headline: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).bucks(.headlineMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader) }
}

/// Secondary text (bodySmall in onSurfaceVariant).
public struct Muted: View {
    let text: String; var align: TextAlignment; var maxLines: Int?
    public init(_ text: String, align: TextAlignment = .leading, maxLines: Int? = nil) { self.text = text; self.align = align; self.maxLines = maxLines }
    public var body: some View {
        Text(text).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).multilineTextAlignment(align).lineLimit(maxLines)
            .frame(maxWidth: .infinity, alignment: align == .center ? .center : align == .trailing ? .trailing : .leading)
    }
}

/// Small label above a field (Android `Label`).
public struct FieldLabel: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).bucks(.labelMedium).foregroundStyle(BucksColor.onSurfaceVariant).padding(.bottom, 6) }
}

/// Section heading with an optional trailing text action.
public struct SectionTitle: View {
    let text: String; var action: String?; var onAction: (() -> Void)?
    public init(_ text: String, action: String? = nil, onAction: (() -> Void)? = nil) { self.text = text; self.action = action; self.onAction = onAction }
    public var body: some View {
        HStack {
            Text(text).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            if let action, let onAction { Button(action, action: onAction).buttonStyle(.plain).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.primary) }
        }
    }
}

/// Up to two initials from the words that start with a letter or digit: "TEST - Bucks QA Shop" gives "TB", never "T-".
public func initials(_ name: String) -> String {
    name.split(whereSeparator: \.isWhitespace).compactMap { $0.first { $0.isLetter || $0.isNumber } }.prefix(2).map { String($0).uppercased() }.joined()
}

// MARK: - Buttons

enum ButtonKind { case primary, dark, ghost, tint, good, bad }

struct BucksButtonStyle: ButtonStyle {
    let kind: ButtonKind
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let (bg, fg): (Color, Color) = {
            switch kind {
            // The one commit button per screen carries the theme colour (ink for Glass); everything else stays neutral.
            case .primary: (BucksColor.accent, BucksColor.onAccent)
            case .dark: (BucksColor.secondary, BucksColor.onSecondary)
            case .ghost: (.clear, BucksColor.onSurface)
            case .tint: (BucksColor.secondaryContainer, BucksColor.onSecondaryContainer)
            case .good: (BucksColor.good, .white)
            case .bad: (.clear, BucksColor.error)
            }
        }()
        // Pills: 48 for the filled commit buttons, 44 for secondary ones; they grow with Dynamic Type instead of clipping.
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.bucks(.labelLarge)).fontWeight(kind == .primary || kind == .dark || kind == .good ? .heavy : .bold).foregroundStyle(fg)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity).frame(minHeight: kind == .primary || kind == .dark || kind == .good ? 48 : 44)
            .background(shape.fill(bg))
            .overlay { if kind == .ghost { shape.strokeBorder(BucksColor.outline, lineWidth: 1) } }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

private func bucksButton(_ title: String, kind: ButtonKind, enabled: Bool, haptic: Bool = true, action: @escaping () -> Void) -> some View {
    Button { if haptic { Haptics.tap() }; action() } label: { Text(title).lineLimit(2) }
        .buttonStyle(BucksButtonStyle(kind: kind)).disabled(!enabled)
}

/// Full-width commit button in the theme colour (ink for Glass). One per screen: Book, Accept, Pay, Send.
public struct PrimaryButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .primary, enabled: enabled, action: action) }
}
/// Full-width ink button (near-white in dark mode): the calm confirming action.
public struct DarkButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .dark, enabled: enabled, action: action) }
}
/// Outlined full-width button.
public struct GhostButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .ghost, enabled: enabled, haptic: false, action: action) }
}
/// Full-width secondary button on the quiet grey fill.
public struct TintButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .tint, enabled: enabled, haptic: false, action: action) }
}
/// Full-width green button.
public struct GoodButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .good, enabled: enabled, haptic: false, action: action) }
}
/// Red text button for cancel / hand-back actions.
public struct BadButton: View {
    let title: String; var enabled: Bool; let action: () -> Void
    public init(_ title: String, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.enabled = enabled; self.action = action }
    public var body: some View { bucksButton(title, kind: .bad, enabled: enabled, haptic: false, action: action) }
}

/// Compact 38pt pill: ink, or the soft grey fill when `tonal`. Never the theme colour (that is the screen's one PrimaryButton).
public struct SmallButton: View {
    let title: String; var tonal: Bool; var enabled: Bool; let action: () -> Void
    public init(_ title: String, tonal: Bool = false, enabled: Bool = true, action: @escaping () -> Void) { self.title = title; self.tonal = tonal; self.enabled = enabled; self.action = action }
    public var body: some View {
        Button(action: action) {
            Text(title).font(.bucks(.labelMedium)).fontWeight(.bold).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 38)
                .foregroundStyle(tonal ? BucksColor.onSecondaryContainer : BucksColor.onSecondary)
                .background(Capsule(style: .continuous).fill(tonal ? BucksColor.secondaryContainer : BucksColor.secondary))
                .padding(.vertical, 3)   // 44 pt tap target around the 38 pt pill
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
}

/// Add, then a - qty + stepper once the item is in the cart. `onAdd` gets +1 or -1.
public struct AddStepper: View {
    let qty: Int; let onAdd: (Int) -> Void
    public init(qty: Int, onAdd: @escaping (Int) -> Void) { self.qty = qty; self.onAdd = onAdd }
    public var body: some View {
        // Solid, in the stepper's own colour with a plus, so it stands out on a product card (QA BUG-066).
        if qty == 0 {
            Button { onAdd(1) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                    Text("Add").font(.bucks(.labelLarge)).fontWeight(.bold)
                }
                .foregroundStyle(BucksColor.onSecondary).padding(.leading, 12).padding(.trailing, 16).frame(minHeight: 38)
                .background(Capsule(style: .continuous).fill(BucksColor.secondary)).contentShape(Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel("Add to cart")
        }
        else {
            HStack(spacing: 0) {
                stepButton("minus", "Remove one", -1)
                Text("\(qty)").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSecondary).frame(minWidth: 18)
                stepButton("plus", "Add one", 1)
            }
            .frame(height: 38).background(Capsule(style: .continuous).fill(BucksColor.secondary))
        }
    }
    private func stepButton(_ icon: String, _ label: String, _ d: Int) -> some View {
        Button { onAdd(d) } label: { Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(BucksColor.onSecondary).frame(width: 38, height: 38).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Round icon with a caption underneath.
public struct IconAction: View {
    let systemImage: String; let label: String; let action: () -> Void
    public init(_ systemImage: String, _ label: String, action: @escaping () -> Void) { self.systemImage = systemImage; self.label = label; self.action = action }
    public var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 19)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 46, height: 46).background(Circle().fill(BucksColor.surfaceVariant))
                Text(label).font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2).multilineTextAlignment(.center)
            }.padding(6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Styled switch for listing online/offline and similar.
public struct ListingSwitch: View {
    @Binding var isOn: Bool
    public init(_ isOn: Binding<Bool>) { self._isOn = isOn }
    public var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().tint(BucksColor.good)
            .onChange(of: isOn) { _, _ in Haptics.tap() }
    }
}

// MARK: - Inputs

public struct BucksField: View {
    @Binding var text: String
    var label: String?; var placeholder: String; var singleLine: Bool; var minLines: Int; var readOnly: Bool; var keyboard: BucksKeyboard
    public init(_ text: Binding<String>, label: String? = nil, placeholder: String = "", singleLine: Bool = true, minLines: Int = 1, readOnly: Bool = false, keyboard: BucksKeyboard = .default) {
        self._text = text; self.label = label; self.placeholder = placeholder; self.singleLine = singleLine; self.minLines = minLines; self.readOnly = readOnly; self.keyboard = keyboard
    }
    @FocusState private var focused: Bool
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label { FieldLabel(label) }
            Group {
                if singleLine {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(BucksColor.onSurfaceVariant))
                } else {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(BucksColor.onSurfaceVariant), axis: .vertical)
                        .lineLimit(max(1, minLines)...max(minLines, 8))
                }
            }
            .font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface).focused($focused)
            .disabled(readOnly).bucksKeyboard(keyboard)
            .padding(.horizontal, 14).padding(.vertical, 14)
            .frame(minHeight: 56, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).strokeBorder(focused ? BucksColor.onSurface : BucksColor.outline, lineWidth: focused ? 2 : 1))
        }
        .padding(.bottom, 14)
    }
}

/// Four digit boxes over a hidden number-pad field. `onDone` fires once the fourth digit is in.
public struct PinBoxes: View {
    @Binding var value: String
    var onDone: (() -> Void)?
    public init(value: Binding<String>, onDone: (() -> Void)? = nil) { self._value = value; self.onDone = onDone }
    @FocusState private var focused: Bool
    public var body: some View {
        ZStack {
            TextField("", text: Binding(get: { value }, set: { raw in
                let v = String(raw.filter(\.isNumber).prefix(4)); let was = value
                value = v; if v.count == 4, was.count < 4 { onDone?() }
            })).focused($focused).bucksKeyboard(.number).opacity(0.01).frame(width: 1, height: 1)
            HStack(spacing: 14) {
                ForEach(0..<4, id: \.self) { i in
                    let digit = value.count > i ? String(Array(value)[i]) : ""
                    Text(digit).bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface)
                        .frame(minWidth: 52, minHeight: 52).padding(.horizontal, 6)
                        .overlay(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous)
                            .strokeBorder(BucksColor.onSurface.opacity(focused && i == value.count ? 1 : 0.3), lineWidth: 2))
                }
            }
            .contentShape(Rectangle()).onTapGesture { focused = true }
        }
        .frame(maxWidth: .infinity)
        .onAppear { focused = true }
        .accessibilityElement().accessibilityLabel("PIN, \(value.count) of 4 digits entered")
    }
}

// MARK: - Surfaces

public struct BucksCard<Content: View>: View {
    var tint: Bool; var onTap: (() -> Void)?; var padding: CGFloat
    let content: Content
    public init(tint: Bool = false, onTap: (() -> Void)? = nil, padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.tint = tint; self.onTap = onTap; self.padding = padding; self.content = content()
    }
    public var body: some View {
        let card = VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).fill(tint ? BucksColor.surfaceVariant : BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: tint ? 0 : 1))
            .contentShape(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous))
        if let onTap { Button(action: onTap) { card }.buttonStyle(.plain) } else { card }
    }
}

/// Bottom panel over a map (component 9): thick glass, top corners 28, a full-width handle row. Body text lives on it.
public struct Sheet<Content: View>: View {
    var scrollable: Bool
    let content: Content
    public init(scrollable: Bool = false, @ViewBuilder content: () -> Content) { self.scrollable = scrollable; self.content = content() }
    public var body: some View {
        let inner = VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(BucksColor.onSurface.opacity(0.22)).frame(width: 36, height: 5).frame(maxWidth: .infinity).padding(.bottom, 14)
                .accessibilityHidden(true)
            content
        }.padding(.horizontal, BucksSpace.edge).padding(.vertical, 12)
        Group { if scrollable { ScrollView { inner } } else { inner } }
            .frame(maxWidth: .infinity)
            // The glass runs on down behind the home indicator, as the old solid sheet did.
            .background {
                Color.clear
                    .bucksGlass(.thick, in: UnevenRoundedRectangle(topLeadingRadius: BucksRadius.sheet, topTrailingRadius: BucksRadius.sheet, style: .continuous))
                    .ignoresSafeArea(edges: .bottom)
            }
    }
}

public struct BucksDivider: View {
    public init() {}
    public var body: some View { Rectangle().fill(BucksColor.outlineVariant).frame(height: 1) }
}

/// Keeps reading width comfortable on wide screens.
public struct ContentColumn<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { content.frame(maxWidth: 720).frame(maxWidth: .infinity, alignment: .top) }
}

/// Info box with a leading outline icon on the quiet grey fill.
public struct Notice: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").font(.system(size: 14, weight: .medium)).foregroundStyle(BucksColor.onSurface).padding(.top, 2)
            Text(text).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12).background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceVariant))
        .accessibilityElement(children: .combine)
    }
}

/// "The data could not load" card with a retry.
public struct LoadError: View {
    let message: String; var title: String; let retry: () -> Void
    public init(_ message: String, title: String = "Couldn't load this", retry: @escaping () -> Void) { self.message = message; self.title = title; self.retry = retry }
    /// The "no connection" state of the States board.
    public var body: some View {
        StateView(icon: "wifi.slash", title: title, message: message, primary: (title: "Try again", action: retry))
    }
}

// MARK: - Avatars, badges, pills, chips

public struct Avatar: View {
    private enum Face { case text(String), icon(String) }
    private let face: Face; let size: CGFloat; let tinted: Bool; let photoUrl: String?
    public init(initials: String, size: CGFloat = 44, tinted: Bool = true, photoUrl: String? = nil) {
        face = .text(initials.isEmpty ? "?" : initials); self.size = size; self.tinted = tinted; self.photoUrl = photoUrl
    }
    public init(systemImage: String, size: CGFloat = 44, tinted: Bool = true) {
        face = .icon(systemImage); self.size = size; self.tinted = tinted; self.photoUrl = nil
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Color.clear
            .frame(width: size, height: size)
            .background(shape.fill(tinted ? BucksColor.surfaceVariant : BucksColor.surfaceContainerHigh))
            .overlay {
                switch face {
                case .icon(let n): Image(systemName: n).font(.system(size: size * 0.45)).foregroundStyle(tinted ? BucksColor.onPrimaryContainer : BucksColor.onSurfaceVariant)
                case .text(let t): Text(t).bucks(size >= 64 ? .headlineSmall : .titleSmall).foregroundStyle(tinted ? BucksColor.onPrimaryContainer : BucksColor.onSurface)
                }
            }
            .overlay {
                if let url = photoUrl.flatMap({ URL(string: $0) }) {
                    CachedImage(url: url) { phase in
                        if case .success(let image) = phase {
                            Color.clear.overlay { image.resizable().scaledToFill() }.clipped()
                        }
                    }
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .accessibilityHidden(true)
    }
}

/// The one trust number shown everywhere (recommend rate). Ink, or red when most people do not recommend.
public struct TrustBadge: View {
    let up: Int; let down: Int; var compact: Bool; var onTap: (() -> Void)?
    public init(up: Int, down: Int, compact: Bool = false, onTap: (() -> Void)? = nil) { self.up = up; self.down = down; self.compact = compact; self.onTap = onTap }
    public var body: some View {
        let total = up + down; let pct: Int? = total == 0 ? nil : up * 100 / total
        // Neutral: green is reserved for verified (VerifiedBadge); a low rate is still flagged in red.
        let (fg, bg): (Color, Color) = {
            guard let pct else { return (BucksColor.onSurfaceVariant, BucksColor.surfaceVariant) }
            return pct >= 60 ? (BucksColor.onSurface, BucksColor.surfaceVariant) : (BucksColor.bad, BucksColor.badTint)
        }()
        let text = pct == nil ? (compact ? "New" : "New · no votes yet") : compact ? "\(pct!)% recommend" : "\(pct!)% recommend · \(total) votes"
        let pill = HStack(spacing: 5) {
            Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(fg)
            Text(text).font(.bucks(.labelMedium)).foregroundStyle(fg).lineLimit(1)
        }.padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(bg))
        if let onTap { Button(action: onTap) { pill }.buttonStyle(.plain).accessibilityHint("How is this ranked") } else { pill }
    }
}

public struct Pill: View {
    let text: String; let bg: Color; let fg: Color
    public init(_ text: String, bg: Color, fg: Color) { self.text = text; self.bg = bg; self.fg = fg }
    public var body: some View { Text(text).font(.bucks(.labelSmall)).foregroundStyle(fg).padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(bg)) }
}
public func PillGood(_ t: String) -> Pill { Pill(t, bg: BucksColor.goodTint, fg: BucksColor.good) }
public func PillWarn(_ t: String) -> Pill { Pill(t, bg: BucksColor.warnTint, fg: BucksColor.warn) }
public func PillBad(_ t: String) -> Pill { Pill(t, bg: BucksColor.badTint, fg: BucksColor.bad) }
public func PillGrey(_ t: String) -> Pill { Pill(t, bg: BucksColor.surfaceContainerHigh, fg: BucksColor.onSurfaceVariant) }
public func PillPurple(_ t: String) -> Pill { Pill(t, bg: BucksColor.surfaceVariant, fg: BucksColor.onSurface) }
/// Neutral pill used for kinds ("Delivery", "Taxi").
public struct BrandPill: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Text(text).font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onSurface).padding(.horizontal, 12).padding(.vertical, 3).background(Capsule().fill(BucksColor.surfaceVariant)) }
}

/// Filter chip (component 3): ink fill and a tick when on, white with a hairline when off, so the state never rests on colour alone.
public struct BucksChip: View {
    let title: String; var selected: Bool; var systemImage: String?; let action: () -> Void
    public init(_ title: String, selected: Bool = false, systemImage: String? = nil, action: @escaping () -> Void) { self.title = title; self.selected = selected; self.systemImage = systemImage; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)) }
                else if let systemImage { Image(systemName: systemImage).font(.system(size: 13)) }
                Text(title).font(.bucks(.labelMedium)).fontWeight(.bold).lineLimit(1)
            }
            .foregroundStyle(selected ? BucksColor.onSecondary : BucksColor.onSurface)
            .padding(.horizontal, 12).frame(minWidth: 48, minHeight: 34)
            .background(Capsule().fill(selected ? BucksColor.secondary : BucksColor.surface))
            .overlay(Capsule().strokeBorder(selected ? Color.clear : BucksColor.outline, lineWidth: 1))
            .padding(.vertical, 5)   // 44 pt tap target around the 34 pt chip
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Horizontally scrolling single-select chips.
public struct ChipRow: View {
    let items: [String]; var selected: String?; let onTap: (String) -> Void
    public init(_ items: [String], selected: String? = nil, onTap: @escaping (String) -> Void) { self.items = items; self.selected = selected; self.onTap = onTap }
    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(items, id: \.self) { i in BucksChip(i, selected: i == selected) { onTap(i) } } }
        }
    }
}

/// Wrapping multi-select chips.
public struct FlowChips: View {
    let items: [String]; var selected: Set<String>; let onTap: (String) -> Void
    public init(_ items: [String], selected: Set<String> = [], onTap: @escaping (String) -> Void) { self.items = items; self.selected = selected; self.onTap = onTap }
    public var body: some View {
        FlowLayout(spacing: 8) { ForEach(items, id: \.self) { i in BucksChip(i, selected: selected.contains(i)) { onTap(i) } } }
    }
}

/// Left-to-right wrapping layout.
public struct FlowLayout: Layout {
    var spacing: CGFloat
    public init(spacing: CGFloat = 8) { self.spacing = spacing }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, f) in arrange(bounds.width, subviews).frames.enumerated() { subviews[i].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        var frames: [CGRect] = []
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxX = max(maxX, x - spacing)
        }
        return (frames, CGSize(width: maxX, height: y + rowH))
    }
}

// MARK: - Rows

/// Icon + title + subtitle + trailing view.
public struct ListRow<Leading: View, Trailing: View>: View {
    let title: String; var subtitle: String?; let leading: Leading; let trailing: Trailing; var onTap: (() -> Void)?
    public init(_ title: String, subtitle: String? = nil, onTap: (() -> Void)? = nil, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.onTap = onTap; self.leading = leading(); self.trailing = trailing()
    }
    public var body: some View {
        // List row (component 6): at least 56 high and growing with the text; titles wrap to two lines before they cut off.
        let row = HStack(spacing: 14) {
            leading
            VStack(alignment: .leading, spacing: 0) {
                Text(title).bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                if let subtitle { Text(subtitle).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }.padding(.horizontal, Gutter).padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
        if let onTap { Button(action: onTap) { row }.buttonStyle(.plain) } else { row }
    }
}
public extension ListRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, onTap: (() -> Void)? = nil, @ViewBuilder leading: () -> Leading) {
        self.init(title, subtitle: subtitle, onTap: onTap, leading: leading) { EmptyView() }
    }
}

/// One step of a status timeline (order / ride progress).
public struct StatusLine: View {
    let text: String; var detail: String?; let done: Bool; let now: Bool; var last: Bool
    public init(_ text: String, detail: String? = nil, done: Bool, now: Bool, last: Bool = false) { self.text = text; self.detail = detail; self.done = done; self.now = now; self.last = last }
    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Circle().fill(done ? BucksColor.good : now ? BucksColor.onSurface : BucksColor.outline).frame(width: 12, height: 12)
                if !last { Rectangle().fill(done ? BucksColor.good : BucksColor.outlineVariant).frame(width: 2, height: 30) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(text).bucks(.titleSmall).foregroundStyle(done || now ? BucksColor.onSurface : BucksColor.onSurfaceVariant)
                if now, let detail { Text(detail).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant) }
            }.offset(y: -3)
        }
    }
}

/// Thumbs-up / thumbs-down vote chip.
public struct VoteButton: View {
    let title: String; let active: Bool; let up: Bool; let action: () -> Void
    public init(_ title: String, active: Bool, up: Bool, action: @escaping () -> Void) { self.title = title; self.active = active; self.up = up; self.action = action }
    public var body: some View {
        let fg = !active ? BucksColor.onSurface : up ? BucksColor.good : BucksColor.bad
        let bg = !active ? BucksColor.surfaceContainer : up ? BucksColor.goodTint : BucksColor.badTint
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 6) {
                Image(systemName: up ? "arrow.up" : "arrow.down").font(.system(size: 12, weight: .bold))
                Text(title).font(.bucks(.labelMedium))
            }.foregroundStyle(fg).padding(.horizontal, 12).padding(.vertical, 8).background(Capsule().fill(bg))
        }.buttonStyle(.plain)
    }
}

// MARK: - Top bar

/// The cart shortcut shown next to Messages in every top bar that has Messages: the piece count for the badge and what a tap does.
/// Provided once by the signed-in shell (`.environment(\.bucksCartAction, …)`); nil hides it (Android's LocalCartAction).
public struct CartAction {
    public var count: Int
    public var open: () -> Void
    public init(count: Int, open: @escaping () -> Void) { self.count = count; self.open = open }
}
private struct CartActionKey: EnvironmentKey { static let defaultValue: CartAction? = nil }
public extension EnvironmentValues {
    var bucksCartAction: CartAction? { get { self[CartActionKey.self] } set { self[CartActionKey.self] = newValue } }
}

/// The bell in every top bar that has Messages: how many notifications are unread and what a tap does (Android's LocalNotifAction).
/// Notifications have their own bell, so a waiting sync request is never hidden inside the chat count. Nil hides it.
public struct NotifAction {
    public var count: Int
    public var open: () -> Void
    public init(count: Int, open: @escaping () -> Void) { self.count = count; self.open = open }
}
private struct NotifActionKey: EnvironmentKey { static let defaultValue: NotifAction? = nil }
public extension EnvironmentValues {
    var bucksNotifAction: NotifAction? { get { self[NotifActionKey.self] } set { self[NotifActionKey.self] = newValue } }
}

/// Opens a person's profile or a business/listing page from wherever their name or picture shows.
private struct OpenPersonKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
private struct OpenListingKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
private struct OpenMediaKey: EnvironmentKey { static let defaultValue: ((MediaRequest) -> Void)? = nil }
public extension EnvironmentValues {
    var openPerson: ((String) -> Void)? { get { self[OpenPersonKey.self] } set { self[OpenPersonKey.self] = newValue } }
    var openListing: ((String) -> Void)? { get { self[OpenListingKey.self] } set { self[OpenListingKey.self] = newValue } }
    var openMedia: ((MediaRequest) -> Void)? { get { self[OpenMediaKey.self] } set { self[OpenMediaKey.self] = newValue } }
}
public extension View {
    /// Makes a name or picture open that person's profile. Nil or empty `id` leaves it as it is.
    /// `inSheet`: the name sits in a sheet, which closes first so the profile shows.
    func opensProfile(_ id: String?, name: String = "", inSheet: Bool = false) -> some View { modifier(OpensProfile(id: id, name: name, inSheet: inSheet)) }
    /// Makes a business/page name or picture open that listing's universal profile.
    func opensListing(_ id: String?, title: String = "", inSheet: Bool = false) -> some View { modifier(OpensListing(id: id, title: title, inSheet: inSheet)) }
}
private struct OpensProfile: ViewModifier {
    let id: String?; let name: String; let inSheet: Bool
    @Environment(\.openPerson) private var openPerson
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        if let id, !id.isEmpty, let openPerson {
            Button {
                if inSheet { dismiss(); Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); openPerson(id) } } else { openPerson(id) }
            } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityHint(name.isEmpty ? "Opens their profile" : "Opens \(name)'s profile")
        } else { content }
    }
}
private struct OpensListing: ViewModifier {
    let id: String?; let title: String; let inSheet: Bool
    @Environment(\.openListing) private var openListing
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        if let id, !id.isEmpty, let openListing {
            Button {
                if inSheet { dismiss(); Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); openListing(id) } } else { openListing(id) }
            } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityHint(title.isEmpty ? "Opens page" : "Opens \(title)")
        } else { content }
    }
}

/// The one count badge (Android's CountBadge): a small red pill, "99+" at most, nothing for zero. `ringed` gives it a ring in the
/// surface colour so it stays clear of the icon it rides on; without the ring it sits inline, next to a tab label or at a row's end.
public struct CountBadge: View {
    let count: Int; var ringed: Bool
    public init(_ count: Int, ringed: Bool = false) { self.count = count; self.ringed = ringed }
    public var body: some View {
        // The wrapper stays put while the count changes, so 0 → 1 pops too.
        ZStack {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)").font(.bucks(.labelSmall)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    .contentTransition(.numericText(value: Double(count)))
                    .padding(.horizontal, 4.5).frame(minWidth: 17, minHeight: 17)
                    .background(Capsule().fill(BucksColor.error))
                    .padding(ringed ? 1.5 : 0).background(Capsule().fill(ringed ? BucksColor.surface : .clear))
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(bucksReduceMotion ? nil : Motion.emphasized(Motion.short), value: count)
        .bumpOnIncrease(count)
        .accessibilityHidden(true)
    }
}

/// A top-bar icon with its count riding on the top corner. The count belongs in the button's label, so the badge itself is silent.
/// `ring` swings the icon like a bell when the count goes up (the notifications bell).
public struct BadgedIcon: View {
    let systemImage: String; let count: Int; var size: CGFloat; var color: Color; var ring: Bool
    public init(_ systemImage: String, count: Int, size: CGFloat = 20, color: Color = BucksColor.onSurface, ring: Bool = false) {
        self.systemImage = systemImage; self.count = count; self.size = size; self.color = color; self.ring = ring
    }
    public var body: some View {
        Image(systemName: systemImage).font(.system(size: size)).foregroundStyle(color)
            .modifier(RingIf(on: ring, count: count))
            .frame(width: 44, height: 44)
            .overlay(alignment: .topTrailing) { CountBadge(count, ringed: true).offset(x: -1, y: 4) }
    }
}
private struct RingIf: ViewModifier {
    let on: Bool; let count: Int
    func body(content: Content) -> some View { if on { content.ringOnIncrease(count) } else { content } }
}

/// The counts a post's ↑ and ↓ carry; nil hides that number (Android's postCountsShown). Before I vote, only the larger side shows (ties
/// show the ups, nothing while nobody voted). Once I've voted, both numbers show.
public func postCountsShown(up: Int, down: Int, my: Int) -> (up: Int?, down: Int?) {
    if my != 0 { return (up, down) }
    return up >= down ? (up > 0 ? up : nil, nil) : (nil, down)
}

/// ↑ | ↓ (recommend | not recommend) in one rounded pill (Android's VotePill). One tap votes; tapping the arrow I already chose takes my vote back. The arrow hops
/// when it lights up and the number rolls to its new value.
public struct VotePill: View {
    let my: Int, up: Int, down: Int; let onVote: (Int) -> Void
    public init(my: Int, up: Int, down: Int, onVote: @escaping (Int) -> Void) { self.my = my; self.up = up; self.down = down; self.onVote = onVote }
    public var body: some View {
        let shown = postCountsShown(up: up, down: down, my: my)
        HStack(spacing: 0) {
            half("arrow.up", 1, shown.up, label: "Recommend, \(up)", hint: my == 1 ? "Remove recommendation" : "Recommend")
            Rectangle().fill(BucksColor.outlineVariant).frame(width: 1, height: 20)
            half("arrow.down", -1, shown.down, label: "Not recommend, \(down)", hint: my == -1 ? "Take back my vote" : "Not recommend")
        }
        .background(Capsule().fill(BucksColor.surfaceContainer))
        .animation(bucksReduceMotion ? nil : Motion.emphasized(), value: up)
        .animation(bucksReduceMotion ? nil : Motion.emphasized(), value: down)
    }
    /// Simple line arrow matching Android (bold when selected; shape/weight + fill, never colour alone).
    private func half(_ icon: String, _ v: Int, _ n: Int?, label: String, hint: String) -> some View {
        let on = my == v
        let color = on ? BucksColor.onSurface : BucksColor.onSurfaceVariant
        return Button { onVote(v) } label: {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 15, weight: on ? .heavy : .semibold)).nudgeWhen(on, dir: CGFloat(v))
                if let n { Text(" \(n)").font(.bucks(.labelLarge)).fontWeight(on ? .heavy : .semibold).contentTransition(.numericText(value: Double(n))) }
            }
            .foregroundStyle(color).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityHint(hint)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The compact ↑ n / ↓ n pair (owner decision: arrows only, no big Recommend buttons). Used for a page's own vote, and for every
/// product and service row. `mine` is my vote (1, -1 or nil): that arrow is ink with a filled shape. `onVote` gets the arrow tapped;
/// the caller decides whether a second tap on my arrow takes the vote back. `enabled` false shows the counts only (my own page).
public struct ArrowVotes: View {
    let up: Int; let down: Int; let mine: Int?; var enabled: Bool; var subject: String; let onVote: (Int) -> Void
    public init(up: Int, down: Int, mine: Int?, enabled: Bool = true, subject: String = "", onVote: @escaping (Int) -> Void) {
        self.up = up; self.down = down; self.mine = mine; self.enabled = enabled; self.subject = subject; self.onVote = onVote
    }
    public var body: some View {
        HStack(spacing: 6) {
            arrow(1, up, "Recommend")
            arrow(-1, down, "Not recommend")
        }
    }
    private func arrow(_ v: Int, _ n: Int, _ word: String) -> some View {
        let on = mine == v
        let name = v == 1 ? "arrow.up" : "arrow.down"
        return Button { onVote(v) } label: {
            HStack(spacing: 4) {
                Image(systemName: name).font(.system(size: 13, weight: on ? .heavy : .semibold)).accessibilityHidden(true)
                Text("\(n)").font(.bucks(.labelMedium)).fontWeight(.bold).monospacedDigit()
            }
            .foregroundStyle(on ? BucksColor.onSecondary : BucksColor.onSurface)
            .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 36)
            .background(Capsule().fill(on ? BucksColor.secondary : BucksColor.surfaceVariant))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(subject.isEmpty ? "\(word), \(n)" : "\(word) \(subject), \(n)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The small comment box under a post, wherever a post shows (Android's InlineCommentBox): one quiet line until someone types, then a
/// send arrow. Voting is one tap on an arrow; saying why is this box, never a sheet in the way.
public struct InlineCommentBox: View {
    let onSend: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    public init(onSend: @escaping (String) -> Void) { self.onSend = onSend }
    public var body: some View {
        HStack(spacing: 0) {
            TextField("", text: Binding(get: { text }, set: { text = String($0.prefix(1000)) }), prompt: Text("Add a comment").foregroundStyle(BucksColor.onSurfaceVariant))
                .font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurface).focused($focused).submitLabel(.send).onSubmit(send)
                .padding(.vertical, 9)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(action: send) { Image(systemName: "paperplane.fill").font(.system(size: 16)).foregroundStyle(BucksColor.primary).frame(width: 36, height: 36).contentShape(Circle()) }
                    .buttonStyle(.plain).accessibilityLabel("Send comment")
            }
        }
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 36)
        .background(Capsule().fill(BucksColor.surfaceContainer))
    }
    private func send() { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }; onSend(t); text = ""; focused = false }
}


public struct BucksTopBar<Actions: View>: View {
    var title: String?; var onBack: (() -> Void)?; var onMenu: (() -> Void)?; var unread: Int; var onChat: (() -> Void)?
    let actions: Actions
    @Environment(\.bucksCartAction) private var cart
    @Environment(\.bucksNotifAction) private var notif
    public init(title: String? = nil, onBack: (() -> Void)? = nil, onMenu: (() -> Void)? = nil, unread: Int = 0, onChat: (() -> Void)? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title; self.onBack = onBack; self.onMenu = onMenu; self.unread = unread; self.onChat = onChat; self.actions = actions()
    }
    public var body: some View {
        HStack(spacing: 0) {
            if let onBack { barButton("arrow.left", "Back", onBack) }
            else if let onMenu { barButton("line.3.horizontal", "Menu", onMenu) }
            else { Color.clear.frame(width: 12, height: 44) }
            Group {
                if let title { Text(title).glass(.section).foregroundStyle(BucksColor.onSurface).lineLimit(2).minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader) }
                else { BucksWordmark(height: 26) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
            actions
            if onChat != nil, let cart {
                Button(action: cart.open) { BadgedIcon("cart.fill", count: cart.count) }
                    .buttonStyle(.plain).accessibilityLabel(cart.count > 0 ? "Cart, \(cart.count) item\(cart.count == 1 ? "" : "s")" : "Cart")
            }
            if onChat != nil, let notif {
                Button(action: notif.open) { BadgedIcon("bell", count: notif.count, size: 21, ring: true) }
                    .buttonStyle(.plain).accessibilityLabel(notif.count > 0 ? "Notifications, \(notif.count) new" : "Notifications")
            }
            if let onChat {
                Button(action: onChat) { BadgedIcon("ellipsis.message.fill", count: unread, size: 21) }
                    .buttonStyle(.plain).accessibilityLabel(unread > 0 ? "Messages, \(unread) unread" : "Messages")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity)
    }
    private func barButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        GlassIconButton(icon, label: label, action: action).padding(.trailing, 4)
    }
}
public extension BucksTopBar where Actions == EmptyView {
    init(title: String? = nil, onBack: (() -> Void)? = nil, onMenu: (() -> Void)? = nil, unread: Int = 0, onChat: (() -> Void)? = nil) {
        self.init(title: title, onBack: onBack, onMenu: onMenu, unread: unread, onChat: onChat) { EmptyView() }
    }
}

// MARK: - Dispatch visuals

/// Pickup (green dot) and drop (red dot) in a tinted box; `trailing` sits at the pickup row's end.
public struct RoutePoints<Trailing: View>: View {
    let pickup: String; let drop: String; let trailing: Trailing
    public init(pickup: String, drop: String, @ViewBuilder trailing: () -> Trailing) { self.pickup = pickup; self.drop = drop; self.trailing = trailing() }
    public var body: some View {
        VStack(spacing: 0) {
            row(pickup, BucksColor.good, showTrailing: true)
            row(drop, BucksColor.bad, showTrailing: false)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceContainer))
    }
    private func row(_ t: String, _ c: Color, showTrailing: Bool) -> some View {
        HStack(spacing: 10) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text(t).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if showTrailing { trailing }
        }.padding(.vertical, 5)
    }
}
public extension RoutePoints where Trailing == EmptyView {
    init(pickup: String, drop: String) { self.init(pickup: pickup, drop: drop) { EmptyView() } }
}

/// Round call button plus a "message ..." pill.
public struct MessageBar: View {
    let hint: String; let onCall: () -> Void; let onMessage: () -> Void
    public init(hint: String, onCall: @escaping () -> Void, onMessage: @escaping () -> Void) { self.hint = hint; self.onCall = onCall; self.onMessage = onMessage }
    public var body: some View {
        HStack(spacing: 10) {
            Button(action: onCall) {
                Image(systemName: "phone.fill").font(.system(size: 17)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 44, height: 44).background(Circle().fill(BucksColor.surfaceVariant))
            }.buttonStyle(.plain).accessibilityLabel("Call")
            Button(action: onMessage) {
                HStack {
                    Text(hint).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "paperplane.fill").font(.system(size: 15)).foregroundStyle(BucksColor.onSurfaceVariant)
                }.padding(.horizontal, 16).frame(minHeight: 44).background(Capsule().fill(BucksColor.surfaceVariant)).contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel("Message")
        }
    }
}

// MARK: - Confirm dialog

public extension View {
    /// Two-button confirmation alert. `destructive` colours the confirm button red.
    func bucksConfirm(isPresented: Binding<Bool>, title: String, message: String? = nil, confirmTitle: String, cancelTitle: String = "Cancel", destructive: Bool = false, onConfirm: @escaping () -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            Button(cancelTitle, role: .cancel) {}
            Button(confirmTitle, role: destructive ? .destructive : nil, action: onConfirm)
        } message: { if let message { Text(message) } }
    }

    /// Standard screen background.
    func bucksBackground() -> some View { background(BucksColor.background.ignoresSafeArea()) }
}
