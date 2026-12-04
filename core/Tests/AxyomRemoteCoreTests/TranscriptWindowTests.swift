import XCTest
@testable import AxyomRemoteCore

final class TranscriptWindowTests: XCTestCase {
    func testShortSessionLoadsWholeOrAfterCache() {
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: nil, messageCount: 120), .full)
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: 100, messageCount: 120), .after(100))
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: nil, messageCount: nil), .full)
    }

    func testLongSessionOpensWithNewestRows() {
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: nil, messageCount: 5000), .tail(4700))
        // An old cache would pull a big gap: take the tail instead.
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: 1000, messageCount: 5000), .tail(4700))
        // A recent cache only needs what is new.
        XCTAssertEqual(TranscriptWindow.plan(cachedMax: 4900, messageCount: 5000), .after(4900))
    }

    func testOlderPages() {
        XCTAssertEqual(TranscriptWindow.olderStart(firstSequence: 4701), 4400)
        XCTAssertEqual(TranscriptWindow.olderStart(firstSequence: 120), 0)
        XCTAssertNil(TranscriptWindow.olderStart(firstSequence: 1))
        XCTAssertTrue(TranscriptWindow.tailLooksWrong(received: 3))
        XCTAssertFalse(TranscriptWindow.tailLooksWrong(received: 300))
    }

    func testLoadStopsBeforeTheRowsAlreadyOnScreen() async throws {
        let pairing = PairingPayload(server: "https://sync.example", key: "personal-key", seed: "seed", issuedAt: 0)
        let phone = DeviceInfo(deviceId: "phone1", name: "iPhone", type: "mobile", platform: "ios", connectedAt: 0, lastActiveAt: 0)
        let crypto = try SyncCrypto(seed: "seed", memberId: "owner")
        let box = SocketBox()
        let client = RemoteClient(pairing: pairing, crypto: crypto, device: phone, factory: { url in box.make(url) },
                                  sleep: { _ in })
        func row(_ seq: Int) throws -> String {
            let s = try crypto.encrypt("r\(seq)")
            let m = EncryptedMessage(id: "m\(seq)", sequence: seq, createdAt: 1000, source: "agent", direction: "output", encryptedContent: s.ciphertext, iv: s.iv, metadata: nil)
            return String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
        }
        let load = Task { try await client.loadTranscript(sessionId: "s1", afterSequence: 10, beforeSequence: 14) }
        await assertEventually { box.sockets.first?.sentTypes == ["syncRequest"] }
        let room = box.sockets[0]
        // The page has more, but it already reaches the rows on screen: no second request.
        room.push(#"{"type":"syncResponse","messages":[\#(try row(11)),\#(try row(12)),\#(try row(13)),\#(try row(14))],"hasMore":true,"cursor":"14"}"#)
        let items = try await load.value
        XCTAssertEqual(items.map(\.sequence), [11, 12, 13])
        XCTAssertEqual(room.sentTypes, ["syncRequest"])
    }
}
