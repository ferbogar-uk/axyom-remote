import SwiftUI
import AxyomRemoteCore

/// Home screen "Comando" (option A, approved 2026-11-18).
/// Shows only what the sync index really carries: who is waiting for you,
/// who is working, what happened last, and the plan usage the PC publishes.
/// Approving and replying happen inside each session.
struct ComandoView: View {
    @EnvironmentObject private var model: AppModel
    @State private var renaming: PCChoice?
    @State private var renameText = ""
    @State private var showNew = false
    @State private var showVoice = false
    @State private var path: [String] = []
    @State private var showSettings = false
    @State private var search = ""
    /// Parents whose sub-agents are folded (like the chevrons on the PC).
    @State private var collapsed: Set<String> = []

    /// What the new-session sheet starts with (long-press menu fills it).
    @State private var newPreset: (project: String?, parent: FleetSession?, manager: Bool) = (nil, nil, false)
    @State private var usagePlan: PlanUsage.Plan?

    var body: some View {
        NavigationStack(path: $path) {
            let cards = visibleCards
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    statusBanner
                    pcRow
                    waitingStrip(cards)
                    searchField
                    Text("Projects").sectionLabel(Theme.text)
                    ForEach(cards) { projectCardView($0) }
                    if cards.isEmpty { emptyState(search.isEmpty ? "projects" : "matching projects") }
                    UsageRings(usage: model.snapshot.planUsage) { plan in usagePlan = plan }
                    archivedLink
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .refreshable { try? await model.client?.refreshIndex() }
            .navigationDestination(for: String.self) { id in
                if id.hasPrefix("project:") {
                    projectScreen(String(id.dropFirst("project:".count)))
                } else {
                    switch id {
                    case "screen:usage": PlanUsageDetailView()
                    case "screen:archived": ArchivedView()
                    case "screen:pcs": computersScreen
                    case "screen:waiting": waitingScreen
                    default: SessionView(sessionId: id.hasPrefix("talk:") ? String(id.dropFirst(5)) : id, startTalking: id.hasPrefix("talk:"))
                    }
                }
            }
            .navigationTitle(homePCName)
            .toolbar(.hidden, for: .navigationBar)
            .background(BrandBackdrop())
        }
        .onChange(of: model.openRequest) { _, id in
            guard let id else { return }
            path = [id]
            model.openRequest = nil
        }
        .onAppear {
            if let id = model.openRequest { path = [id]; model.openRequest = nil }
        }
        .sheet(isPresented: $showNew) {
            NewSessionSheet(board: model.board(), presetProject: newPreset.project, parent: newPreset.parent, manager: newPreset.manager)
                .environmentObject(model)
        }
        .sheet(item: $usagePlan) { PlanUsageSheet(plan: $0) }
        .sheet(isPresented: $showVoice) { VoiceView().environmentObject(model) }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .onAppear {
            if model.isDemo && DemoData.screen == "settings" { showSettings = true }
            if model.isDemo && DemoData.screen == "usage" { usagePlan = model.snapshot.planUsage.first?.plans.first }
            if model.isDemo && DemoData.screen == "menu" { openNew(parent: model.snapshot.sessions.first { $0.id == DemoData.mainSession }) }
        }
    }

    private var pcOnline: Bool { model.pcStatus.isOnline }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                BrandMark(symbol: 38)
                HStack(spacing: 6) {
                    Circle().fill(pcOnline ? Theme.green : Theme.muted).frame(width: 8, height: 8)
                    Text(pcLine).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            Button { openNew() } label: {
                Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(pcOnline ? Theme.text : Theme.muted)
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [Theme.bevelTop, Theme.bevelBottom], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: Theme.shadow.opacity(Theme.shadowOpacity), radius: 8, x: 0, y: 3)
            }
            .disabled(!pcOnline)
            .accessibilityLabel("New session")
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3).foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [Theme.bevelTop, Theme.bevelBottom], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: Theme.shadow.opacity(Theme.shadowOpacity), radius: 8, x: 0, y: 3)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.top, 8)
    }

    private var pcLine: String {
        switch model.pcStatus {
        case .online(let name): return "\(name) \u{00B7} online"
        case .offline(let name, _): return "\(name) \u{00B7} offline"
        case .unknown: return model.snapshot.connected ? "No PC online" : "Connecting…"
        }
    }

    @ViewBuilder private var statusBanner: some View {
        if !model.snapshot.connected {
            OfflineBanner(message: model.snapshot.lastError)
        } else if case .offline(_, let lastSeen) = model.pcStatus {
            VStack(alignment: .leading, spacing: 4) {
                Text("The PC is not online").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text("\(lastSeen.map { "Seen \(RelativeAge.english(from: $0)). " } ?? "")You can read the sessions. Starting sessions only works while the PC is online.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .card(stroke: Theme.borderStrong)
        }
    }

    // MARK: Home = projects of one PC

    private var homePCName: String {
        guard let id = model.homePC, let d = model.snapshot.devices.first(where: { $0.deviceId == id }) else { return "Projects" }
        return model.pcName(d)
    }

    /// Projects of the PC, narrowed by the search box (project name only).
    private var visibleCards: [ProjectCard] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let all = model.projectCards
        return q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) }
    }

    /// PC chips: one tap switches the PC, long-press names it. The last chip lists all computers.
    @ViewBuilder private var pcRow: some View {
        let choices = model.pcChoices
        if choices.count > 1 {
            let picked = model.homePC
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(choices) { c in
                        pcChip(title: c.name, dot: c.online ? Color.green : Theme.muted, badge: c.attentionCount > 0 ? c.attentionCount : nil, on: picked == c.id) {
                            model.selectedPC = c.id; search = ""
                        }
                        .contextMenu {
                            Button { renameText = c.name; renaming = c } label: { Label("Name this PC", systemImage: "pencil") }
                            if model.pcNicknames[c.id] != nil { Button(role: .destructive) { model.pcNicknames[c.id] = nil } label: { Label("Use the AXYOM name", systemImage: "arrow.uturn.backward") } }
                        }
                        .accessibilityLabel("\(c.name), \(c.online ? "online" : "offline"), \(c.sessionCount) sessions")
                    }
                    NavigationLink(value: "screen:pcs") {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet").font(.footnote)
                            Text("Computers").font(.subheadline)
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .overlay(Capsule().stroke(Theme.borderStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .renameAlert($renaming, text: $renameText, model: model)
        }
    }

    private func pcChip(title: String, dot: Color?, badge: Int?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Prefs.tap(); action() }) {
            HStack(spacing: 7) {
                Image(systemName: "desktopcomputer").font(.footnote)
                Text(title).font(.subheadline.weight(on ? .semibold : .regular)).lineLimit(1)
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                if let badge { Text("\(badge)").font(.caption2.weight(.bold)).foregroundStyle(.black).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.accent, in: Capsule()) }
            }
            .foregroundStyle(on ? Theme.background : Theme.text)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(on ? Theme.text : .clear, in: Capsule())
            .overlay(Capsule().stroke(on ? .clear : Theme.borderStrong, lineWidth: 1))
        }
    }

    /// One quiet line: how many sessions wait for you across this PC's projects. Opens just those.
    @ViewBuilder private func waitingStrip(_ cards: [ProjectCard]) -> some View {
        let total = ProjectHome.needsYouTotal(model.projectCards)
        if total > 0 && search.isEmpty {
            NavigationLink(value: "screen:waiting") {
                HStack(spacing: 10) {
                    Circle().fill(Theme.phase).frame(width: 9, height: 9)
                    Text("\(total) need\(total == 1 ? "s" : "") you").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    Text("across \(homePCName)").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(Theme.amberSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.amberBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func projectCardView(_ c: ProjectCard) -> some View {
        NavigationLink(value: "project:" + c.id) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(c.name).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(c.sessionCount) session\(c.sessionCount == 1 ? "" : "s")").font(.caption).foregroundStyle(Theme.muted)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                if c.needsYou + c.working + c.finished > 0 {
                    HStack(spacing: 12) {
                        if c.needsYou > 0 { countTag("\(c.needsYou) need\(c.needsYou == 1 ? "s" : "") you", color: Theme.phase) }
                        if c.working > 0 { countTag("\(c.working) working", color: Theme.green) }
                        if c.finished > 0 { countTag("\(c.finished) finished", color: Theme.blue) }
                    }
                } else {
                    Text("Nothing new").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(fill: c.needsYou > 0 ? Theme.amberSurface : Theme.surface, stroke: c.needsYou > 0 ? Theme.amberBorder : Theme.border)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func countTag(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.footnote).foregroundStyle(Theme.textSoft)
        }
    }

    // MARK: Computers list

    private var computersScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.pcChoices) { c in
                    Button {
                        Prefs.tap(); model.selectedPC = c.id; search = ""; path = []
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer").font(.title3).foregroundStyle(Theme.text)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.name).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                                HStack(spacing: 6) {
                                    Circle().fill(c.online ? Theme.green : Theme.muted).frame(width: 8, height: 8)
                                    Text("\(c.online ? "Online" : "Offline") \u{00B7} \(model.projectCount(pc: c.id)) projects").font(.footnote).foregroundStyle(Theme.muted)
                                }
                            }
                            Spacer(minLength: 6)
                            if c.attentionCount > 0 { Text("\(c.attentionCount)").font(.caption2.weight(.bold)).foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 3).background(Theme.accent, in: Capsule()) }
                            if model.homePC == c.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { renameText = c.name; renaming = c } label: { Label("Name this PC", systemImage: "pencil") }
                        if model.pcNicknames[c.id] != nil { Button(role: .destructive) { model.pcNicknames[c.id] = nil } label: { Label("Use the AXYOM name", systemImage: "arrow.uturn.backward") } }
                    }
                }
                Text("Press and hold a computer to name it. Names stay on this iPhone.").font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(16)
            .renameAlert($renaming, text: $renameText, model: model)
        }
        .navigationTitle("Computers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .background(BrandBackdrop())
    }

    // MARK: Everything that waits for you on this PC

    private var waitingScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let waiting = ProjectHome.waiting(model.visibleSessions)
                waitingCards(waiting, showTitle: false, showProject: true)
                if waiting.isEmpty { Text("Nothing is waiting for you.").font(.subheadline).foregroundStyle(Theme.muted).card() }
            }
            .padding(16)
        }
        .navigationTitle("Needs you")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .background(BrandBackdrop())
    }

    // MARK: One project: needs you, working, recent

    private func projectScreen(_ id: String) -> some View {
        let board = model.board(project: id, recentLimit: 40)
        let name = FleetBoard.projectName(id)
        let q = search.trimmingCharacters(in: .whitespaces)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                searchField
                if !q.isEmpty {
                    ForEach(treeSections(project: id)) { treeSection($0) }
                } else {
                    waitingCards(board.waiting, showTitle: true, showProject: false)
                    if !board.working.isEmpty { workingSection(board.working) }
                    if !board.recent.isEmpty { recentSection(board.recent) }
                    if board.waiting.isEmpty && board.working.isEmpty && board.recent.isEmpty { emptyState("sessions") }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable { try? await model.client?.refreshIndex() }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openNew(project: id) } label: { Image(systemName: "plus") }
                    .disabled(!pcOnline)
                    .accessibilityLabel("New session in this project")
            }
        }
        .background(BrandBackdrop())
        .onDisappear { search = "" }
    }

    private func waitingSection(_ sessions: [FleetSession]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Waiting for you \u{00B7} \(sessions.count)").sectionLabel(Theme.text)
            ForEach(sessions) { s in
                NavigationLink(value: s.id) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            AgentBadge(provider: s.provider)
                            Text(s.title).font(.headline).foregroundStyle(Theme.text).lineLimit(2)
                            Spacer(minLength: 8)
                            Text("\(s.projectName) · \(ProviderName.display(s.provider))").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Text("Asks for an answer or approval. Open to read the request.").font(.subheadline).foregroundStyle(Theme.textSoft)
                    }
                    .card(fill: Theme.amberSurface, stroke: Theme.amberBorder)
                }
                .buttonStyle(.plain)
                .contextMenu { sessionMenu(s) }
            }
        }
    }

    private func workingSection(_ sessions: [FleetSession]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Working \u{00B7} \(sessions.count)").sectionLabel()
            VStack(spacing: 0) {
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, s in
                    NavigationLink(value: s.id) { row(s, trailing: "Working", tint: Theme.green) }.buttonStyle(.plain)
                        .contextMenu { sessionMenu(s) }
                    if index < sessions.count - 1 { Divider().overlay(Theme.border) }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
        }
    }

    private func recentSection(_ sessions: [FleetSession]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent").sectionLabel()
            VStack(spacing: 0) {
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, s in
                    NavigationLink(value: s.id) {
                        row(s, trailing: RelativeAge.english(from: s.lastActivity), tint: Theme.muted)
                    }.buttonStyle(.plain)
                    .contextMenu { sessionMenu(s) }
                    if index < sessions.count - 1 { Divider().overlay(Theme.border) }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
        }
    }

    private func row(_ s: FleetSession, trailing: String, tint: Color) -> some View {
        HStack(alignment: .center, spacing: 10) {
            AgentBadge(provider: s.provider)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.body).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(s.projectName) · \(ProviderName.display(s.provider))").font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            StatusDot(dot: s.dot)
            Text(trailing).font(.footnote).foregroundStyle(tint)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func emptyState(_ what: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No \(what) yet").font(.headline).foregroundStyle(Theme.text)
            Text(pcOnline ? "Start a session with the + button." : "When the PC is online, it shows up here.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .card()
    }

    @ViewBuilder private var archivedLink: some View {
        let count = model.snapshot.sessions.filter(\.isArchived).count
        if count > 0 {
            NavigationLink(value: "screen:archived") {
                HStack(spacing: 10) {
                    Image(systemName: "archivebox").foregroundStyle(Theme.muted)
                    Text("Archived · \(count)").font(.subheadline).foregroundStyle(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    /// Voice button: open the session that is waiting for you (else the latest)
    /// straight into the hands-free conversation; with no session, voice commands.
    private func talk() {
        let board = model.board()
        if let s = board.waiting.first ?? board.working.first ?? board.recent.first {
            path.append("talk:" + s.id)
        } else {
            showVoice = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Search", text: $search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .foregroundStyle(Theme.text)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Theme.elevated, in: Capsule())
    }

    /// All sessions of the chosen project, nested and grouped by day like the PC.
    private func treeSections(project: String?) -> [SessionTree.Section] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let all = model.visibleSessions.filter { project == nil || $0.projectId == project }
        let match: (FleetSession) -> Bool = {
            q.isEmpty || $0.title.lowercased().contains(q) || $0.projectName.lowercased().contains(q)
                || ProviderName.display($0.provider).lowercased().contains(q)
        }
        // Searching shows matches flat; otherwise the PC's hierarchy.
        if !q.isEmpty {
            return SessionTree.build(all.filter(match).map { var s = $0; s.parentId = nil; return s })
        }
        return SessionTree.build(all, collapsed: collapsed)
    }

    private func treeSection(_ section: SessionTree.Section) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title).sectionLabel()
            VStack(spacing: 0) {
                ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, r in
                    treeRow(r)
                    if index < section.rows.count - 1 { Divider().overlay(Theme.border).padding(.leading, 14 + CGFloat(r.depth) * 22) }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
        }
    }

    private func treeRow(_ r: SessionTree.Row) -> some View {
        let s = r.session
        return HStack(spacing: 6) {
            if r.childCount > 0 {
                Button {
                    if collapsed.contains(s.id) { collapsed.remove(s.id) } else { collapsed.insert(s.id) }
                } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(collapsed.contains(s.id) ? 0 : 90))
                        .frame(width: 22, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed.contains(s.id) ? "Mostrar \(r.childCount) sub-agentes" : "Esconder sub-agentes")
            } else {
                Color.clear.frame(width: 22)
            }
            NavigationLink(value: s.id) {
                HStack(spacing: 10) {
                    AgentBadge(provider: s.provider)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(r.depth == 0 ? .body : .subheadline).foregroundStyle(Theme.text).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(s.isExecuting ? "Working" : RelativeAge.english(from: s.lastActivity))
                                .font(.caption).foregroundStyle(s.isExecuting ? Theme.green : Theme.muted)
                            if let role = r.role { tag(role, dot: nil) }
                            if let phase = r.phase { tag(phase, dot: Theme.phaseDot(phase)) }
                        }
                    }
                    Spacer(minLength: 6)
                    StatusDot(dot: s.dot)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { sessionMenu(s) }
        }
        .padding(.leading, 6 + CGFloat(r.depth) * 22)
        .padding(.trailing, 14).padding(.vertical, 4)
    }

    /// Grey label with an optional coloured dot (phase colours stay readable but quiet).
    private func tag(_ text: String, dot: Color?) -> some View {
        HStack(spacing: 4) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).font(.caption2.weight(.medium)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 7).padding(.vertical, 2)
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }

    /// Keep only sessions whose title, project or agent match the search.
    private func filtered(_ board: FleetBoard) -> FleetBoard {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return board }
        let match: (FleetSession) -> Bool = {
            $0.title.lowercased().contains(q) || $0.projectName.lowercased().contains(q)
                || ProviderName.display($0.provider).lowercased().contains(q)
        }
        return FleetBoard(waiting: board.waiting.filter(match), working: board.working.filter(match),
                          recent: board.recent.filter(match), projects: board.projects)
    }

    /// Long-press on a session: archive it on the PC.
    @ViewBuilder private func sessionMenu(_ s: FleetSession) -> some View {
        if pcOnline {
            Button { openNew(project: s.projectId) } label: { Label("New session in this project", systemImage: "plus.bubble") }
            Button { openNew(project: s.projectId, manager: true) } label: { Label("New manager session", systemImage: "person.3") }
            Button { openNew(parent: s) } label: { Label("New sub-agent of this session", systemImage: "arrow.turn.down.right") }
            Divider()
        }
        Button(role: .destructive) {
            guard let client = model.client else { return }
            let target = s.hostDeviceId ?? model.desktopId(forEncryptedProjectId: s.encryptedProjectId)
            Task { try? await client.archive(sessionId: s.id, targetDeviceId: target); Prefs.tap() }
        } label: {
            Label("Archive session", systemImage: "archivebox")
        }
        .disabled(!pcOnline)
    }

    private func openNew(project: String? = nil, parent: FleetSession? = nil, manager: Bool = false) {
        newPreset = (project, parent, manager)
        showNew = true
    }

    /// "Needs you": what is asked, and Allow when it is a single plain permission.
    @ViewBuilder private func waitingCards(_ sessions: [FleetSession], showTitle: Bool, showProject: Bool) -> some View {
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if showTitle { Text("Needs you").sectionLabel(Theme.text) }
                ForEach(sessions) { s in
                    let req = model.pendingRequests[s.id]
                    NavigationLink(value: s.id) {
                        WaitingCard(session: s, request: req?.text,
                                    onAllow: req?.canAllow == true ? { Task { await model.allowFromHome(s) } } : nil)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { sessionMenu(s) }
                }
            }
            .task(id: sessions.map(\.id).joined()) { await model.loadPendingRequests(sessions) }
        }
    }
}

/// Alert to give a PC a name on this iPhone.
private extension View {
    func renameAlert(_ renaming: Binding<PCChoice?>, text: Binding<String>, model: AppModel) -> some View {
        alert("Name this PC", isPresented: Binding(get: { renaming.wrappedValue != nil }, set: { if !$0 { renaming.wrappedValue = nil } })) {
            TextField("e.g. Office", text: text)
            Button("Save") {
                if let r = renaming.wrappedValue { model.pcNicknames[r.id] = text.wrappedValue.trimmingCharacters(in: .whitespaces) }
                renaming.wrappedValue = nil
            }
            Button("Cancel", role: .cancel) { renaming.wrappedValue = nil }
        } message: { Text("Only on this iPhone. To rename it in AXYOM itself, use the desktop settings.") }
    }
}

/// Same colours as the desktop sidebar: yellow needs you, green working, blue done and unread.
struct StatusDot: View {
    let dot: FleetSession.Dot?
    var body: some View {
        if let dot {
            let (c, label): (Color, String) = switch dot {
                case .needsYou: (Theme.phase, "Needs you")
                case .working: (Theme.green, "Working")
                case .done: (Theme.blue, "Finished, unread")
            }
            Circle().fill(c).frame(width: 9, height: 9).accessibilityLabel(label)
        }
    }
}
