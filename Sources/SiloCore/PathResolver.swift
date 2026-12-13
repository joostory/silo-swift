import Foundation

public struct ResolvedTarget: Equatable, Sendable {
    public let directory: URL
    public let selectedFile: URL?

    public init(directory: URL, selectedFile: URL? = nil) {
        self.directory = directory
        self.selectedFile = selectedFile
    }
}

public enum PathResolver {
    public static func resolve(
        input: String?,
        relativeTo baseDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    ) -> ResolvedTarget? {
        let trimmed = (input ?? ".").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath = trimmed.isEmpty ? "." : trimmed
        let expanded = NSString(string: rawPath).expandingTildeInPath

        let candidateURL: URL
        if expanded.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: expanded).standardizedFileURL
        } else {
            candidateURL = baseDirectory
                .appendingPathComponent(expanded)
                .standardizedFileURL
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidateURL.path, isDirectory: &isDir) else {
            return nil
        }

        if isDir.boolValue {
            let dirURL = URL(fileURLWithPath: candidateURL.path, isDirectory: true).standardizedFileURL
            return ResolvedTarget(directory: dirURL, selectedFile: nil)
        } else {
            let parentURL = candidateURL.deletingLastPathComponent().standardizedFileURL
            return ResolvedTarget(directory: parentURL, selectedFile: candidateURL)
        }
    }

    public static func resolveCLIArguments(
        _ arguments: [String],
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> ResolvedTarget {
        // Skip argv[0] and any macOS launch flags like -NSDocumentRevisionsDebugMode or -psn_*
        let positional = arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let firstArg = positional.first,
           let target = resolve(input: firstArg, relativeTo: currentDirectory) {
            return target
        }
        // When launched as a macOS .app bundle (Finder/Spotlight/Dock), cwd is "/".
        // Default to the user's home directory (~) instead of "/".
        let stdCwd = currentDirectory.standardizedFileURL
        if stdCwd.path == "/" {
            return ResolvedTarget(directory: homeDirectory.standardizedFileURL, selectedFile: nil)
        }
        return ResolvedTarget(directory: stdCwd, selectedFile: nil)
    }

    public static func parentDirectory(of url: URL) -> URL? {
        let standardized = url.standardizedFileURL
        if standardized.path == "/" {
            return nil
        }
        let parent = standardized.deletingLastPathComponent().standardizedFileURL
        return parent == standardized ? nil : parent
    }
}
