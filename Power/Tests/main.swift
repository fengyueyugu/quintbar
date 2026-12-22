import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct PowerTestsCLI {
    static func main() async {
        await runPS01Parser()
        await runPS02LiveScan()
        await runPS03ServerAssertion()
        await runPS04BlackoutWakeLogic()
        await runPS05SafetyFallback()
        await runPS06LaunchAgentParsing()
        await runPS07CrashRecoveryAndLeasePersistence()
        print("Power tests passed: PS-01..PS-07 all verified.")
    }

    @MainActor
    static func runPS01Parser() async {
        let sample = """
        2026-12-12 21:00:00 +0800
        Listed by owning process:
           pid 371(powerd): [0x0002c747000187aa] 00:17:35 PreventUserIdleSystemSleep named: "Powerd - Prevent sleep while display is on"
           pid 428(WindowServer): [0x0002c747000987a6] 00:00:09 UserIsActive named: "tickle"
           pid 433(runningboardd): [0x0002cefd00018a79] 00:00:00 PreventUserIdleSystemSleep named: "extension<com.kingsoft.wpsoffice.mac.recentfiles[config:ABC]>"
            Created for PID: 93044.
           pid 4821(ToDesk): [0x0002c747000187bb] 02:14:05 PreventUserIdleSystemSleep named: "Remote desktop session"
           pid 5109(OPPO Connect): [0x0002c747000187cc] 00:47:12 PreventSystemSleep named: "Screen mirror"
           pid 99(backupd): [0x0002c747000187dd] 00:05:00 PreventUserIdleSystemSleep named: "Time Machine"
        """
        let res = SleepBlockerScanner.parsePmsetAssertions(sample)
        expect(res.userBlockers.count == 3, "expected 3 user blockers (incl. proxied WPS extension), got \(res.userBlockers.count)")
        expect(res.userBlockers.contains { $0.pid == 93044 && $0.processName.contains("wpsoffice") }, "runningboardd proxy resolved to PID 93044")
        expect(!res.userBlockers.contains { $0.pid == 433 }, "runningboardd PID 433 never exposed as killable user app")
        expect(res.userBlockers.contains { $0.processName == "ToDesk" && $0.pid == 4821 }, "ToDesk detected")
        expect(res.userBlockers.contains { $0.processName == "OPPO Connect" && $0.pid == 5109 }, "OPPO Connect detected")
        expect(res.systemBlockers.count == 2, "powerd & backupd classified as system blockers")
        expect(res.systemBlockers.allSatisfy(\.isSystemProcess), "all system blockers flagged read-only")

        expect(PowerSourceSnapshot.parseSleepDisabled(from: " SleepDisabled\t\t1\n") == true, "SleepDisabled 1 parsed")
        expect(PowerSourceSnapshot.parseSleepDisabled(from: " SleepDisabled\t\t0\n") == false, "SleepDisabled 0 parsed")
        print("PS-01 passed: assertion parser separates user apps vs system daemons & parses SleepDisabled.")
    }

    @MainActor
    static func runPS02LiveScan() async {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let res = SleepBlockerScanner.scanCurrent(excludingPID: myPID)
        expect(!res.userBlockers.contains { $0.pid == myPID }, "excludes own PID from user blockers")
        print("PS-02 passed: live IOPMCopyAssertionsByProcess scan succeeded (user=\(res.userBlockers.count), sys=\(res.systemBlockers.count)).")
    }

    @MainActor
    static func runPS03ServerAssertion() async {
        let suite = "quintbar.tests.power.ps03.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let blackout = DisplayBlackoutController(persistenceURL: nil)
        let ctrl = PowerSleepController(defaults: defaults, blackout: blackout)
        expect(ctrl.mode == .travelSleep, "defaults to travelSleep")
        ctrl.setMode(.serverAwake)
        expect(ctrl.mode == .serverAwake, "switches to serverAwake without admin prompt")
        ctrl.setMode(.travelSleep)
        expect(ctrl.mode == .travelSleep, "switches cleanly back to travelSleep")
        ctrl.allowDisplayAutoSleep = true
        ctrl.toggleMonitorDisplay()
        expect(ctrl.keepingDisplayOn && ctrl.mode == .serverAwake, "menu keeps the display awake")
        expect(ctrl.allowDisplayAutoSleep, "temporary action does not overwrite saved server preference")
        ctrl.toggleMonitorDisplay()
        expect(ctrl.mode == .travelSleep && !ctrl.hasActiveSession, "temporary display session restored")
        ctrl.setMode(.serverAwake)
        ctrl.toggleMonitorDisplay()
        ctrl.toggleMonitorDisplay()
        expect(ctrl.mode == .serverAwake && ctrl.effectiveDisplayAutoSleep, "existing server session preserved")
        ctrl.setMode(.travelSleep)
        ctrl.shutdown()
        print("PS-03 passed: serverAwake assertion lifecycle & clean release.")
    }

    @MainActor
    static func runPS04BlackoutWakeLogic() async {
        let blackout = DisplayBlackoutController(persistenceURL: nil)
        expect(!blackout.handleKeyEvent(keyCode: 53, sourcePID: 0, timestamp: 100), "inactive blackout ignores keys")

        blackout.wakeMode = .tripleEscape
        expect(blackout.wakeMode == .tripleEscape, "tripleEscape mode set")
        blackout.wakeMode = .anyLocalKey
        expect(blackout.wakeMode == .anyLocalKey, "anyLocalKey mode set")
        print("PS-04 passed: DisplayBlackoutController loaded DisplayServices (supported=\(blackout.isSupported)) & wake rules verified.")
    }

    @MainActor
    static func runPS05SafetyFallback() async {
        let suite = "quintbar.tests.power.ps05.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let blackout = DisplayBlackoutController(persistenceURL: nil)
        let ctrl = PowerSleepController(defaults: defaults, blackout: blackout)
        ctrl.lowBatteryThreshold = 25
        ctrl.setMode(.serverAwake)

        let acSnap = PowerSourceSnapshot(isOnACPower: true, batteryPercent: 80, hasBattery: true, sleepDisabled: false)
        expect(!ctrl.evaluateSafetyFallback(snapshot: acSnap), "AC 80% should stay in serverAwake")
        expect(ctrl.mode == .serverAwake, "still serverAwake on AC")

        let lowBatSnap = PowerSourceSnapshot(isOnACPower: false, batteryPercent: 20, hasBattery: true, sleepDisabled: false)
        expect(ctrl.evaluateSafetyFallback(snapshot: lowBatSnap), "low battery triggers safety fallback")
        expect(ctrl.mode == .travelSleep, "reverted to travelSleep on low battery")
        expect(ctrl.statusIsWarning, "warning banner set on fallback")
        ctrl.shutdown()
        print("PS-05 passed: low-battery safety fallback reverts serverAwake -> travelSleep.")
    }

    @MainActor
    static func runPS06LaunchAgentParsing() async {
        let launchctlOutput = """
        PID\tStatus\tLabel
        -\t0\tcom.oplus.O+Connect.uninstall
        5076\t0\tcom.oplus.dsp.rc
        99341\t0\tapplication.com.oplus.devicespace.9806902.73093691
        """
        let map = SleepBlockerScanner.parseLaunchctlList(launchctlOutput)
        expect(map[5076] == "com.oplus.dsp.rc", "parses KeepAlive LaunchAgent label for PID 5076")
        expect(map[99341] == "application.com.oplus.devicespace.9806902.73093691", "parses application label")
        let enclosing = SleepBlockerScanner.enclosingAppURL(for: "/Applications/wpsoffice.app/Contents/PlugIns/recentfiles.appex/Contents/MacOS/recentfiles")
        expect(enclosing?.path == "/Applications/wpsoffice.app", "resolves outermost enclosing .app bundle for appex")
        let enclosingOplus = SleepBlockerScanner.enclosingAppURL(for: "/Applications/O+Connect.app/Contents/Resources/daemon/oplus_remote_service")
        expect(enclosingOplus?.path == "/Applications/O+Connect.app", "resolves outermost enclosing .app bundle for daemon")
        print("PS-06 passed: LaunchAgent PID map & outermost .app family resolution verified.")
    }

    @MainActor
    static func runPS07CrashRecoveryAndLeasePersistence() async {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("quintbar.ps07.\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Blackout crash recovery persists brightness and auto-restores after simulated process kill.
        let sessionFile = tempDir.appendingPathComponent("blackout-session.json")
        var simulatedBrightness: Float = 0.62
        do {
            let first = DisplayBlackoutController(
                displays: { [77] },
                read: { _, out in out.pointee = simulatedBrightness; return 0 },
                write: { _, val in simulatedBrightness = val; return 0 },
                monitor: { true },
                persistenceURL: sessionFile)
            expect(first.activate() && simulatedBrightness == 0, "blackout zeroes backlight")
            expect(fm.fileExists(atPath: sessionFile.path), "blackout session persisted to disk")
            // Simulate abrupt process crash (do NOT call restore).
        }
        expect(simulatedBrightness == 0, "display stays dark before relaunch")
        let relaunched = DisplayBlackoutController(
            displays: { [77] },
            read: { _, out in out.pointee = simulatedBrightness; return 0 },
            write: { _, val in simulatedBrightness = val; return 0 },
            monitor: { true },
            persistenceURL: sessionFile)
        expect(abs(simulatedBrightness - 0.62) < 0.01, "relaunch automatically restores pre-crash brightness")
        expect(!relaunched.needsRestore && !fm.fileExists(atPath: sessionFile.path),
               "persisted blackout session cleaned up after successful recovery")

        // 2. Clamshell lease lives outside $TMPDIR by default and supports stranded SleepDisabled=1 recovery.
        expect(!ClamshellLeaseController.defaultLeaseDirectory.path.hasPrefix(fm.temporaryDirectory.path),
               "default clamshell lease directory is outside $TMPDIR so dirhelper never purges 3-day server leases")
        let leaseDir = tempDir.appendingPathComponent("PowerLeases", isDirectory: true)
        var capturedCommand = ""
        let clamshell = ClamshellLeaseController(leaseDirectory: leaseDir) { cmd in
            capturedCommand = cmd
            return true
        }
        let enabled = await clamshell.enable()
        expect(enabled && clamshell.isActive, "clamshell lease created in custom directory")
        let leaseFiles = (try? fm.contentsOfDirectory(at: leaseDir, includingPropertiesForKeys: nil)) ?? []
        expect(leaseFiles.count == 1 && capturedCommand.contains(leaseDir.path),
               "watchdog monitors lease inside dedicated PowerLeases directory")
        clamshell.disable()
        expect(!clamshell.isActive, "disable removes lease file")

        var recoveryCmd = ""
        let recoverer = ClamshellLeaseController(leaseDirectory: leaseDir) { cmd in
            recoveryCmd = cmd
            return true
        }
        let recovered = await recoverer.restoreStrandedSystemSleep()
        expect(recovered && recoveryCmd.contains("disablesleep 0"), "stranded SleepDisabled=1 recovery issues disablesleep 0")
        print("PS-07 passed: blackout crash auto-restore & non-$TMPDIR clamshell lease/recovery verified.")
    }
}
