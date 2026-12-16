import Foundation

/// A Finder-launched app has no interactive shell configuration. Inspect known
/// install directories only. Never start a shell or run a version manager.
struct CLIPaths {
    let directories: [String]

    init(home: URL) {
        let direct = [".local/bin", ".npm-global/bin", ".volta/bin", ".bun/bin",
                      "Library/pnpm", ".local/share/pnpm"]
        var paths = direct.map { home.appendingPathComponent($0).path }

        for base in [".nvm", ".config/nvm"] {
            let root = home.appendingPathComponent(base)
            let versions = root.appendingPathComponent("versions/node")
            paths += Self.bins(in: versions, preferred: Self.nvmDefault(root))
        }
        for base in [".local/share/fnm", "Library/Application Support/fnm", ".fnm"] {
            paths += Self.bins(in: home.appendingPathComponent(base + "/node-versions"), suffix: "installation/bin")
        }
        for base in [".local/share/mise/installs/node", ".asdf/installs/nodejs"] {
            paths += Self.bins(in: home.appendingPathComponent(base))
        }
        directories = paths.filter { !$0.contains(":") }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }

    private static func version(_ value: String) -> String? {
        let digits = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 >= "0" && $0 <= "9" } }) else { return nil }
        return digits
    }

    private static func nvmDefault(_ root: URL) -> String? {
        let file = root.appendingPathComponent("alias/default")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, size <= 128,
              let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        // A numeric alias is a preference among installed versions, never a path to open.
        return version(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func bins(in root: URL, preferred: String? = nil, suffix: String = "bin") -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        let choices = entries.compactMap { name -> (version: String, preferred: Bool, path: String)? in
            guard let value = version(name) else { return nil }
            let matches = preferred.map { value == $0 || value.hasPrefix($0 + ".") } ?? false
            let path = root.appendingPathComponent(name).appendingPathComponent(suffix).path
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &folder), folder.boolValue else { return nil }
            return (value, matches, path)
        }
        return choices.sorted { lhs, rhs in
            if lhs.preferred != rhs.preferred { return lhs.preferred }
            let order = lhs.version.compare(rhs.version, options: .numeric)
            return order == .orderedSame ? lhs.path < rhs.path : order == .orderedDescending
        }.map(\.path)
    }

    func executable(for provider: Provider) -> URL? {
        let name = provider == .gemini ? "agy" : provider.rawValue.lowercased()
        for dir in directories {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            var folder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue,
               FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    func path(for binary: URL) -> String {
        // An npm launcher with an env shebang needs the Node that owns it, even
        // when a different installed version sorts first.
        let parent = binary.deletingLastPathComponent().path
        guard directories.contains(parent) else { return directories.joined(separator: ":") }
        return ([parent] + directories.filter { $0 != parent }).joined(separator: ":")
    }
}
