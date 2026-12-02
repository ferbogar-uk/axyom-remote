import Foundation

/// One-line summaries of what the agent did with its tools, in Portuguese,
/// for the collapsed "passos" rows of the chat (like Claude's "Ran a command").
public enum Steps {
    /// One step: what a person reads, and the raw command/path behind it.
    public struct Step: Equatable, Sendable {
        public let text: String
        public let detail: String?
        public let diff: FileDiff?
        public init(_ text: String, detail: String? = nil, diff: FileDiff? = nil) { self.text = text; self.detail = detail; self.diff = diff }
    }

    public static func describe(_ v: JSONValue) -> [String] { detailed(v).map(\.text) }

    public static func detailed(_ v: JSONValue) -> [Step] {
        var out: [Step] = []
        // Codex exec / Cursor: item.completed with a command or file change.
        if v["type"]?.string == "item.completed", let s = item(v["item"]) { return [s] }
        // Codex app-server envelope.
        if v["method"]?.string == "item/completed", let s = item(v["params"]?["item"]) { return [s] }
        walk(v, depth: 0, into: &out)
        return out
    }

    static func item(_ item: JSONValue?) -> Step? {
        guard let item, let kind = item["type"]?.string?.lowercased() else { return nil }
        if kind.contains("command") {
            let cmd = item["command"]?.string ?? ""
            return Step(command(cmd, description: nil), detail: cmd.isEmpty ? nil : cmd)
        }
        if kind.contains("filechange") || kind.contains("file_change") {
            var paths: [String] = []
            if case .array(let changes)? = item["changes"] { paths = changes.compactMap { $0["path"]?.string } }
            var diff: FileDiff?
            if case .array(let changes)? = item["changes"], changes.count == 1,
               let p = changes[0]["path"]?.string, let d = changes[0]["diff"]?.string ?? changes[0]["unified_diff"]?.string {
                diff = FileDiff.unified(path: p, d)
            }
            let base = paths.isEmpty ? "Edited files" : "Edited " + paths.map(file).joined(separator: ", ")
            return Step(diff.map { $0.counts.isEmpty ? base : base + " · " + $0.counts } ?? base,
                        detail: paths.isEmpty ? nil : paths.joined(separator: "\n"), diff: diff)
        }
        if kind.contains("web_search") || kind.contains("websearch") {
            return Step("Searched the web: " + short(item["query"]?.string ?? ""))
        }
        return nil
    }

    private static func walk(_ v: JSONValue, depth: Int, into out: inout [Step]) {
        guard depth < 6 else { return }
        switch v {
        case .object(let o):
            if let t = o["type"]?.string, ["tool_use", "tool_call", "nimbalyst_tool_use"].contains(t),
               let name = o["name"]?.string ?? o["toolName"]?.string {
                out.append(toolStep(name, o["input"] ?? o["args"] ?? o["arguments"]))
                return
            }
            for x in o.values { walk(x, depth: depth + 1, into: &out) }
        case .array(let a):
            for x in a { walk(x, depth: depth + 1, into: &out) }
        default: break
        }
    }

    public static func tool(_ name: String, _ input: JSONValue?) -> String { toolStep(name, input).text }

    static func toolStep(_ name: String, _ input: JSONValue?) -> Step {
        let n = name.lowercased()
        let path = input?["file_path"]?.string ?? input?["path"]?.string ?? input?["notebook_path"]?.string
        if n.contains("bash") || n.contains("shell") || n.contains("command") || n.contains("terminal") || n.contains("start_process") {
            let cmd = input?["command"]?.string ?? input?["cmd"]?.string ?? ""
            return Step(command(cmd, description: input?["description"]?.string), detail: cmd.isEmpty ? nil : cmd)
        }
        if n.contains("websearch") || n.contains("web_search") { return Step("Searched the web: " + short(input?["query"]?.string ?? "")) }
        if n.contains("webfetch") || n.contains("fetch") || n.contains("navigate") {
            let url = input?["url"]?.string ?? ""
            return Step("Opened " + (URL(string: url)?.host ?? "a page"), detail: url.isEmpty ? nil : url)
        }
        if n.contains("screenshot") { return Step("Took a screenshot") }
        if n.contains("list_directory") || n.contains("list_dir") || n == "ls" {
            return Step("Looked at folder " + (path.map(file) ?? ""), detail: path)
        }
        if let diff = editDiff(n, input, path) {
            let verb = diff.removed == 0 && (n.contains("write") || n.contains("create")) ? "Created " : "Edited "
            let text = verb + file(diff.path) + (diff.counts.isEmpty ? "" : " · " + diff.counts)
            return Step(text, detail: path, diff: diff)
        }
        return Step(toolText(n, name, input, path), detail: path)
    }

    /// Claude Edit (old_string/new_string), MultiEdit (edits[]), Write (content),
    /// Desktop Commander edit_block (old_string/new_string) and write_file (content).
    static func editDiff(_ n: String, _ input: JSONValue?, _ path: String?) -> FileDiff? {
        guard let input, let path, n.contains("edit") || n.contains("write") || n.contains("create") else { return nil }
        if let old = input["old_string"]?.string, let new = input["new_string"]?.string {
            return FileDiff.edit(path: path, old: old, new: new)
        }
        if case .array(let edits)? = input["edits"] {
            let parts = edits.compactMap { e -> FileDiff? in
                guard let old = e["old_string"]?.string, let new = e["new_string"]?.string else { return nil }
                return FileDiff.edit(path: path, old: old, new: new)
            }
            return parts.isEmpty ? nil : FileDiff.merge(path: path, parts)
        }
        if let content = input["content"]?.string { return FileDiff.created(path: path, content: content) }
        return nil
    }

    private static func toolText(_ n: String, _ name: String, _ input: JSONValue?, _ path: String?) -> String {
        if n == "read" || n.contains("read_file") || n.contains("read_multiple") || n.hasSuffix("read") { return "Read " + (path.map(file) ?? "files") }
        if n.contains("edit") || n.contains("write") || n.contains("patch") { return "Edited " + (path.map(file) ?? "a file") }
        if n.contains("grep") || n.contains("glob") || n.contains("search_files") {
            return "Searched the code: " + short(input?["pattern"]?.string ?? input?["query"]?.string ?? "")
        }
        if n == "task" || n.contains("agent") { return "Delegated: " + short(input?["description"]?.string ?? "a task") }
        if n.contains("todo") { return "Updated the task list" }
        if n.hasPrefix("mcp__") || n.contains("plugin") {
            // mcp__server__tool_name → "Used tool name (server)"; plugin ids are never shown.
            let last = name.components(separatedBy: "__").last ?? name
            let toolName = last.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            return "Used " + toolName
        }
        return "Used " + name
    }

    /// A shell command in plain English. The exact command stays in `detail`.
    public static func command(_ raw: String, description: String?) -> String {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // The last meaningful command of a chain (`cd x && git status`) says what it was for.
        let parts = cmd.components(separatedBy: CharacterSet(charactersIn: "&;|\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("cd ") && !$0.lowercased().hasPrefix("set ") }
        let lower = parts.joined(separator: " ").lowercased()
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0) } }
        let rules: [(Bool, String)] = [
            (has("test", "vitest", "jest", "pytest", "xctest", "swift test"), "Ran the tests"),
            (has("build", "tsc ", "compile", "xcodebuild"), "Built the project"),
            (has("git commit"), "Made a commit"),
            (has("git push"), "Pushed to GitHub"),
            (has("git pull", "git fetch", "git clone"), "Pulled from GitHub"),
            (has("git diff"), "Looked at the changes"),
            (has("git log"), "Looked at the git history"),
            (has("git status", "git branch"), "Looked at the git status"),
            (has("gh run", "gh pr", "gh api"), "Checked GitHub"),
            (has("install", "npm i ", "pnpm add", "pip "), "Installed dependencies"),
            (has("logs", ".log", "get-winevent", "journalctl"), "Looked at the logs"),
            (has("grep ", "rg ", "select-string", "findstr", "start_search"), "Searched the code"),
            (has("cat ", "head ", "tail ", "get-content", "type ", "sed -n", "less "), "Read files"),
            (lower.hasPrefix("ls") || has(" ls ", "dir ", "get-childitem", "find ", "tree"), "Looked at folders and files"),
            (has("curl ", "wget ", "invoke-webrequest"), "Fetched a web page"),
            (has("mkdir", "new-item"), "Created folders"),
            (has("rm ", "del ", "remove-item"), "Deleted files"),
            (has("cp ", "mv ", "copy-item", "move-item"), "Moved or copied files"),
        ]
        if let hit = rules.first(where: { $0.0 }) { return hit.1 }
        if let d = description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty { return short(d) }
        return cmd.isEmpty ? "Ran a command" : "Ran a command"
    }

    static func file(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
    }

    static func short(_ s: String) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? s
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 70 ? String(trimmed.prefix(70)) + "…" : trimmed
    }
}
