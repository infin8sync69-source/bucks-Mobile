import SwiftUI
import BucksCore

/// My profile photo and cover, in Edit profile (pilot feedback: the profile itself only shows them). Each has a camera button:
/// choose from photos, take a photo, remove.
struct ProfilePhotoEditor: View {
    @Environment(AppSession.self) private var session
    let name: String
    @State private var mediaSlot: ProfileMediaSlot?
    /// The slot the open picker or camera is for; kept apart from mediaSlot, which the dialog clears as it closes.
    @State private var target: ProfileMediaSlot = .photo
    @State private var choosingPhoto = false
    @State private var takingPhoto = false
    @State private var busy = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(height: 120)
                .background(LinearGradient(colors: [BucksColor.surfaceContainerHigh, BucksColor.surfaceVariant], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { if let u = session.me?.coverUrl.flatMap(URL.init(string:)) { RemotePhoto(url: u) { Color.clear } } }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .bottomTrailing) { badge(session.me?.coverUrl == nil ? "Add a cover photo" : "Change cover photo") { mediaSlot = .cover }.padding(6) }
                .padding(.bottom, 42)
            ZStack(alignment: .bottomTrailing) {
                Avatar(initials: initials(name), size: 84, photoUrl: session.me?.photoUrl)
                    .padding(3).background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(BucksColor.background))
                badge(session.me?.photoUrl == nil ? "Add a profile photo" : "Change profile photo") { mediaSlot = .photo }
            }
            .padding(.leading, 12)
            if busy { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .confirmationDialog(mediaSlot == .cover ? "Cover photo" : "Profile photo", isPresented: Binding(get: { mediaSlot != nil }, set: { if !$0 { mediaSlot = nil } }), titleVisibility: .visible) {
            Button("Choose from photos") { target = mediaSlot ?? .photo; choosingPhoto = true }
            Button("Take a photo") { target = mediaSlot ?? .photo; takingPhoto = true }
            if let slot = mediaSlot, current(slot) != nil { Button("Remove", role: .destructive) { Task { await clearPicture(slot) } } }
            Button("Cancel", role: .cancel) {}
        }
        .bucksPhotoPicker(isPresented: $choosingPhoto) { picked in if let p = picked.first { let slot = target; Task { await setPicture(slot, p) } } }
        .bucksCamera(isPresented: $takingPhoto) { p in let slot = target; Task { await setPicture(slot, p) } }
    }

    private func badge(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "camera.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                .frame(width: 30, height: 30).background(Circle().fill(BucksColor.surface)).overlay(Circle().stroke(BucksColor.outline, lineWidth: 1))
                .padding(7).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(busy).accessibilityLabel(label)
    }

    private func current(_ slot: ProfileMediaSlot) -> String? { slot == .photo ? session.me?.photoUrl : session.me?.coverUrl }

    private func setPicture(_ slot: ProfileMediaSlot, _ picked: Picked) async {
        guard let me = session.me else { return }
        busy = true; defer { busy = false }
        do {
            let url = try await Backend.shared.setMyPicture(profileId: me.id, slot: slot, picked: picked, previous: current(slot))
            if slot == .photo { session.me?.photoUrl = url; session.photos[me.id] = url } else { session.me?.coverUrl = url }
            session.toast(slot == .photo ? "Profile photo updated" : "Cover photo updated")
        } catch { session.toast("Couldn't save the photo. Check your connection and try again.") }
    }

    private func clearPicture(_ slot: ProfileMediaSlot) async {
        guard let me = session.me else { return }
        busy = true; defer { busy = false }
        do {
            try await Backend.shared.clearMyPicture(profileId: me.id, slot: slot, previous: current(slot))
            if slot == .photo { session.me?.photoUrl = nil; session.photos[me.id] = .some(nil) } else { session.me?.coverUrl = nil }
        } catch { session.toast("Couldn't remove the photo. Check your connection and try again.") }
    }
}
