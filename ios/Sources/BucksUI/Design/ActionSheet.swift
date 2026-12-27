import SwiftUI

/// One row inside `BucksActionSheet`, guaranteeing consistent icons, subtitles, destructive styling, and 48 pt tap targets.
struct BucksSheetAction: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    var destructive = false
    let action: () -> Void
}

/// Reusable overflow bottom sheet replacing ad-hoc inline menus across Orders, Driver Trip, Listings, and Chat.
struct BucksActionSheet: View {
    let title: String
    let actions: [BucksSheetAction]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .bucks(.titleMedium)
                .foregroundStyle(BucksColor.onSurface)
                .padding(.horizontal, Gutter)
                .padding(.top, 18)
                .padding(.bottom, 6)
            ForEach(actions) { item in
                Button {
                    dismiss()
                    // Let the sheet dismissal begin before any follow-up modal/sheet presents on iOS.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { item.action() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(item.destructive ? BucksColor.error : BucksColor.onSurfaceVariant)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .bucks(.bodyLarge)
                                .foregroundStyle(item.destructive ? BucksColor.error : BucksColor.onSurface)
                            if let sub = item.subtitle, !sub.isEmpty {
                                Muted(sub, maxLines: 2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Gutter)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 20)
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
