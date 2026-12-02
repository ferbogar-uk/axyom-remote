import SwiftUI
import AxyomRemoteCore

/// Facts about a session, from the index the PC publishes.
struct SessionInfoSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let sessionId: String
    let modelName: String

    private var session: FleetSession? { model.snapshot.sessions.first { $0.id == sessionId } }
    private var pcName: String {
        guard let host = session?.hostDeviceId else { return "—" }
        return model.snapshot.devices.first { $0.deviceId == host }?.name ?? "PC (desligado)"
    }

    var body: some View {
        NavigationStack {
            List {
                if let s = session {
                    Section {
                        HStack(spacing: 12) {
                            AgentBadge(provider: s.provider, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.headline).foregroundStyle(Theme.text)
                                Text(ProviderName.display(s.provider)).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                    Section {
                        fact("Project", s.projectName)
                        fact("Folder", s.projectId)
                        fact("PC", pcName)
                        fact("Model", modelName)
                        fact("Effort", ModelPicker.effortLabel(s.effortLevel) ?? "PC default")
                        fact("Status", s.hasPendingPrompt ? "Waiting for you" : s.isExecuting ? "Working" : "Idle")
                        if let n = s.messageCount { fact("Messages", "\(n)") }
                        if s.queuedPromptCount > 0 { fact("Queued", "\(s.queuedPromptCount)") }
                        if let c = s.createdAt { fact("Created", c.formatted(date: .abbreviated, time: .shortened)) }
                        fact("Last activity", RelativeAge.english(from: s.lastActivity))
                    }
                    Section {
                        Button { UIPasteboard.general.string = s.id; Prefs.tap() } label: {
                            Label("Copy the session ID", systemImage: "doc.on.doc")
                        }
                        .foregroundStyle(Theme.text)
                        .listRowBackground(Theme.surface)
                    }
                } else {
                    Text("This session is no longer in the list.").foregroundStyle(Theme.muted).listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.text) }
                        .accessibilityLabel("Close")
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(Theme.text).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .listRowBackground(Theme.surface)
    }
}
