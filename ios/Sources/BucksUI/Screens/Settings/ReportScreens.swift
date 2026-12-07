import SwiftUI
import BucksCore

// Reports and moderation (supabase/migrations/reports.sql). Port of Android ui/screens/ReportScreens.kt.

/// The report sheet, shown by the main stack for `ReportsStore.asking`: a reason, an optional note (needed for "Something else") and,
/// when the author is someone else, a toggle to block them as well.
struct ReportSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let target: ReportTarget
    @State private var reason: String?
    @State private var note = ""
    @State private var alsoBlock = false

    private var canBlock: Bool { target.authorId != nil && target.authorId != session.me?.id && !["LISTING", "JOB"].contains(target.type) }
    private var ready: Bool { !session.reports.sending && reason != nil && (reason != "OTHER" || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Report \(target.what)").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("Bucks reads every report. The person isn't told who reported them.").padding(.top, 4).padding(.bottom, 8)
                ForEach(reportReasons, id: \.key) { r in
                    Button { reason = r.key } label: {
                        HStack(spacing: 10) {
                            Image(systemName: reason == r.key ? "largecircle.fill.circle" : "circle").foregroundStyle(reason == r.key ? BucksColor.purple : BucksColor.onSurfaceVariant)
                            Text(r.label).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface)
                            Spacer(minLength: 0)
                        }.padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(reason == r.key ? .isSelected : [])
                }
                if reason == "CHILD_SAFETY" { Muted("If a child is in danger right now, call 112 or Childline 1098 first.").padding(.top, 6) }
                TextField(reason == "OTHER" ? "What's wrong?" : "Anything else we should know? (optional)", text: $note, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder).padding(.top, 10)
                    .onChange(of: note) { _, v in if v.count > 500 { note = String(v.prefix(500)) } }
                if canBlock { Toggle("Also block \(target.authorName ?? "them")", isOn: $alsoBlock).padding(.top, 10) }
                PrimaryButton(session.reports.sending ? "Sending…" : "Send report", enabled: ready) {
                    guard let r = reason else { return }
                    Task { if await session.reports.send(target, reason: r, note: note, alsoBlock: alsoBlock) { dismiss() } }
                }.padding(.top, 14)
            }.padding(20)
        }
        .feedSheetStyle()
    }
}

/// What I reported and what Bucks decided. Reached from Account and from report notifications (route my/reports).
struct MyReportsScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        let rp = session.reports
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "My reports", onBack: { router.pop() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !rp.mineLoaded { BucksLoader().frame(maxWidth: .infinity).padding(40) }
                        else if rp.mine.isEmpty { Muted("You haven't reported anything. To report a post, comment, Moment, message, person or listing, open its menu and tap Report.") }
                        else { ForEach(rp.mine) { r in card(r).padding(.bottom, 10) } }
                        Muted("Think we got it wrong? Contact Bucks support from Account.").padding(.top, 8)
                    }.padding(.horizontal, Gutter).padding(.bottom, 24)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task { rp.loadMine() }
    }

    private func card(_ r: MyReportRow) -> some View {
        BucksCard(padding: 14) {
            HStack {
                Text(reportTypeLabel(r.targetType)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                Spacer(minLength: 0)
                Text(r.status == "OPEN" ? "Waiting" : r.status == "ACTIONED" ? "Acted on" : "Reviewed").bucks(.labelMedium)
                    .foregroundStyle(r.status == "ACTIONED" ? BucksColor.good : r.status == "OPEN" ? BucksColor.onSurfaceVariant : BucksColor.onSurface)
            }
            if !r.summary.isEmpty { Text("\u{201C}\(r.summary)\u{201D}").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).lineLimit(2).padding(.top, 4) }
            Muted("\(reportReasonLabel(r.reason)) · \(feedAgo(r.createdAt))").padding(.top, 4)
            if !r.outcome.isEmpty { Text(r.outcome).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6) }
        }
    }
}

/// Bucks staff only: one card per reported thing, most serious first. Dismiss leaves it up, Take down removes it (suspends a listing),
/// Ban also bans whoever posted it. Every reporter and the author are told the outcome.
struct StaffReportsScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var deciding: (c: ReportCase, action: String)?
    @State private var note = ""

    var body: some View {
        let rp = session.reports
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Review reports", onBack: { router.pop() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !rp.queueLoaded { BucksLoader().frame(maxWidth: .infinity).padding(40) }
                        else if rp.queue.isEmpty { Muted("No open reports.") }
                        else { ForEach(rp.queue) { c in card(c).padding(.bottom, 10) } }
                    }.padding(.horizontal, Gutter).padding(.bottom, 24)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task { rp.loadQueue() }
        .alert(title, isPresented: Binding(get: { deciding != nil }, set: { if !$0 { deciding = nil } })) {
            if deciding?.action != "DISMISS" { TextField("Note for them (optional)", text: $note) }
            Button("Cancel", role: .cancel) {}
            Button(deciding?.action == "DISMISS" ? "Dismiss" : deciding?.action == "BAN" ? "Ban" : "Confirm", role: deciding?.action == "DISMISS" ? nil : .destructive) {
                if let d = deciding { let n = String(note.prefix(500)); Task { await rp.resolve(d.c, action: d.action, note: n) } }
            }
        } message: {
            if deciding?.action == "BAN" { Text("They can't use Bucks any more, their listings are suspended and everything they posted is hidden.") }
        }
    }

    private var title: String {
        guard let d = deciding else { return "" }
        switch d.action {
        case "DISMISS": return "Leave it up?"
        case "BAN": return "Ban \(d.c.authorName)?"
        default: return d.c.targetType == "LISTING" ? "Suspend this listing?" : "Take this \(reportTypeLabel(d.c.targetType).lowercased()) down?"
        }
    }

    private func summary(_ c: ReportCase) -> String {
        var parts = ["\(c.reports) report\(c.reports == 1 ? "" : "s")", c.reasons.map(reportReasonLabel).joined(separator: ", ")]
        if c.held { parts.append("hidden while you decide") }
        parts.append("since \(feedAgo(c.firstAt))")
        return parts.joined(separator: " · ")
    }

    private func card(_ c: ReportCase) -> some View {
        BucksCard(padding: 14) {
            HStack {
                Text("\(reportTypeLabel(c.targetType)) by \(c.authorName)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                Spacer(minLength: 0)
                if c.priority >= 3 { Text("URGENT").bucks(.labelMedium).foregroundStyle(BucksColor.error) }
            }
            Muted(summary(c)).padding(.top, 2)
            if !c.text.isEmpty { Text(c.text).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(8).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8) }
            ForEach(Array(c.notes.prefix(3).enumerated()), id: \.offset) { _, n in Muted("\u{201C}\(n)\u{201D}").padding(.top, 4) }
            ForEach(Array(c.media.enumerated()), id: \.offset) { i, f in
                Button { open(f) } label: { Text(c.media.count == 1 ? "Open the file" : "Open file \(i + 1)").bucks(.labelLarge).foregroundStyle(BucksColor.purple) }.buttonStyle(.plain).padding(.top, 6)
            }
            HStack(spacing: 8) {
                SmallButton("Dismiss", tonal: true) { note = ""; deciding = (c, "DISMISS") }
                if c.targetType != "PROFILE" { SmallButton(c.targetType == "LISTING" ? "Suspend" : "Take down") { note = ""; deciding = (c, "REMOVE") } }
                if c.targetType != "LISTING", c.authorId != nil { SmallButton("Ban", tonal: true) { note = ""; deciding = (c, "BAN") } }
                Spacer(minLength: 0)
            }.padding(.top, 10)
        }
    }

    /// `file` is "bucket/path"; staff may open it while its report is open (storage policy bucks_reported_read).
    private func open(_ file: String) {
        let parts = file.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        Task {
            do {
                let url = try await Backend.shared.signedURL(bucket: parts[0], path: parts[1])
                openSystemURL(url.absoluteString) { ok in if !ok { session.toast("No app on this phone can open that file.") } }
            } catch { session.toast("Couldn't open the file. It may already be gone.") }
        }
    }
}

/// Shown instead of the app when Bucks banned this account (profiles.status BANNED): the server answers nothing else for it.
struct BannedScreen: View {
    @Environment(AppSession.self) private var session
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "nosign").font(.system(size: 48)).foregroundStyle(BucksColor.error)
            Text("This account is banned").bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center).padding(.top, 16)
            Muted("Bucks banned this account for breaking the rules. If you think this is a mistake, write to Bucks support and tell us your Bucks ID.", align: .center).padding(.top, 8)
            SmallButton("Sign out", tonal: true) { Task { await session.logout() } }.padding(.top, 24)
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).bucksBackground()
    }
}
