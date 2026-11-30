import SwiftUI
import WebKit
import AxyomRemoteCore

/// Loads the HTML pages of each project's `artifacts/` folder from the project room (request #17 (a)).
@MainActor
final class ArtifactsStore: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded([ArtifactPage])
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]
    private var inFlight: Set<String> = []

    func load(projects: [String], client: RemoteClient?, force: Bool = false) async {
        guard let client else { return }
        await withTaskGroup(of: Void.self) { group in
            for project in projects where force || states[project] == nil {
                guard inFlight.insert(project).inserted else { continue }
                if states[project] == nil { states[project] = .loading }
                group.addTask { [weak self] in
                    let result: State
                    do { result = .loaded(try await client.artifactPages(projectPath: project)) }
                    catch RemoteClient.ClientError.timeout { result = .failed("The server did not answer. Pull down to try again.") }
                    catch { result = .failed("Could not load: \(error.localizedDescription)") }
                    await MainActor.run {
                        self?.states[project] = result
                        self?.inFlight.remove(project)
                    }
                }
            }
        }
    }
}

/// The Artifacts tab: per project, the HTML pages in its `artifacts/` folder, newest first.
struct ArtifactsView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var store = ArtifactsStore()
    @State private var open: ArtifactPage?

    private var projects: [FleetBoard.Project] { model.board().projects }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Artifacts").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text).padding(.top, 8)
                    if projects.isEmpty {
                        Text("No projects yet. They appear when the PC has sessions.").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    ForEach(projects) { project in section(project) }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .refreshable { await store.load(projects: projects.map(\.id), client: model.client, force: true) }
            .task(id: projects.map(\.id)) { await store.load(projects: projects.map(\.id), client: model.client) }
            .toolbar(.hidden, for: .navigationBar)
            .background(BrandBackdrop())
            .fullScreenCover(item: $open) { page in ArtifactPageView(page: page) }
        }
    }

    @ViewBuilder private func section(_ project: FleetBoard.Project) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(project.name).sectionLabel()
            switch store.states[project.id] {
            case nil, .loading?:
                HStack(spacing: 10) { ProgressView(); Text("Loading").font(.subheadline).foregroundStyle(Theme.muted) }.card()
            case .failed(let message)?:
                Text(message).font(.subheadline).foregroundStyle(Theme.danger).card()
            case .loaded(let pages)?:
                if pages.isEmpty {
                    Text("No artifacts folder, or it is empty.").font(.subheadline).foregroundStyle(Theme.muted).card()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { i, page in
                            if i > 0 { Divider().overlay(Theme.border) }
                            Button { Prefs.tap(); open = page } label: { row(page) }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .steelSurface(fill: Theme.surface, stroke: Theme.border, radius: 18)
                }
            }
        }
    }

    private func row(_ page: ArtifactPage) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.richtext").foregroundStyle(Theme.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.name).font(.body).foregroundStyle(Theme.text).lineLimit(1)
                Text(Self.age(page.modifiedAt)).font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.muted)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    static func age(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.unitsStyle = .full
        return "Changed " + f.localizedString(for: date, relativeTo: Date())
    }
}

/// One page, full screen, with zoom and scroll. The page gets the dark appearance, so a page that
/// supports `prefers-color-scheme: dark` shows its dark version; one that does not stays as it is.
struct ArtifactPageView: View {
    let page: ArtifactPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ArtifactWebView(html: page.html)
                .ignoresSafeArea(edges: .bottom)
                .background(Theme.background)
                .navigationTitle(page.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

struct ArtifactWebView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Pages without a zoomable viewport get one, so pinch zoom always works.
        let script = """
        (function(){var m=document.querySelector('meta[name=viewport]');
        if(!m){m=document.createElement('meta');m.name='viewport';document.head.appendChild(m);}
        m.content='width=device-width, initial-scale=1, minimum-scale=0.5, maximum-scale=6, user-scalable=yes';})();
        """
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.overrideUserInterfaceStyle = .dark
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.minimumZoomScale = 0.5
        view.scrollView.maximumZoomScale = 6
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// Taps on links leave the app (Safari); the page itself never navigates away.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return decisionHandler(.allow) }
            if url.scheme == "http" || url.scheme == "https" { UIApplication.shared.open(url) }
            decisionHandler(.cancel)
        }
    }
}
