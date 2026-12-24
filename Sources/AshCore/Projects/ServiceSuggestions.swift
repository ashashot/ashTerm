import Foundation

/// Services a project most likely needs, read from its manifests. Only suggestions: nothing is
/// added or started without the user.
public enum ServiceSuggestions {
    /// Looks at the project folder, the folders in it, and each folder in `services`, `apps` and `packages`.
    public static func find(in project: String) -> [ProjectService] {
        let root = URL(fileURLWithPath: project)
        var folders = [""]
        for name in subfolders(root) {
            folders.append(name)
            if ["services", "apps", "packages"].contains(name) {
                folders += subfolders(root.appendingPathComponent(name)).map { name + "/" + $0 }
            }
        }
        var result: [ProjectService] = []
        for folder in folders {
            let url = root.appendingPathComponent(folder)
            let base = folder.isEmpty ? root.lastPathComponent : url.lastPathComponent
            for (name, command, port) in candidates(in: url, root: root, base: base) {
                result.append(ProjectService(id: "suggested:\(folder):\(command)", name: name, command: command, folder: folder, port: port))
            }
        }
        return result
    }

    /// Suggestions that are not among the project's services yet.
    public static func missing(from services: [ProjectService], in project: String) -> [ProjectService] {
        find(in: project).filter { found in
            !services.contains { $0.command == found.command && $0.folder == found.folder }
        }
    }

    private typealias Candidate = (name: String, command: String, port: Int?)

    private static func candidates(in folder: URL, root: URL, base: String) -> [Candidate] {
        func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) }
        var result: [Candidate] = []
        if ["compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml"].contains(where: has) {
            result.append(("Docker Compose", "docker compose up", nil))
        }
        // A Procfile already lists everything the folder runs.
        let processes = procfile(folder.appendingPathComponent("Procfile.dev")) ?? procfile(folder.appendingPathComponent("Procfile"))
        if let processes { return result + processes }
        if let script = packageScript(folder.appendingPathComponent("package.json")) {
            result.append((base, "\(packageManager(folder, root: root)) run \(script.name)", port(in: script.body)))
        }
        if has("manage.py") {
            let python = [".venv", "venv"].first { has($0 + "/bin/python") }.map { $0 + "/bin/python" } ?? "python3"
            result.append((base, "\(python) manage.py runserver", 8000))
        }
        if has("artisan") { result.append((base, "php artisan serve", 8000)) }
        if has("bin/rails") { result.append((base, "bin/rails server", 3000)) }
        return result
    }

    private static func subfolders(_ url: URL) -> [String] {
        let skipped: Set<String> = ["node_modules", "build", "dist", "vendor", "venv", "Pods", "DerivedData"]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        // A symbolic link is not a directory here, so nothing outside the project is read.
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map(\.lastPathComponent).filter { !skipped.contains($0) }.sorted()
    }

    private static func packageScript(_ url: URL) -> (name: String, body: String)? {
        struct Package: Decodable { let scripts: [String: String]? }
        guard let data = try? Data(contentsOf: url),
              let scripts = (try? JSONDecoder().decode(Package.self, from: data))?.scripts else { return nil }
        // Only these names end up in a command, never one made up by the manifest.
        return ["dev", "start", "serve"].lazy.compactMap { name in scripts[name].map { (name, $0) } }.first
    }

    private static func packageManager(_ folder: URL, root: URL) -> String {
        for place in [folder, root] {
            for (file, manager) in [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"),
                                    ("bun.lockb", "bun"), ("package-lock.json", "npm")]
            where FileManager.default.fileExists(atPath: place.appendingPathComponent(file).path) {
                return manager
            }
        }
        return "npm"
    }

    private static func procfile(_ url: URL) -> [Candidate]? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).compactMap { line -> Candidate? in
            guard let match = line.wholeMatch(of: /\s*([A-Za-z0-9_-]+):\s*(\S.*)/) else { return nil }
            let command = String(match.2)
            return (String(match.1), command, port(in: command))
        }
        return lines.isEmpty ? nil : lines
    }

    /// `--port 3000`, `--port=3000`, `-p 3000` or `PORT=3000` in a command.
    static func port(in command: String) -> Int? {
        guard let match = command.firstMatch(of: /(?:^|\s)(?:--port[= ]|-p[= ]?|PORT=)\s*(\d{2,5})(?:\s|$)/),
              let port = Int(match.1), (1...65535).contains(port) else { return nil }
        return port
    }
}
