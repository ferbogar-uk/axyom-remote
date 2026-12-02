import SwiftUI
import UIKit
import AxyomRemoteCore

/// Settings in the style of the Claude app: grouped rows with icons, and an
/// appearance picker with previews. Every row does something real; anything
/// the PC or server cannot do yet is not shown as a switch.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmUnpair = false

    @AppStorage(Prefs.Key.appearance) private var appearance = "system"
    @AppStorage(Prefs.Key.voiceLanguage) private var voiceLanguage = "pt-BR"
    @AppStorage(Prefs.Key.speechRate) private var speechRate = "normal"
    @AppStorage(Prefs.Key.silence) private var silence = 1.8
    @AppStorage(Prefs.Key.voiceEngine) private var voiceEngine = "azure"
    @AppStorage(Prefs.Key.azureVoice) private var azureVoice = ""

    /// One picker for engine + voice: "system", "" (server default = the PC's voice) or an Azure voice id.
    private var voiceChoice: Binding<String> {
        Binding(get: { voiceEngine == "system" ? "system" : azureVoice },
                set: { v in
                    if v == "system" { voiceEngine = "system" } else { voiceEngine = "azure"; azureVoice = v }
                })
    }

    private var voiceOptions: [(String, String)] {
        guard let s = model.voiceStatus, s.configured else { return [("system", "iPhone voice")] }
        return [("", "Same as the PC (Azure)")] + s.voices.map { ($0.id, $0.label) } + [("system", "iPhone voice")]
    }

    private var voiceFooter: String {
        guard let s = model.voiceStatus else { return "Neural voice: the server did not answer, using the iPhone voice." }
        guard s.configured else { return "Neural voice: the server has no Azure key yet, using the iPhone voice." }
        let used = s.usedChars.formatted(.number.locale(Locale(identifier: "pt_PT")))
        let cap = s.monthlyCharCap.formatted(.number.locale(Locale(identifier: "pt_PT")))
        return s.exhausted ? "Neural voice: monthly limit reached (\(used) of \(cap) characters), using the iPhone voice."
                           : "Azure neural voice: \(used) of \(cap) characters used this month. If it fails, the app uses the iPhone voice. " + (s.stt ? "Listening: Azure transcribes what you say." : "Listening: iPhone dictation (the server does not transcribe yet).")
    }
    @AppStorage(Prefs.Key.haptics) private var haptics = true
    @AppStorage(Prefs.Key.notifyLimit) private var notifyLimit = true
    @AppStorage(Prefs.Key.liveActivity) private var liveActivity = true
    @AppStorage(Prefs.Key.faceID) private var faceID = true
    @AppStorage(Prefs.Key.quickReplies) private var quickReplies = Prefs.defaultQuickReplies
    @AppStorage(Prefs.Key.notifications) private var notifications = true
    @AppStorage(Prefs.Key.notifyFinished) private var notifyFinished = true

    private var desktops: [DeviceInfo] { model.snapshot.devices.filter { $0.type == "desktop" } }

    var body: some View {
        NavigationStack {
            List {
                Section("Computers") {
                    if desktops.isEmpty {
                        row("desktopcomputer", "No PC seen yet", detail: model.snapshot.connected ? nil : "connecting…")
                    }
                    ForEach(desktops, id: \.deviceId) { pc in
                        HStack(spacing: 14) {
                            Image(systemName: "laptopcomputer").frame(width: 26).foregroundStyle(Theme.text)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.pcName(pc)).foregroundStyle(Theme.text)
                                HStack(spacing: 6) {
                                    Circle().fill(pc.isOnline == true ? Theme.green : Theme.muted).frame(width: 7, height: 7)
                                    Text(pc.isOnline == true ? "Ligado" : "Desligado").font(.footnote).foregroundStyle(Theme.muted)
                                    if let n = pc.syncedProjectIds?.count { Text("· \(n) project\(n == 1 ? "" : "s")").font(.footnote).foregroundStyle(Theme.muted) }
                                }
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                }

                if !model.snapshot.planUsage.isEmpty {
                    Section("Plan usage") {
                        PlanUsageStrip(usage: model.snapshot.planUsage)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                Section("Appearance") {
                    HStack(spacing: 12) {
                        appearanceCard("light", "Claro")
                        appearanceCard("dark", "Escuro")
                        appearanceCard("system", "Sistema")
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Theme.surface)
                }

                Section {
                    pickerRow("waveform", "Voice", selection: voiceChoice, options: voiceOptions)
                    pickerRow("globe", "Voice language", selection: $voiceLanguage, options: [("pt-BR", "Portuguese (Brazil)"), ("pt-PT", "Portuguese (Portugal)")])
                    pickerRow("speaker.wave.2", "Reading speed", selection: $speechRate, options: [("slow", "Slow"), ("normal", "Normal"), ("fast", "Fast")])
                    HStack(spacing: 14) {
                        Image(systemName: "timer").frame(width: 26).foregroundStyle(Theme.text)
                        Text("Send after silence").foregroundStyle(Theme.text)
                        Spacer()
                        Picker("", selection: $silence) {
                            Text("1.5 s").tag(1.5)
                            Text("1.8 s").tag(1.8)
                            Text("2.5 s").tag(2.5)
                        }
                        .labelsHidden()
                        .tint(Theme.muted)
                    }
                    .listRowBackground(Theme.surface)
                } header: {
                    Text("Voice and dictation")
                } footer: {
                    Text("In a voice conversation the app sends after this much silence and reads the answer aloud. " + voiceFooter)
                }

                Section {
                    toggleRow("bell", "Alert when an agent waits for you", isOn: $notifications)
                    toggleRow("checkmark.circle", "Alert when an agent finishes", isOn: $notifyFinished)
                    toggleRow("gauge.with.dots.needle.67percent", "Alert when a plan passes 80%", isOn: $notifyLimit)
                    toggleRow("platter.filled.top.iphone", "Session in the Dynamic Island", isOn: $liveActivity)
                        .onChange(of: liveActivity) { _, on in if !on { LiveActivities.shared.endAll() } }
                    row("waveform.path.ecg", "Live Activity status", detail: LiveActivities.shared.lastResult)
                        .listRowBackground(Theme.surface)
                    row("link", "Last tap on a widget or the island", detail: UserDefaults.standard.string(forKey: "lastOpenURL") ?? "No link has reached the app yet.")
                        .listRowBackground(Theme.surface)
                    toggleRow("faceid", "Ask for Face ID on open", isOn: $faceID)
                    row("iphone.radiowaves.left.and.right", "Alerts with the app closed", detail: model.pushStatus)
                        .listRowBackground(Theme.surface)
                    toggleRow("hand.tap", "Vibration on send", isOn: $haptics)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        row("gearshape", "iPhone permissions", detail: "microphone, camera, alerts", chevron: true)
                    }
                    .listRowBackground(Theme.surface)
                } header: {
                    Text("App")
                } footer: {
                    Text("With the app closed or the iPhone locked, the server sends the alert (generic text, no conversation content). Tapping the alert opens the conversation.")
                }

                Section {
                    TextField("One phrase per line", text: $quickReplies, axis: .vertical)
                        .lineLimit(3...8)
                        .foregroundStyle(Theme.text)
                        .listRowBackground(Theme.surface)
                } header: {
                    Text("Quick replies")
                } footer: {
                    Text("They appear above the text box in a conversation. One tap sends.")
                }

                Section("About") {
                    row("info.circle", "Version", detail: Self.version)
                    row("server.rack", "Servidor", detail: model.pairing.map { URL(string: $0.server)?.host ?? $0.server } ?? "—")
                }

                Section {
                    Button { confirmUnpair = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "rectangle.portrait.and.arrow.right").frame(width: 26)
                            Text("Unpair this iPhone")
                        }
                        .foregroundStyle(Theme.danger)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            .task { await model.refreshVoice() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.text) }
                        .accessibilityLabel("Close")
                }
            }
            .confirmationDialog("Unpair this iPhone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { model.unpair(); dismiss() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Deletes the key stored on this iPhone. To come back, generate a new code on the PC.")
            }
        }
    }

    // MARK: Rows

    private func row(_ icon: String, _ title: String, detail: String? = nil, chevron: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).frame(width: 26).foregroundStyle(Theme.text)
            Text(title).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
        }
        .listRowBackground(Theme.surface)
    }

    private func toggleRow(_ icon: String, _ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 26).foregroundStyle(Theme.text)
                Text(title).foregroundStyle(Theme.text)
            }
        }
        .tint(Theme.accent)
        .listRowBackground(Theme.surface)
    }

    private func pickerRow(_ icon: String, _ title: String, selection: Binding<String>, options: [(String, String)]) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).frame(width: 26).foregroundStyle(Theme.text)
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Picker("", selection: selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden()
            .tint(Theme.muted)
        }
        .listRowBackground(Theme.surface)
    }

    /// A small preview of the screen in that theme, with the orange action dot.
    private func appearanceCard(_ value: String, _ label: String) -> some View {
        let on = appearance == value
        return Button { appearance = value } label: {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xF6F7F8))
                    if value == "dark" {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x161618))
                    } else if value == "system" {
                        DiagonalHalf().fill(Color(hex: 0x161618))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(Color.gray.opacity(0.6)).frame(width: 44, height: 4)
                        Capsule().fill(Color.gray.opacity(0.6)).frame(width: 30, height: 4)
                        Spacer()
                        HStack { Spacer(); Circle().fill(Theme.accent).frame(width: 12, height: 12) }
                    }
                    .padding(10)
                }
                .frame(height: 74)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 2.5 : 1))
                Text(label).font(.subheadline).foregroundStyle(on ? Theme.text : Theme.muted)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Appearance \(label)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

/// The lower-right half of a rectangle, for the "System" preview.
private struct DiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
