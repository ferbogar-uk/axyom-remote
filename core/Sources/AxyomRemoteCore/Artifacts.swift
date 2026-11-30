import Foundation
import Crypto

/// One HTML page from a project's `artifacts/` folder, as the desktop stores it in the project room
/// (request #17 (a)).
public struct ArtifactPage: Equatable, Sendable, Identifiable {
    public var id: String            // syncId
    public var path: String          // relative, forward slashes: "artifacts/report.html"
    public var name: String          // file name without the extension: "report"
    public var html: String
    public var modifiedAt: Date

    public init(id: String, path: String, name: String, html: String, modifiedAt: Date) {
        self.id = id; self.path = path; self.name = name; self.html = html; self.modifiedAt = modifiedAt
    }
}

public enum Artifacts {
    /// Lowercase hex SHA-256 of the project path exactly as the desktop has it (backslashes kept).
    public static func projectHash(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `artifacts\sub\report.html` -> `artifacts/sub/report.html`.
    public static func normalized(_ relativePath: String) -> String {
        var p = relativePath.replacingOccurrences(of: "\\", with: "/")
        while p.hasPrefix("./") { p.removeFirst(2) }
        return p
    }

    /// Only `.html` files inside `artifacts/` are listed, even if the room holds other files.
    public static func isArtifact(_ relativePath: String) -> Bool {
        let p = normalized(relativePath).lowercased()
        return p.hasPrefix("artifacts/") && p.hasSuffix(".html")
    }

    /// File name without folders or extension: `artifacts/sub/report.html` -> `report`.
    public static func name(of relativePath: String) -> String {
        let file = normalized(relativePath).split(separator: "/").last.map(String.init) ?? relativePath
        return (file as NSString).deletingPathExtension
    }

    /// Newest first; same time falls back to the name so the order never jumps.
    public static func sorted(_ pages: [ArtifactPage]) -> [ArtifactPage] {
        pages.sorted { a, b in
            a.modifiedAt != b.modifiedAt ? a.modifiedAt > b.modifiedAt : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    struct Entry: Decodable {
        let syncId: String
        let encryptedContent: String
        let contentIv: String
        let encryptedPath: String
        let pathIv: String
        let lastModifiedAt: Double?
    }

    struct Frame: Decodable {
        let type: String
        let isLastBatch: Bool?
        let newFiles: [Entry]?
        let updatedFiles: [Entry]?
        let deletedSyncIds: [String]?
        let code: String?
        let message: String?
    }

    /// Decrypt one stored entry (user key, AES-GCM, each field with its own IV). nil when it is not an
    /// artifact page or cannot be read.
    static func page(_ e: Entry, crypto: SyncCrypto) -> ArtifactPage? {
        guard let path = try? crypto.decrypt(ciphertext: e.encryptedPath, iv: e.pathIv), isArtifact(path),
              let html = try? crypto.decrypt(ciphertext: e.encryptedContent, iv: e.contentIv) else { return nil }
        let rel = normalized(path)
        return ArtifactPage(id: e.syncId, path: rel, name: name(of: rel), html: html,
                            modifiedAt: Date(timeIntervalSince1970: (e.lastModifiedAt ?? 0) / 1000))
    }
}
