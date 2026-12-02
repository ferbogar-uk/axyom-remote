import SwiftUI
import AxyomRemoteCore

/// Starts a session on the PC through `RemoteClient.createSession`. That call
/// waits up to 30 s for the desktop's answer, and so does the label below.
struct NewSessionSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let board: FleetBoard
    /// Preselected project (long-press on a session).
    var presetProject: String? = nil
    /// Sub-agent of this session (its project is fixed).
    var parent: FleetSession? = nil
    /// Manager session that groups sub-agents.
    var manager = false

    private static let agents: [VoiceAgent] = [.claude, .codex, .grok, .opencode]

    @State private var projectId: String?
    @State private var agent: VoiceAgent = .claude
    @State private var prompt = ""
    @State private var sending = false
    @State private var failure: String?
    @State private var modelId: String?

    private var models: [PlanUsage.ModelChoice] {
        let all = model.snapshot.planUsage.first(where: { !$0.models.isEmpty })?.models ?? []
        return ModelPicker.choices(for: agent.providerId, in: all)
    }

    private var canStart: Bool {
        projectId != nil && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending && model.pcStatus.isOnline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(parent != nil ? "New sub-agent" : manager ? "New manager session" : "New session on the PC").font(.title3.bold()).foregroundStyle(Theme.text)
                    if let parent { Text("of \(parent.title)").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1) }
                    else if manager { Text("Coordinates sub-agents in the same project").font(.footnote).foregroundStyle(Theme.muted) }
                }
                Spacer()
                Button("Cancel") { dismiss() }.foregroundStyle(Theme.muted).frame(minHeight: 44)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Project").font(.footnote).foregroundStyle(Theme.muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(board.projects) { p in
                            Button { projectId = p.id } label: {
                                Text(p.name).font(.subheadline.weight(projectId == p.id ? .semibold : .regular))
                                    .foregroundStyle(projectId == p.id ? Theme.amberLight : Theme.text)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(projectId == p.id ? Theme.amberFill : .clear, in: Capsule())
                                    .overlay(Capsule().stroke(projectId == p.id ? Theme.amber : Theme.borderStrong, lineWidth: 1))
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Agent").font(.footnote).foregroundStyle(Theme.muted)
                Picker("Agent", selection: $agent) {
                    ForEach(Self.agents, id: \.self) { Text(ProviderName.display($0.providerId)).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: agent) { _, _ in modelId = nil }
                if !models.isEmpty {
                    Menu {
                        Button { modelId = nil } label: {
                            if modelId == nil { Label("PC default", systemImage: "checkmark") } else { Text("PC default") }
                        }
                        ForEach(models) { m in
                            Button { modelId = m.id } label: {
                                if modelId == m.id { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Model").foregroundStyle(Theme.muted)
                            Text(models.first(where: { $0.id == modelId })?.name ?? "PC default").foregroundStyle(Theme.text)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 14).frame(minHeight: 40)
                        .background(Theme.elevated, in: Capsule())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("What should it do?").font(.footnote).foregroundStyle(Theme.muted)
                TextEditor(text: $prompt)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(Theme.text)
                    .padding(10)
                    .frame(minHeight: 140)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.borderStrong, lineWidth: 1))
            }
            if let failure { Text(failure).font(.subheadline).foregroundStyle(Theme.danger) }
            Spacer(minLength: 0)
            Button(sending ? "Asking the PC…" : "Start on the PC") { Task { await start() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canStart)
            Text("The PC has 30 seconds to answer. If it does not, we tell you here.")
                .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
        .padding(20)
        .background(Theme.surface)
        .presentationDetents([.large])
        .onAppear { projectId = parent?.projectId ?? presetProject ?? projectId ?? board.projects.first?.id }
    }

    private func start() async {
        guard let client = model.client, let projectId else { return }
        sending = true; failure = nil
        defer { sending = false }
        do {
            _ = try await client.createSession(
                projectId: projectId,
                provider: agent.providerId,
                model: modelId,
                prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                targetDeviceId: parent?.hostDeviceId ?? model.desktopId(forEncryptedProjectId: board.projects.first(where: { $0.id == projectId })?.encryptedId),
                parentSessionId: parent?.id,
                manager: manager
            )
            dismiss()
        } catch RemoteClient.ClientError.timeout {
            failure = "The PC did not answer in 30 seconds. Check that AXYOM is open."
        } catch RemoteClient.ClientError.refused(let why) {
            failure = "O PC recusou: \(why)"
        } catch {
            failure = "Could not reach the PC. Try again."
        }
    }
}
