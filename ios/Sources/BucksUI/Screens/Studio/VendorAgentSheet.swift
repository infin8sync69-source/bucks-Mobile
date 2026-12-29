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
    @State private var lang = VoiceSettings.shared.lang
    @State private var input = ""
    @State private var busy = false
    @State private var applying = false
    @State private var ackHighRisk = false
    @State private var summary: VendorDailySummary?
    @State private var staged: VendorStagedDiff?
    @State private var turns: [VendorTurn] = []

    private let starters = ["Today's summary", "Show low stock", "Increase prices by 5%", "Add a new item"]

    var body: some View {
        VStack(spacing: 0) {
            header
            langBar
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
        .onDisappear { recognizer.cancel(); Speaker.shared.stop() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 16, weight: .bold)).foregroundStyle(BucksColor.primary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Shop Assistant").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Speak or type to update prices, stock, or check sales")
            }.frame(maxWidth: .infinity, alignment: .leading)
            GlassIconButton("xmark", label: "Close") { dismiss() }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 12)
    }

    private var langBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(voiceLanguages, id: \.tag) { item in
                    BucksChip(item.label, selected: lang == item.tag) { lang = item.tag }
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
                            session.toast(note.isEmpty ? "Reverted \(res.restoredCount) item(s)." : "Reverted \(res.restoredCount) item(s). \(note)")
                            session.listings.loadItems(listing.id)
                            await loadSummary()
                        } catch {
                            session.toast(friendlyError(error))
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
        return BucksCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isHigh ? "exclamationmark.triangle.fill" : "eye.fill")
                        .foregroundStyle(isHigh ? BucksColor.warn : BucksColor.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Preview changes (\(st.itemCount))").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Muted(st.summary)
                    }
                }
                ForEach(st.diffRows) { row in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.op == "INSERT" ? "NEW · \(row.name)" : row.name)
                                .font(.bucks(.bodyMedium)).fontWeight(.medium)
                                .foregroundStyle(BucksColor.onSurface)
                            if !row.unit.isEmpty { Muted(row.unit) }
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
                        staged = nil; ackHighRisk = false; session.toast("Preview discarded.")
                    }
                }.padding(.top, 4)
            }
        }
    }

    private func priceLine(_ row: VendorDiffRow) -> String {
        var extras: [String] = []
        if let am = row.after.mrp, let bm = row.before?.mrp, bm != am {
            extras.append("MRP ₹\(bm) → ₹\(am)")
        } else if row.before?.mrp == nil, let am = row.after.mrp, am > 0 {
            extras.append("MRP ₹\(am)")
        }
        if row.after.inStock == false { extras.append("Out of stock") }
        else if let st = row.after.stock, st != row.before?.stock { extras.append("Qty \(st)") }
        let suffix = extras.isEmpty ? "" : " · " + extras.joined(separator: " · ")
        if row.op == "INSERT" { return "₹\(row.after.price ?? 0)\(suffix)" }
        if let bp = row.before?.price, let ap = row.after.price, bp != ap {
            return "₹\(bp) → ₹\(ap)\(suffix)"
        }
        return "₹\(row.after.price ?? row.before?.price ?? 0)\(suffix)"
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
                    VStack(spacing: 4) {
                        ForEach(t.items.prefix(6)) { it in
                            HStack {
                                Text(it.name).font(.bucks(.bodyMedium)).foregroundStyle(BucksColor.onSurface)
                                Spacer()
                                Text("₹\(it.price)").font(.bucks(.bodyMedium)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                            }
                        }
                    }
                }
            }
            if t.status == "consent" {
                SmallButton("Open Cloud AI Settings") { dismiss(); router.push(.cloudAi) }
            }
            if t.actionTool == "vendor_toggle_open" {
                let targetOnline = t.actionArgs["online"].flatMap(Bool.init) ?? !listing.online
                SmallButton(targetOnline ? "Switch shop open" : "Switch shop closed") {
                    session.listings.setOnline(listing.id, targetOnline)
                }
            }
            if t.actionTool == "vendor_order_action" && listing.kind == "BUSINESS" {
                SmallButton("Open Orders") { dismiss(); onOpenOrders() }
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("e.g. Rice 65 rupaye kar do", text: $input)
                .font(.bucks(.bodyMedium))
                .submitLabel(.send)
                .onSubmit { submit(input) }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 22).fill(BucksColor.surfaceContainer))
            Button {
                recognizer.toggle(
                    lang: lang,
                    onResult: { heard in submit(heard, fromVoice: true) },
                    onError: { session.toast($0) }
                )
            } label: {
                Image(systemName: recognizer.listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(recognizer.listening ? BucksColor.error : BucksColor.primary)
                    .frame(width: 40, height: 40)
            }.buttonStyle(.plain)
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
            if fromVoice && !r.text.isEmpty { Speaker.shared.say(r.text, lang: lang) }
        }
    }

    private func apply(_ st: VendorStagedDiff) {
        applying = true
        Task {
            do {
                let res = try await Backend.shared.applyStagedCatalogue(stagedId: st.stagedId, ackHighRisk: ackHighRisk)
                staged = nil; ackHighRisk = false
                session.toast("Updated \(res.appliedCount) item(s). Undo available for 24h.")
                session.listings.loadItems(listing.id)
                await loadSummary()
                turns = Array((turns + [VendorTurn(mine: false, text: "Applied \(res.appliedCount) item(s). You can undo this from the banner above for 24 hours.")]).suffix(12))
            } catch {
                session.toast(friendlyError(error))
            }
            applying = false
        }
    }
}
