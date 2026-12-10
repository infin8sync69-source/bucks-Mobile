import Foundation

/// My profile picture and cover photo (profile_media.sql), as on Android (ProfileMedia.kt). Both live in avatars/<profile id>/; the
/// database only accepts links into my own folder. Replacing or removing a picture deletes the old file afterwards.
public enum ProfileMediaSlot: Sendable {
    case photo, cover
    var column: String { self == .photo ? "photo_url" : "cover_url" }
    var prefix: String { self == .photo ? "photo" : "cover" }
}

public extension Backend {
    /// Uploads `picked` as my picture in `slot`, saves the link on my profile and returns it.
    func setMyPicture(profileId: String, slot: ProfileMediaSlot, picked: Picked, previous: String?) async throws -> String {
        let path = "\(profileId)/\(slot.prefix)-\(picked.objectName())"
        try await upload(bucket: "avatars", path: path, data: picked.data, contentType: picked.mime)
        guard let url = publicURL(bucket: "avatars", path: path)?.absoluteString else { throw BackendError.transport("Bucks isn't set up on this build") }
        do { try await update("profiles", [slot.column: url], filters: [.eq("id", profileId)]) }
        catch { try? await deleteFiles(bucket: "avatars", paths: [path]); throw error }
        await removeOldPicture(previous)
        return url
    }

    /// Takes my picture in `slot` off my profile and deletes the file.
    func clearMyPicture(profileId: String, slot: ProfileMediaSlot, previous: String?) async throws {
        try await update("profiles", [slot.column: nil], filters: [.eq("id", profileId)])
        await removeOldPicture(previous)
    }

    /// The object path inside avatars/ of one of our public links, or nil for anything else (never deletes outside the bucket).
    static func avatarPath(of url: String?) -> String? {
        guard let url, let r = url.range(of: "/storage/v1/object/public/avatars/") else { return nil }
        let path = String(url[r.upperBound...])
        return path.isEmpty || path.contains("..") ? nil : path
    }

    private func removeOldPicture(_ url: String?) async {
        if let p = Self.avatarPath(of: url) { try? await deleteFiles(bucket: "avatars", paths: [p]) }
    }
}
