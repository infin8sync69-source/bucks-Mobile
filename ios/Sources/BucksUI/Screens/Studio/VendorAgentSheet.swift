import SwiftUI
import BucksCore

private struct VendorTurn: Identifiable {
    let id = UUID()
    let mine: Bool
    let text: String
    var status: String = ""
    var choices: [String] = []
    var items: [VendorAgentItem] = []
    var actionTool: String?
    var actionArgs: [String: String] = [:]
}

/// Voice & Text Vendor Catalogue Agent for Bucks Studio (free OS STT/TTS + Gemini Flash lite).
/// Every catalogue edit stays staged in Postgres with before/after diff and risk checks;
/// nothing changes prices or stock until the owner taps Apply (and confirms large swings).
struct VendorAgentSheet: View {
    let listing: ListingRow
    let onOpenOrders: () -> Void
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var recognizer = VoiceRecognizer()
    @State private var speaker = Speaker.shared
    @State private var lang = VoiceSettings.shared.lang
    @State private var input = ""
    @State private var busy = false
    @State private var applying = false
    @State private var ackHighRisk = false
    @State private var summary: VendorDailySummary?
    @State private var staged: VendorStagedDiff?
    @State private var turns: [VendorTurn] = []
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var usedToggleTurns: Set<UUID> = []

    private let starters = ["Today's summary", "Show low stock", "Increase prices by 5%", "Add a new item"]
    private var liveListing: ListingRow { session.listings.listing(listing.id) ?? listing }
    private var sellsProducts: Bool { PageTypes.of(liveListing)?.sellsProducts == true }

    var body: some View {
        VStack(spacing: 0) {
            header
            langBar
            if let msg = statusMessage { inlineBanner(msg, isError: statusIsError) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let undo = summary?.lastUndo, !undo.logId.isEmpty { undoCard(undo) }
                    if let s = summary { summaryCard(s) }
                    if let st = staged { stagedCard(st) }
                    if turns.isEmpty {
                        FlowLayout(spacing: 8) {
                            ForEach(starters, id: \.self) { s in
                                BucksChip(s, selected: false, systemImage: "sparkles") { submit(s) }
                            }
                        }
                    }
                    ForEach(turns) { t in turnView(t) }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Muted("Checking catalogue…")
                        }.padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, Gutter)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)

            if speaker.speaking {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 14)).foregroundStyle(BucksColor.primary)
                    Text("Reading reply aloud").font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurface)
                    Spacer(minLength: 0)
                    Button("Stop") { speaker.stop() }
                        .buttonStyle(.plain)
                        .font(.bucks(.labelLarge))
                        .foregroundStyle(BucksColor.error)
                        .frame(minWidth: 44, minHeight: 36)
                        .accessibilityLabel("Stop reading aloud")
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surfaceContainer))
                .padding(.horizontal, Gutter).padding(.bottom, 6)
            }
            if recognizer.listening {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill").foregroundStyle(BucksColor.primary)
                    Text(recognizer.partial.isEmpty ? "Listening…" : recognizer.partial)
                        .font(.bucks(.bodyMedium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Done") { recognizer.stop() }
                        .font(.bucks(.labelMedium)).fontWeight(.semibold)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14).fill(BucksColor.surfaceContainer))
                .padding(.horizontal, Gutter).padding(.bottom, 6)
            }
            composer
        }
        .bucksBackground()
        .task(id: listing.id) { await loadSummary() }
        .onDisappear { recognizer.cancel(); speaker.stop() }
    }

    private func inlineBanner(_ msg: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isError ? BucksColor.error : BucksColor.good)
                .padding(.top, 2)
            Text(msg)
                .font(.bucks(.bodySmall))
                .foregroundStyle(BucksColor.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { statusMessage = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(BucksColor.onSurfaceVariant)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isError ? BucksColor.badTint : BucksColor.goodTint))
        .padding(.horizontal, Gutter).padding(.bottom, 8)
    }

    private func showStatus(_ msg: String, error: Bool = false) {
        statusMessage = msg
        statusIsError = error
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 16, weight: .bold)).foregroundStyle(BucksColor.primary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Shop Assistant").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Speak or type to update prices, stock, or check sales")
            }.frame(maxWidth: .infinity, alignment: .leading)
            GlassIconButton("xmark", label: "Close") { speaker.stop(); dismiss() }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 12)
    }

    private var langBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(voiceLanguages, id: \.tag) { item in
                    BucksChip(item.label, selected: lang == item.tag) {
                        lang = item.tag
                        VoiceSettings.shared.lang = item.tag
                    }
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, 10)
        }
    }

    private func undoCard(_ undo: VendorUndoBanner) -> some View {
        BucksCard {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last change: \(undo.summary)").bucks(.labelLarge).foregroundStyle(BucksColor.onSurface)
                    Muted("\(undo.itemCount) item(s) · Undo available for 24 hours")
                }.frame(maxWidth: .infinity, alignment: .leading)
                SmallButton("Undo", tonal: true, enabled: !applying) {
                    applying = true
                    Task {
                        do {
                            let res = try await Backend.shared.undoCatalogueChange(logId: undo.logId)
                            let note = res.stockNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            showStatus(note.isEmpty ? "Reverted \(res.restoredCount) item(s)." : "Reverted \(res.restoredCount) item(s). \(note)")
                            session.listings.loadItems(listing.id)
                            await loadSummary()
                        } catch {
                            showStatus(friendlyError(error), error: true)
                        }
                        applying = false
                    }
                }
            }
        }
    }

    private func summaryCard(_ s: VendorDailySummary) -> some View {
        BucksCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Today's Summary (IST)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                HStack(spacing: 8) {
                    miniTile("\(s.ordersToday)", "Orders")
                    miniTile("₹\(s.revenueToday)", "Sales")
                    miniTile("\(s.pendingOrders)", "Waiting")
                }
                Muted("\(s.totalItems) items · \(s.lowStockCount) low stock · \(s.outOfStockCount) out of stock")
            }
        }
    }

    private func miniTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted(label)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(BucksColor.surfaceContainer))
    }

    private func stagedCard(_ st: VendorStagedDiff) -> some View {
        let isHigh = st.riskLevel == "HIGH"
        let expiryText = formatExpiry(st.expiresAt)
        return BucksCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isHigh ? "exclamationmark.triangle.fill" : "eye.fill")
                        .foregroundStyle(isHigh ? BucksColor.warn : BucksColor.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Preview changes (\(st.itemCount))").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Muted(st.summary)
                        if !expiryText.isEmpty { Muted(expiryText) }
                    }
                }
                ForEach(st.diffRows) { row in
                    let details = diffDetailsLine(row)
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.op == "INSERT" ? "NEW · \(row.name)" : row.name)
                                .font(.bucks(.bodyMedium)).fontWeight(.medium)
                                .foregroundStyle(BucksColor.onSurface)
                            if !row.unit.isEmpty { Muted(row.unit) }
                            if !details.isEmpty { Muted(details) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(priceLine(row))
                            .font(.bucks(.bodyMedium)).fontWeight(.semibold)
                            .foregroundStyle(row.highRisk ? BucksColor.error : BucksColor.onSurface)
                    }
                    .padding(.vertical, 2)
                }
                if isHigh {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Large change warning").bucks(.labelLarge).foregroundStyle(BucksColor.warn)
                        if st.riskReasons.isEmpty {
                            Text("• Please double-check these changes before applying.").font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurface)
                        } else {
                            ForEach(st.riskReasons, id: \.self) { reason in
                                Text("• \(reason)").font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurface)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(BucksColor.warnTint))
                    Toggle(isOn: $ackHighRisk) {
                        Text("I reviewed these large changes").font(.bucks(.bodySmall)).foregroundStyle(BucksColor.onSurface)
                    }
                }
                HStack(spacing: 8) {
                    SmallButton(applying ? "Applying…" : "Apply changes", enabled: !applying && (!isHigh || ackHighRisk)) {
                        apply(st)
                    }
                    SmallButton("Discard", tonal: true, enabled: !applying) {
                        staged = nil; ackHighRisk = false; showStatus("Preview discarded.")
                    }
                }.padding(.top, 4)
            }
        }
    }

    private func priceLine(_ row: VendorDiffRow) -> String {
        let pctSuffix: String
        if let pct = row.priceChangePct, pct != 0 {
            pctSuffix = pct == pct.rounded() ? String(format: " (%+.0f%%)", pct) : String(format: " (%+.1f%%)", pct)
        } else {
            pctSuffix = ""
        }
        if row.op == "INSERT" { return "₹\(row.after.price ?? 0)" }
        if let bp = row.before?.price, let ap = row.after.price, bp != ap {
            return "₹\(bp) → ₹\(ap)\(pctSuffix)"
        }
        return "₹\(row.after.price ?? row.before?.price ?? 0)"
    }

    private func diffDetailsLine(_ row: VendorDiffRow) -> String {
        var extras: [String] = []
        let bm = row.before?.mrp
        let am = row.after.mrp
        if row.op == "INSERT" {
            if let am, am > 0 { extras.append("MRP ₹\(am)") }
            if let st = row.after.stock { extras.append("Qty \(st)") }
            if row.after.inStock == false { extras.append("Out of stock") }
        } else {
            if bm != am {
                if let bm, let am { extras.append("MRP ₹\(bm) → ₹\(am)") }
                else if let bm, am == nil { extras.append("MRP ₹\(bm) → removed") }
                else if bm == nil, let am, am > 0 { extras.append("MRP ₹\(am)") }
            }
            let bs = row.before?.stock
            let ast = row.after.stock
            if bs != ast {
                if let bs, let ast { extras.append("Qty \(bs) → \(ast)") }
                else if bs == nil, let ast { extras.append("Qty \(ast)") }
                else if let bs, ast == nil { extras.append("Qty \(bs) → removed") }
            }
            let bIn = row.before?.inStock
            let aIn = row.after.inStock
            if bIn != aIn {
                if bIn == false && aIn == true {
                    extras.append("Out of stock → In stock")
                } else if aIn == false {
                    extras.append("In stock → Out of stock")
                } else if aIn == true {
                    extras.append("In stock")
                }
            }
        }
        return extras.joined(separator: " · ")
    }

    private func formatExpiry(_ iso: String) -> String {
        let s = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let withZone = s.replacingOccurrences(of: " ", with: "T")
        let text = withZone.hasSuffix("Z") || withZone.contains("+") ? withZone : withZone + "Z"
        let frac = ISO8601DateFormatter(); frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
        guard let date = frac.date(from: text) ?? plain.date(from: text) else { return "" }
        let df = DateFormatter()
        df.dateStyle = .none
        df.timeStyle = .short
        return "Preview expires at \(df.string(from: date))"
    }

    private func itemMetaLine(_ it: VendorAgentItem) -> String {
        var parts: [String] = []
        if !it.unit.isEmpty { parts.append(it.unit) }
        if !it.inStock {
            parts.append("Out of stock")
        } else if let stock = it.stock {
            parts.append("Stock \(stock)")
        } else {
            parts.append("In stock")
        }
        return parts.joined(separator: " · ")
    }

    private func turnView(_ t: VendorTurn) -> some View {
        VStack(alignment: t.mine ? .trailing : .leading, spacing: 6) {
            HStack {
                if t.mine { Spacer(minLength: 40) }
                Text(t.text)
                    .font(.bucks(.bodyMedium))
                    .foregroundStyle(t.mine ? BucksColor.onPrimary : BucksColor.onSurface)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 16).fill(t.mine ? BucksColor.primary : BucksColor.surfaceContainer))
                if !t.mine { Spacer(minLength: 40) }
            }
            if !t.choices.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(t.choices, id: \.self) { ch in
                        BucksChip(ch, selected: false) { submit(ch) }
                    }
                }
            }
            if !t.items.isEmpty {
                BucksCard {
                    VStack(spacing: 8) {
                        ForEach(t.items.prefix(6)) { it in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.name).font(.bucks(.bodyMedium)).fontWeight(.medium).foregroundStyle(BucksColor.onSurface)
                                    let meta = itemMetaLine(it)
                                    if !meta.isEmpty {
                                        Text(meta).font(.bucks(.bodySmall))
                                            .foregroundStyle(it.inStock ? BucksColor.onSurfaceVariant : BucksColor.error)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text("₹\(it.price)").font(.bucks(.bodyMedium)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                            }
                        }
                    }
                }
            }
            if t.status == "consent" {
                SmallButton("Open Cloud AI Settings") { speaker.stop(); dismiss(); router.push(.cloudAi) }
            }
            if t.actionTool == "vendor_toggle_open" {
                if liveListing.status == "LIVE" {
                    let targetOnline = t.actionArgs["online"].flatMap(Bool.init) ?? !liveListing.online
                    let already = liveListing.online == targetOnline || usedToggleTurns.contains(t.id)
                    SmallButton(targetOnline ? "Switch shop open" : "Switch shop closed", enabled: !already) {
                        usedToggleTurns.insert(t.id)
                        session.listings.setOnline(listing.id, targetOnline)
                        showStatus(targetOnline ? "Switching shop open…" : "Switching shop closed…")
                    }
                } else {
                    Muted("This listing isn't live yet, so it can't be switched open or closed.")
                }
            }
            if t.actionTool == "vendor_order_action" && sellsProducts {
                SmallButton("Open Orders") { speaker.stop(); dismiss(); onOpenOrders() }
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Type or speak a shop command", text: $input)
                .font(.bucks(.bodyMedium))
                .submitLabel(.send)
                .onSubmit { submit(input) }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 22).fill(BucksColor.surfaceContainer))
            Button {
                speaker.stop()
                recognizer.toggle(
                    lang: lang,
                    onResult: { heard in submit(heard, fromVoice: true) },
                    onError: { showStatus($0, error: true) }
                )
            } label: {
                Image(systemName: recognizer.listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(recognizer.listening ? BucksColor.error : BucksColor.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recognizer.listening ? "Stop listening" : "Speak shop command")
            Button { submit(input) } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy ? BucksColor.onSurfaceVariant : BucksColor.primary)
            }
            .buttonStyle(.plain)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
        }
        .padding(.horizontal, Gutter).padding(.vertical, 10)
    }

    private func loadSummary() async {
        if let s = try? await Backend.shared.vendorDailySummary(listingId: listing.id) {
            summary = s
        }
    }

    private func submit(_ raw: String, fromVoice: Bool = false) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        speaker.stop()
        input = ""
        ackHighRisk = false
        turns = Array((turns + [VendorTurn(mine: true, text: q)]).suffix(12))
        busy = true
        Task {
            let r = await Backend.shared.askVendorAgent(listingId: listing.id, text: q, voice: fromVoice, lang: lang)
            busy = false
            if let s = r.staged { staged = s }
            if let sum = r.dailySummary { summary = sum }
            turns = Array((turns + [VendorTurn(mine: false, text: r.text, status: r.status, choices: r.choices, items: r.items, actionTool: r.actionTool, actionArgs: r.actionArgs)]).suffix(12))
            if fromVoice && !r.text.isEmpty { speaker.say(r.text, lang: lang) }
        }
    }

    private func apply(_ st: VendorStagedDiff) {
        applying = true
        Task {
            do {
                let res = try await Backend.shared.applyStagedCatalogue(stagedId: st.stagedId, ackHighRisk: ackHighRisk)
                staged = nil; ackHighRisk = false
                showStatus("Updated \(res.appliedCount) item(s). Undo available for 24h.")
                session.listings.loadItems(listing.id)
                await loadSummary()
                turns = Array((turns + [VendorTurn(mine: false, text: "Applied \(res.appliedCount) item(s). You can undo this from the banner above for 24 hours.")]).suffix(12))
            } catch {
                showStatus(friendlyError(error), error: true)
            }
            applying = false
        }
    }
}
