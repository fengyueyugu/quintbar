import AppKit

/// The system menu host is still needed to determine which slots are covered.
/// Decide which apps belong in the list by owner, never by a localized label.
enum MenuBarApplicationFilter {
    static func accepts(bundleID: String?, bundlePath: String?, executablePath: String?) -> Bool {
        if isSystemIdentifier(bundleID) { return false }
        let paths = [bundlePath, executablePath].compactMap { $0?.lowercased() }
        guard !paths.isEmpty else { return false }
        for path in paths {
            if path.hasPrefix("/system/") && !path.hasPrefix("/system/volumes/data/") { return false }
            if path.hasPrefix("/library/apple/") || path.hasPrefix("/usr/libexec/") { return false }
        }
        return paths.contains { $0.hasSuffix(".app") || $0.contains(".app/") }
    }

    static func accepts(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier != getpid() && !app.isTerminated &&
            accepts(bundleID: app.bundleIdentifier, bundlePath: app.bundleURL?.path,
                    executablePath: app.executableURL?.path)
    }

    static func isSystemIdentifier(_ identifier: String?) -> Bool {
        identifier?.lowercased().hasPrefix("com.apple.") == true
    }
}
