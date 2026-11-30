import XCTest
@testable import AxyomRemoteCore

final class ArtifactsTests: XCTestCase {
    let pairing = PairingPayload(server: "https://sync.example", key: "k", seed: "seed", issuedAt: 0)
    let phone = DeviceInfo(deviceId: "phone1", name: "iPhone", type: "mobile", platform: "ios", connectedAt: 0, lastActiveAt: 0)

    func testProjectHashIsLowercaseSha256Hex() {
        // sha256("abc")
        XCTAssertEqual(Artifacts.projectHash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(Artifacts.projectHash(#"C:\Users\ricar\PROJECTS\MyProject"#).count, 64)
        XCTAssertNotEqual(Artifacts.projectHash(#"C:\a"#), Artifacts.projectHash("C:/a"), "backslashes are kept as the desktop has them")
    }

    func testPathRules() {
        XCTAssertTrue(Artifacts.isArtifact(#"artifacts\report.html"#))
        XCTAssertTrue(Artifacts.isArtifact("artifacts/sub/Plan.HTML"))
        XCTAssertFalse(Artifacts.isArtifact("docs/readme.md"))
        XCTAssertFalse(Artifacts.isArtifact("other/artifacts/x.html"))
        XCTAssertFalse(Artifacts.isArtifact("artifacts/x.md"))
        XCTAssertEqual(Artifacts.name(of: #"artifacts\sub\relatorio final.html"#), "relatorio final")
    }

    func testRoomId() {
        XCTAssertEqual(RoomIds.project(org: "axyom", member: "owner", projectId: "ab12"), "org:axyom:user:owner:project:ab12")
    }

    func entry(_ c: SyncCrypto, id: String, path: String, html: String, at: Double) throws -> String {
        let p = try c.encrypt(path), h = try c.encrypt(html)
        return #"{"syncId":"\#(id)","encryptedContent":"\#(h.ciphertext)","contentIv":"\#(h.iv)","encryptedPath":"\#(p.ciphertext)","pathIv":"\#(p.iv)","lastModifiedAt":\#(at),"hasYjs":false}"#
    }

    func client(_ box: SocketBox, _ crypto: SyncCrypto) -> RemoteClient {
        RemoteClient(pairing: pairing, crypto: crypto, device: phone, factory: { box.make($0) },
                     now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    }

    func testReadsPagesInBatchesNewestFirstAndIgnoresOtherFiles() async throws {
        let crypto = try SyncCrypto(seed: "seed", memberId: "owner")
        let box = SocketBox()
        let a = try entry(crypto, id: "1", path: #"artifacts\old.html"#, html: "<h1>old</h1>", at: 1_000_000)
        let b = try entry(crypto, id: "2", path: #"artifacts\new.html"#, html: "<h1>new</h1>", at: 2_000_000)
        let md = try entry(crypto, id: "3", path: #"docs\notes.md"#, html: "# x", at: 3_000_000)
        let gone = try entry(crypto, id: "4", path: #"artifacts\gone.html"#, html: "x", at: 4_000_000)
        box.configure = { s in
            s.onSend = { text, sock in
                guard text.contains("projectSyncRequest") else { return }
                sock.push(#"{"type":"projectSyncResponse","batchIndex":0,"isLastBatch":false,"newFiles":[\#(a),\#(md)],"updatedFiles":[],"deletedSyncIds":[]}"#)
                sock.push(#"{"type":"projectSyncResponse","batchIndex":1,"isLastBatch":true,"newFiles":[\#(b),\#(gone)],"updatedFiles":[],"deletedSyncIds":["4"]}"#)
            }
        }
        let pages = try await client(box, crypto).artifactPages(projectPath: #"C:\p"#)
        XCTAssertEqual(pages.map(\.name), ["new", "old"])
        XCTAssertEqual(pages.first?.html, "<h1>new</h1>")
        XCTAssertEqual(pages.first?.path, "artifacts/new.html")
        XCTAssertEqual(pages.first?.modifiedAt, Date(timeIntervalSince1970: 2000))
        let url = box.sockets[0].url.absoluteString
        XCTAssertTrue(url.contains("project%3A" + Artifacts.projectHash(#"C:\p"#)), url)
    }

    func testEmptyProjectGivesEmptyList() async throws {
        let crypto = try SyncCrypto(seed: "seed", memberId: "owner")
        let box = SocketBox()
        box.configure = { s in s.onSend = { _, sock in sock.push(#"{"type":"projectSyncResponse","isLastBatch":true,"newFiles":[],"updatedFiles":[],"deletedSyncIds":[]}"#) } }
        let pages = try await client(box, crypto).artifactPages(projectPath: "/x")
        XCTAssertEqual(pages, [])
    }

    func testServerErrorAndSilenceAreReported() async throws {
        let crypto = try SyncCrypto(seed: "seed", memberId: "owner")
        let bad = SocketBox()
        bad.configure = { s in s.onSend = { _, sock in sock.push(#"{"type":"error","code":"bad_room","message":"Bad room id"}"#) } }
        do { _ = try await client(bad, crypto).artifactPages(projectPath: "/x"); XCTFail("should throw") }
        catch let e as RemoteClient.ClientError { XCTAssertEqual(e, .refused("bad_room: Bad room id")) }

        let silent = SocketBox()
        do { _ = try await client(silent, crypto).artifactPages(projectPath: "/x", timeout: 0.2); XCTFail("should time out") }
        catch let e as RemoteClient.ClientError { XCTAssertEqual(e, .timeout) }
    }
}
