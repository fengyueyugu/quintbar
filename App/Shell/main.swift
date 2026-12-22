import AppKit
import ApplicationServices
import Foundation

// libmalloc reads the host's Launch Services preference before main. Keep
// independent child tools and user-launched processes on their own defaults.
if let value = getenv("MallocSpaceEfficient"), strcmp(value, "1") == 0 {
    unsetenv("MallocSpaceEfficient")
}

// LaunchServices can start a read-only diagnostic instance of the signed app for release verification.
if CommandLine.arguments.dropFirst().elementsEqual(["--access-status"]) {
    let identity = PermissionIdentity.current()
    let report: [String: Any] = [
        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        "path": identity.path, "certificate": identity.certificateFingerprint, "buildHash": identity.shortHash,
        "accessibility": AXIsProcessTrusted(), "screenRecording": CGPreflightScreenCaptureAccess()
    ]
    if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
    }
    exit(0)
}

MainActor.assumeIsolated {
    let preflightTx = ConfigurationMigrationTransaction(adapters: ConfigurationAdapters())
    _ = preflightTx.recoverBeforeLaunch()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    let resumeInMenuBar = CommandLine.arguments.dropFirst().elementsEqual(["--resume-menu-bar"])
    app.setActivationPolicy(resumeInMenuBar ? .accessory : .regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
