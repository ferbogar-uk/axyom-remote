import Foundation

/// One project card on the home screen: a project of one PC with what is going on inside it.
public struct ProjectCard: Equatable, Identifiable, Sendable {
    public var id: String              // the desktop workspace path
    public var name: String
    public var encryptedId: String
    public var sessionCount: Int
    public var needsYou: Int           // waiting for an answer or permission
    public var working: Int            // running, not waiting on you
    public var finished: Int           // done with something unread
    public var lastActivity: Date
}

/// Home screen = the projects of the PC you were last on (not a long list of sessions).
/// Pure logic so it is tested on Linux; the SwiftUI side only draws it.
public enum ProjectHome {
    /// Cards for already PC-filtered sessions. Archived sessions are ignored.
    /// Order: waiting on you first, then running, then most recent activity, then name.
    public static func cards(_ sessions: [FleetSession]) -> [ProjectCard] {
        var byProject: [String: ProjectCard] = [:]
        for s in sessions where !s.isArchived {
            var c = byProject[s.projectId] ?? ProjectCard(id: s.projectId, name: s.projectName, encryptedId: s.encryptedProjectId,
                                                          sessionCount: 0, needsYou: 0, working: 0, finished: 0, lastActivity: .distantPast)
            c.sessionCount += 1
            switch s.dot {
            case .needsYou: c.needsYou += 1
            case .working: c.working += 1
            case .done: c.finished += 1
            case nil: break
            }
            c.lastActivity = max(c.lastActivity, s.lastActivity)
            if c.encryptedId.isEmpty { c.encryptedId = s.encryptedProjectId }
            byProject[s.projectId] = c
        }
        return byProject.values.sorted {
            if $0.needsYou != $1.needsYou { return $0.needsYou > $1.needsYou }
            if $0.working != $1.working { return $0.working > $1.working }
            if $0.lastActivity != $1.lastActivity { return $0.lastActivity > $1.lastActivity }
            return $0.name.lowercased() < $1.name.lowercased()
        }
    }

    /// How many sessions wait for you across all the projects shown (the strip at the top).
    public static func needsYouTotal(_ cards: [ProjectCard]) -> Int { cards.reduce(0) { $0 + $1.needsYou } }

    /// Sessions waiting for you, newest first (what the strip opens).
    public static func waiting(_ sessions: [FleetSession]) -> [FleetSession] {
        sessions.filter { !$0.isArchived && $0.hasPendingPrompt }.sorted { $0.lastActivity > $1.lastActivity }
    }

    /// Which PC the home shows: the one saved from last time if it still exists, otherwise the
    /// online PC with the most recent session, otherwise any PC. nil only when there is no desktop.
    public static func resolvePC(saved: String?, devices: [DeviceInfo], sessions: [FleetSession]) -> String? {
        let desktops = devices.filter { $0.type == "desktop" }
        if let saved, desktops.contains(where: { $0.deviceId == saved }) { return saved }
        func newest(_ d: DeviceInfo) -> Date {
            sessions.filter { !$0.isArchived && PCSwitch.host(of: $0, devices: devices) == d.deviceId }.map(\.lastActivity).max() ?? .distantPast
        }
        let ranked = desktops.sorted {
            let a = ($0.isOnline == true ? 1 : 0, newest($0)), b = ($1.isOnline == true ? 1 : 0, newest($1))
            if a.0 != b.0 { return a.0 > b.0 }
            if a.1 != b.1 { return a.1 > b.1 }
            return $0.name.lowercased() < $1.name.lowercased()
        }
        return ranked.first?.deviceId
    }
}
