import SwiftUI
import UniformTypeIdentifiers
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

/// Studio modal sheet for bulk CSV export, template download, dry-run validation, and image-ingested import.
struct CatalogueCsvSheet: View {
    let listing: ListingRow
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var showExporter = false
    @State private var showImporter = false
    @State private var exportDoc = CsvExportDocument(content: "")
    @State private var exportFileName = "bucks-catalogue-template.csv"
    @State private var shareFileUrl: URL?
    @State private var savedNote: String?
    @State private var previewPlan: CsvImportPlan?
    @State private var summary: CsvImportSummary?
    @State private var preparing = false

    private var m: ListingsStore { session.listings }

    var body: some View {
        let items = m.items[listing.id]
        let count = items?.count ?? 0
        let idle = !m.busy && !preparing
        VStack(spacing: 0) {
            HStack {
                Text("Bulk CSV upload & export").font(.bucks(.titleLarge)).foregroundStyle(BucksColor.onSurface)
                Spacer()
                if idle {
                    Button("Close") { dismiss() }
                        .font(.bucks(.labelLarge))
                        .foregroundStyle(BucksColor.onSurfaceVariant)
                }
            }
            .padding(.horizontal, Gutter)
            .padding(.top, 18)
            .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Muted("Download a template or your current catalogue CSV, edit in Excel or Google Sheets (including Google Drive or https:// image links and Shopify exports), then upload to add or update in bulk.")
                        .padding(.bottom, 14)

                    TintButton("Download CSV template", enabled: idle) {
                        prepareExport(isTemplate: true)
                    }
                    TintButton(count > 0 ? "Export current catalogue (\(count))" : "Export sample CSV", enabled: idle) {
                        prepareExport(isTemplate: false)
                    }.padding(.top, 8)

                    Muted("Quick local starter packs:").padding(.top, 10)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CatalogueCsv.starterPacks, id: \.key) { pack in
                                BucksChip(pack.label, selected: false) {
                                    guard idle else { return }
                                    prepareStarterPack(pack.key)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }

                    if savedNote != nil || shareFileUrl != nil {
                        BucksCard(tint: true) {
                            HStack(spacing: 10) {
                                Muted(savedNote ?? shareFileUrl?.lastPathComponent ?? "")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let shareFileUrl {
                                    ShareLink(item: shareFileUrl) {
                                        Text("Share file")
                                            .font(.bucks(.labelMedium)).fontWeight(.bold)
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .foregroundStyle(BucksColor.onSecondaryContainer)
                                            .background(Capsule(style: .continuous).fill(BucksColor.secondaryContainer))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.padding(.top, 10)
                    }

                    let pickTitle = (previewPlan == nil && summary == nil) ? "Pick CSV file to upload" : "Pick another CSV"
                    if previewPlan == nil {
                        PrimaryButton(pickTitle, enabled: idle) { showImporter = true }.padding(.top, 12)
                    } else {
                        TintButton(pickTitle, enabled: idle) { showImporter = true }.padding(.top, 12)
                    }

                    if let p = m.csvProgress {
                        let frac = Double(p.done) / Double(max(p.total, 1))
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: min(max(frac, 0), 1))
                            Muted(p.phase == .uploadingMedia
                                  ? "Uploading photo \(p.done) of \(p.total)…"
                                  : "Saving batch \(p.done) of \(p.total)…")
                        }.padding(.top, 14)
                    }

                    if let plan = previewPlan {
                        BucksCard {
                            Muted(plan.format == .shopify ? "Detected Shopify CSV format" : "Detected Bucks CSV format")
                            Text("\(plan.insertCount) new · \(plan.updateCount) updates · \(plan.imagesToFetchCount) photos to fetch")
                                .font(.bucks(.titleMedium)).foregroundStyle(BucksColor.onSurface)
                                .padding(.top, 4)

                            if !plan.errors.isEmpty {
                                Notice("Fix \(plan.errors.count) row issues").padding(.top, 10)
                                ForEach(Array(plan.errors.prefix(5)), id: \.id) { err in
                                    Muted("Row \(err.rowNumber) · \(err.itemName): \(err.message)").padding(.top, 2)
                                }
                                if plan.errors.count > 5 { Muted("+\(plan.errors.count - 5) more").padding(.top, 2) }
                            }

                            if !plan.warnings.isEmpty {
                                Text("\(plan.warnings.count) notes").font(.bucks(.titleSmall)).foregroundStyle(BucksColor.onSurface).padding(.top, 10)
                                ForEach(Array(plan.warnings.prefix(5)), id: \.id) { w in
                                    Muted("Row \(w.rowNumber) · \(w.itemName): \(w.message)").padding(.top, 2)
                                }
                                if plan.warnings.count > 5 { Muted("+\(plan.warnings.count - 5) more").padding(.top, 2) }
                            }

                            if !plan.errors.isEmpty || !plan.warnings.isEmpty {
                                SmallButton("Copy warning details", tonal: true) {
                                    let lines = plan.errors.map { "ERROR Row \($0.rowNumber) (\($0.itemName)): \($0.message)" }
                                        + plan.warnings.map { "NOTE Row \($0.rowNumber) (\($0.itemName)): \($0.message)" }
                                    copyCsvReport(lines.joined(separator: "\n"))
                                }.padding(.top, 8)
                            }

                            if !plan.rows.isEmpty {
                                PrimaryButton("Import \(plan.rows.count) valid items", enabled: !m.busy) {
                                    m.importCatalogueCsv(listingId: listing.id, plan: plan) { res in
                                        summary = res
                                        previewPlan = nil
                                    }
                                }.padding(.top, 12)
                            } else if plan.errors.isEmpty {
                                Muted("No valid items found in that file.").padding(.top, 10)
                            }
                        }.padding(.top, 14)
                    }

                    if let done = summary {
                        BucksCard(tint: done.errorMessage == nil) {
                            if let err = done.errorMessage {
                                Notice("Upload stopped with an issue: \(err)")
                                Muted("Saved \(done.inserted) new, updated \(done.updated) before stopping.").padding(.top, 6)
                            } else {
                                Text("Imported \(done.inserted) new, updated \(done.updated) items.")
                                    .font(.bucks(.titleMedium)).foregroundStyle(BucksColor.onSurface)
                            }
                            if !done.imageWarnings.isEmpty {
                                let keptExisting = done.imageWarnings.contains { $0.contains("kept ") }
                                Notice(keptExisting
                                       ? "\(done.imageWarnings.count) photo notes (existing photos were kept where downloads failed)."
                                       : "\(done.imageWarnings.count) photo links could not be fetched (items saved without those images).").padding(.top, 10)
                                ForEach(Array(done.imageWarnings.prefix(5)), id: \.self) { msg in
                                    Muted(msg).padding(.top, 3)
                                }
                                if done.imageWarnings.count > 5 { Muted("+\(done.imageWarnings.count - 5) more").padding(.top, 2) }
                                SmallButton("Copy warning details", tonal: true) {
                                    copyCsvReport(done.imageWarnings.joined(separator: "\n"))
                                }.padding(.top, 8)
                            }
                        }.padding(.top, 14)
                    }
                }.padding(.horizontal, Gutter).padding(.bottom, 28)
            }
        }
        .bucksSheet(.large)
        .interactiveDismissDisabled(!idle)
        .task(id: listing.id) {
            if m.items[listing.id] == nil { _ = await m.ensureItemsLoaded(listing.id) }
        }
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: .commaSeparatedText, defaultFilename: exportFileName) { result in
            if case .success = result {
                savedNote = exportFileName.contains("template") ? "Template saved." : "Catalogue CSV saved."
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { return }
            loadCsvFile(at: url)
        }
    }

    private func prepareExport(isTemplate: Bool) {
        preparing = true
        Task {
            let current = isTemplate ? [] : await m.ensureItemsLoaded(listing.id)
            let csv = isTemplate
                ? CatalogueCsv.exportTemplate(listing: listing)
                : CatalogueCsv.exportCatalogue(listing: listing, items: current)
            let slug = listing.title.lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let name = isTemplate ? "bucks-catalogue-template.csv" : "\(slug.isEmpty ? "store" : slug)-catalogue.csv"
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? Data(csv.utf8).write(to: tmp, options: .atomic)
            exportDoc = CsvExportDocument(content: csv)
            exportFileName = name
            shareFileUrl = tmp
            preparing = false
            showExporter = true
        }
    }

    private func prepareStarterPack(_ key: String) {
        let csv = CatalogueCsv.exportStarterPack(key)
        let name = "bucks-\(key.lowercased())-starter.csv"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? Data(csv.utf8).write(to: tmp, options: .atomic)
        exportDoc = CsvExportDocument(content: csv)
        exportFileName = name
        shareFileUrl = tmp
        showExporter = true
    }

    private func loadCsvFile(at url: URL) {
        preparing = true
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 10 * 1024 * 1024,
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                preparing = false
                session.toast("Couldn't read that CSV file.")
                return
            }
            let current = await m.ensureItemsLoaded(listing.id)
            previewPlan = CatalogueCsv.parse(rawText: text, listing: listing, existingItems: current)
            summary = nil
            preparing = false
        }
    }

    private func copyCsvReport(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        session.toast("Copied warning details.")
    }
}

private struct CsvExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .plainText] }
    var content: String
    init(content: String) { self.content = content }
    init(configuration: ReadConfiguration) throws {
        self.content = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(content.utf8))
    }
}
