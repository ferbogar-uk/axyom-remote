import XCTest
@testable import AxyomRemoteCore

final class ProjectHomeTests: XCTestCase {
    func device(_ id: String, _ name: String, online: Bool) -> DeviceInfo {
        var d = DeviceInfo(deviceId: id, name: name, type: "desktop", platform: "windows", connectedAt: 0, lastActiveAt: 0)
        d.isOnline = online
        return d
    }
    func session(_ id: String, project: String, host: String? = nil, waiting: Bool = false, running: Bool = false,
                 unread: Bool = false, archived: Bool = false, age: TimeInterval = 0) -> FleetSession {
        let now = Date()
        var s = FleetSession(id: id, title: id, projectId: project, provider: "claude-code", isExecuting: running,
                             hasPendingPrompt: waiting, isArchived: archived, hostDeviceId: host,
                             lastActivity: now.addingTimeInterval(-age), encryptedProjectId: "enc-" + project)
        if unread { s.lastMessageAt = now; s.lastReadAt = now.addingTimeInterval(-60) }
        return s
    }

    func testCardsCountEachKindPerProjectAndIgnoreArchived() {
        let cards = ProjectHome.cards([
            session("1", project: "C:\\work\\Ava", waiting: true),
            session("2", project: "C:\\work\\Ava", running: true),
            session("3", project: "C:\\work\\Ava", unread: true),
            session("4", project: "C:\\work\\Ava"),
            session("5", project: "C:\\work\\Ava", waiting: true, archived: true),
            session("6", project: "/home/x/MURY", running: true),
        ])
        XCTAssertEqual(cards.map(\.name), ["Ava", "MURY"])
        let ava = cards[0]
        XCTAssertEqual([ava.sessionCount, ava.needsYou, ava.working, ava.finished], [4, 1, 1, 1])
        XCTAssertEqual(ava.encryptedId, "enc-C:\\work\\Ava")
        XCTAssertEqual(ProjectHome.needsYouTotal(cards), 1)
    }

    func testWaitingSessionCountsAsNeedsYouNotWorkingEvenWhileRunning() {
        let c = ProjectHome.cards([session("1", project: "/p", waiting: true, running: true)])
        XCTAssertEqual([c[0].needsYou, c[0].working], [1, 0])
    }

    func testOrderNeedsYouThenWorkingThenRecentThenName() {
        let cards = ProjectHome.cards([
            session("a", project: "/old", age: 5000),
            session("b", project: "/new", age: 20),
            session("c", project: "/run", running: true, age: 9000),
            session("d", project: "/wait", waiting: true, age: 99999),
            session("e", project: "/alpha", age: 10),
        ])
        XCTAssertEqual(cards.map(\.name), ["wait", "run", "alpha", "new", "old"])
    }

    func testWaitingListIsNewestFirstAndSkipsArchived() {
        let w = ProjectHome.waiting([
            session("old", project: "/p", waiting: true, age: 100),
            session("new", project: "/p", waiting: true, age: 1),
            session("arch", project: "/p", waiting: true, archived: true),
            session("idle", project: "/p"),
        ])
        XCTAssertEqual(w.map(\.id), ["new", "old"])
    }

    func testEmptyInputGivesNoCards() {
        XCTAssertTrue(ProjectHome.cards([]).isEmpty)
        XCTAssertEqual(ProjectHome.needsYouTotal([]), 0)
    }

    func testResolvePCKeepsSavedWhileItExists() {
        let devs = [device("a", "A", online: false), device("b", "B", online: true)]
        XCTAssertEqual(ProjectHome.resolvePC(saved: "a", devices: devs, sessions: []), "a", "last PC wins even when offline")
    }

    func testResolvePCFallsBackToOnlineWithNewestSession() {
        let devs = [device("a", "A", online: true), device("b", "B", online: true), device("c", "C", online: false)]
        let sessions = [session("1", project: "/p", host: "a", age: 500), session("2", project: "/p", host: "b", age: 5),
                        session("3", project: "/p", host: "c", age: 1)]
        XCTAssertEqual(ProjectHome.resolvePC(saved: nil, devices: devs, sessions: sessions), "b")
        XCTAssertEqual(ProjectHome.resolvePC(saved: "gone", devices: devs, sessions: sessions), "b", "unknown saved PC is replaced")
    }

    func testResolvePCNilWithoutDesktopsAndIgnoresMobiles() {
        let phone = DeviceInfo(deviceId: "m", name: "iPhone", type: "mobile", platform: "ios", connectedAt: 0, lastActiveAt: 0)
        XCTAssertNil(ProjectHome.resolvePC(saved: "m", devices: [phone], sessions: []))
        XCTAssertEqual(ProjectHome.resolvePC(saved: nil, devices: [phone, device("a", "A", online: false)], sessions: []), "a")
    }
}
