import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Encrypted direct chats (Phase E1, docs/E2EE_ARCHITECTURE.md): the header line, the Safety number screen and encrypted attachments.
// Same English copy as Android (E2eeCopy).

/// Under the chat's title bar: a lock and "End-to-end encrypted". Tapping it opens the Safety number screen.
struct E2eeHeaderLine: View {
    let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 11, weight: .semibold))
                Text(E2eeCopy.header).bucks(.labelMedium)
            }
            .foregroundStyle(BucksColor.onSurfaceVariant).frame(maxWidth: .infinity).frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("Shows the safety number for this chat")
    }
}

/// The 60-digit safety number in 12 groups of 5, its QR code, and a scan to compare with the other phone.
struct SafetyNumberSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let conversationId: String
    let peerId: String
    let peerName: String
    @State private var digits: String?
    @State private var loaded = false
    @State private var verdict: Bool?
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let digits {
                        QRBox(text: SafetyNumber.qrPayload(digits), side: 220, label: "Safety number code")
                        let g = SafetyNumber.groups(digits)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                            ForEach(Array(g.enumerated()), id: \.offset) { _, s in
                                Text(s).font(.system(.title3, design: .monospaced)).foregroundStyle(BucksColor.onSurface)
                            }
                        }
                        .accessibilityElement(children: .combine).accessibilityLabel("Safety number \(g.joined(separator: " "))")
                        Text(E2eeCopy.safetyExplain(peerName)).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center)
                        if let verdict {
                            Notice(verdict ? E2eeCopy.match : E2eeCopy.mismatch(peerName))
                        }
                        #if os(iOS)
                        PrimaryButton(E2eeCopy.scan) { scanning = true }
                        #endif
                    } else if loaded {
                        Muted(E2eeCopy.settingUp).multilineTextAlignment(.center)
                    } else {
                        ProgressView()
                    }
                    Muted(E2eeCopy.historyWarning).multilineTextAlignment(.center)
                }
                .padding(Gutter)
            }
            .navigationTitle(E2eeCopy.safetyTitle).bucksInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task {
                if let me = session.me?.id { digits = await E2ee.shared.safetyNumber(conversationId, me: me, peer: peerId) }
                loaded = true
            }
            #if os(iOS)
            .sheet(isPresented: $scanning) {
                QRScannerSheet(onResult: scanned, onUnavailable: { session.toast("The scanner isn't available on this phone yet.") })
            }
            #endif
        }
    }

    private func scanned(_ raw: String) {
        guard let digits else { return }
        if let same = SafetyNumber.compare(mine: digits, scanned: raw) { verdict = same } else { session.toast(E2eeCopy.notACode) }
    }
}

/// An attachment of an encrypted message: downloaded, decrypted on the phone, then shown (photos) or offered to open (anything else).
struct E2eeAttachmentView: View {
    let a: ChatAttachment
    let fg: Color
    @Environment(AppSession.self) private var session
    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        if a.isImage {
            Group {
                if let image { Color.clear.overlay { image.resizable().scaledToFill() }.clipped() }
                else if failed { Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(fg.opacity(0.6)) }
                else { ProgressView() }
            }
            .frame(width: 240, height: 240).background(fg.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
            .onTapGesture { open() }.accessibilityLabel("Photo").accessibilityAddTraits(.isButton)
            .task(id: a.path) { await loadImage() }
        } else {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: a.isVideo ? "play.circle.fill" : a.isAudio ? "waveform" : "doc.text").font(.system(size: 24)).foregroundStyle(fg)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.name.isEmpty ? "Attachment" : a.name).bucks(.titleSmall).foregroundStyle(fg).lineLimit(1)
                        Text(humanFileSize(a.size)).bucks(.labelSmall).foregroundStyle(fg.opacity(0.8))
                    }
                }
                .padding(12).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.10)))
            }.buttonStyle(.plain)
        }
    }

    private func loadImage() async {
        guard let k = a.e2eeKey, let n = a.e2eeNonce, let data = try? await E2ee.shared.openFile(path: a.path, key: k, nonce: n) else { failed = true; return }
        #if canImport(UIKit)
        if let ui = UIImage(data: data) { image = Image(uiImage: ui) } else { failed = true }
        #elseif canImport(AppKit)
        if let ns = NSImage(data: data) { image = Image(nsImage: ns) } else { failed = true }
        #endif
    }

    private func open() { E2eeAttachmentView.open(a, session: session) }

    /// Decrypts into the cache and hands the file to the phone's own viewer.
    @MainActor static func open(_ a: ChatAttachment, session: AppSession) {
        guard let k = a.e2eeKey, let n = a.e2eeNonce else { return }
        session.toast("Opening…")
        Task {
            do {
                let data = try await E2ee.shared.openFile(path: a.path, key: k, nonce: n)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("opened", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = a.name.isEmpty ? "file" : String(a.name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || ".-_".unicodeScalars.contains($0) ? Character($0) : "_" }.suffix(80))
                let file = dir.appendingPathComponent(name)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
                FileOpener.present(file)
            } catch { session.toast("No app on this phone can open that file, or the download failed.") }
        }
    }
}
