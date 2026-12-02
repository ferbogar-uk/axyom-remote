import SwiftUI
import AxyomRemoteCore

/// Voice command with confirmation: new session, reply, approve, deny and
/// status. Nothing is sent until the user confirms. Reply, approve and deny go
/// to the session that is waiting for you (or the most recent one), shown on screen first.
struct VoiceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var listener = SpeechListener()
    @State private var sending = false
    @State private var failure: String?
    @State private var done: String?
    @StateObject private var speaker = ReplySpeaker()

    private var board: FleetBoard { model.board() }

    private var intent: VoiceIntent? {
        let text = listener.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !listener.listening, !text.isEmpty else { return nil }
        return VoiceCommandParser(knownProjects: board.projects.map(\.name)).parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Voice").font(.title3.bold()).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).foregroundStyle(Theme.text)
                        .background(Theme.surface, in: Circle()).overlay(Circle().stroke(Theme.border, lineWidth: 1))
                }
                .accessibilityLabel("Close")
            }
            if listener.transcript.isEmpty && listener.problem == nil {
                Text(listener.transcribing ? "A transcrever…" : listener.listening ? "Listening…" : "Tap the microphone and say what you want.")
                    .font(.body).foregroundStyle(Theme.muted)
            } else if !listener.transcript.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("You said").font(.caption).foregroundStyle(Theme.muted)
                    Text("“\(listener.transcript)”").font(.body).foregroundStyle(Theme.textSoft)
                }
                .card()
            }
            if let problem = listener.problem { Text(problem).font(.subheadline).foregroundStyle(Theme.danger) }
            if let intent { understood(intent) }
            if let failure { Text(failure).font(.subheadline).foregroundStyle(Theme.danger) }
            Text(listener.onDevice ? "Nothing is sent to the PC until you confirm. Speech recognition runs on the iPhone." : "Nothing is sent to the PC until you confirm. Speech recognition uses Apple's servers (Portuguese is not downloaded on this iPhone).")
                .font(.footnote).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Button { listener.toggle() } label: {
                    Image(systemName: listener.listening ? "stop.fill" : "mic.fill").font(.system(size: 34))
                        .foregroundStyle(Theme.onAmber).frame(width: 96, height: 96)
                        .background(Theme.amber, in: Circle())
                }
                .accessibilityLabel(listener.listening ? "Stop listening" : "Speak")
                Text(listener.listening ? "Tap to stop" : "Tap to speak").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(20)
        .background(Theme.background)
        .onDisappear { listener.stop() }
    }

    @ViewBuilder private func understood(_ intent: VoiceIntent) -> some View {
        switch intent {
        case .newSession(let agent, let project, let prompt):
            let target = resolve(project)
            VStack(alignment: .leading, spacing: 12) {
                Text("I understood this").sectionLabel(Theme.amber)
                fact("Action", "New session")
                fact("Agent", agent.map { ProviderName.display($0.providerId) } ?? "Claude")
                fact("Project", target?.name ?? "Say which project. Example: \"in \(board.projects.first?.name ?? "AXYOM")\".")
                fact("Request", prompt)
                HStack(spacing: 8) {
                    Button(sending ? "Asking the PC…" : "Confirm and start") {
                        if let target { Task { await start(agent: agent ?? .claude, project: target.id, prompt: prompt) } }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(target == nil || sending || !model.pcStatus.isOnline)
                    Button("Cancel") { listener.transcript = "" }.buttonStyle(SecondaryButtonStyle()).frame(maxWidth: 110)
                }
            }
            .card(fill: Theme.amberSurface, stroke: Theme.amberBorder)
        case .reply(let prompt):
            actionCard(title: "Answer", detail: prompt, confirm: "Confirm and send") { s in { client in
                try await client.sendPrompt(sessionId: s.id, text: prompt, source: "voice", targetDeviceId: s.hostDeviceId ?? model.desktopId(forEncryptedProjectId: s.encryptedProjectId))
                model.sessionPrompted(s.id)
                return "Reply sent to \"\(s.title)\"."
            } }
        case .approve:
            actionCard(title: "Approve", detail: "The first permission request or plan waiting in this session.", confirm: "Confirm and approve") { s in { client in
                try await decide(s, allow: true, client: client)
            } }
        case .deny:
            actionCard(title: "Refuse", detail: "The first permission request or plan waiting in this session.", confirm: "Confirm and refuse") { s in { client in
                try await decide(s, allow: false, client: client)
            } }
        case .status:
            Text("Waiting for you: \(board.waiting.count). Working: \(board.working.count).")
                .font(.subheadline).foregroundStyle(Theme.textSoft).card()
        case .empty:
            Text("I did not understand. Try again.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    /// The session a reply/approve/deny goes to: the one waiting for you, else the latest working one, else the latest.
    private var targetSession: FleetSession? {
        board.waiting.first ?? board.working.first ?? board.recent.first
    }

    @ViewBuilder private func actionCard(title: String, detail: String, confirm: String,
                                         run: @escaping (FleetSession) -> ((RemoteClient) async throws -> String)) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("I understood this").sectionLabel(Theme.amber)
            fact("Action", title)
            fact("Session", targetSession.map { "\($0.title) · \($0.projectName)" } ?? "No session found.")
            fact("Detail", detail)
            if let done { Text(done).font(.subheadline).foregroundStyle(Theme.green) }
            HStack(spacing: 8) {
                Button(sending ? "Sending…" : confirm) {
                    if let s = targetSession { Task { await perform(run(s)) } }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(targetSession == nil || sending || !model.snapshot.connected)
                Button("Cancel") { listener.transcript = "" }.buttonStyle(SecondaryButtonStyle()).frame(maxWidth: 110)
            }
        }
        .card(fill: Theme.amberSurface, stroke: Theme.amberBorder)
    }

    private func perform(_ work: (RemoteClient) async throws -> String) async {
        guard let client = model.client else { return }
        sending = true; failure = nil
        defer { sending = false }
        do {
            done = try await work(client)
            speaker.speak([done ?? ""])
        } catch RemoteClient.ClientError.refused(let why) {
            failure = why
        } catch {
            failure = "Could not reach the PC."
        }
    }

    /// Answer the first pending permission; if there is none, the first pending plan.
    private func decide(_ s: FleetSession, allow: Bool, client: RemoteClient) async throws -> String {
        let items = try await client.loadTranscript(sessionId: s.id)
        let target = s.hostDeviceId ?? model.desktopId(forEncryptedProjectId: s.encryptedProjectId)
        if let p = PendingPrompts.permissions(in: items).first {
            try await client.respondToPermission(sessionId: s.id, promptId: p.id, allow: allow, targetDeviceId: target)
            return allow ? "Approved once: \(p.rawCommand.isEmpty ? p.patternDisplayName : p.rawCommand)." : "Recusado: \(p.rawCommand.isEmpty ? p.patternDisplayName : p.rawCommand)."
        }
        if let plan = PendingPrompts.plans(in: items).first {
            try await client.respondToPlan(sessionId: s.id, promptId: plan.id, approved: allow, targetDeviceId: target)
            return allow ? "Plano aprovado." : "Plano recusado."
        }
        if !PendingPrompts.questions(in: items).isEmpty {
            throw RemoteClient.ClientError.refused("This session asks a question with options. Open the session to choose.")
        }
        throw RemoteClient.ClientError.refused("Nothing is waiting for approval in this session.")
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
            Text(value).font(.body).foregroundStyle(Theme.text)
        }
    }

    private func resolve(_ spoken: String?) -> FleetBoard.Project? {
        guard let spoken else { return board.projects.count == 1 ? board.projects.first : nil }
        return board.projects.first { $0.name.caseInsensitiveCompare(spoken) == .orderedSame }
    }

    private func start(agent: VoiceAgent, project: String, prompt: String) async {
        guard let client = model.client else { return }
        sending = true; failure = nil
        defer { sending = false }
        do {
            let encrypted = board.projects.first(where: { $0.id == project })?.encryptedId
            _ = try await client.createSession(projectId: project, provider: agent.providerId, prompt: prompt, targetDeviceId: model.desktopId(forEncryptedProjectId: encrypted))
            dismiss()
        } catch RemoteClient.ClientError.timeout {
            failure = "The PC did not answer in 30 seconds."
        } catch RemoteClient.ClientError.refused(let why) {
            failure = "O PC recusou: \(why)"
        } catch {
            failure = "Could not reach the PC."
        }
    }
}
