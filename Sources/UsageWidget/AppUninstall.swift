import AppKit
import UsageCore

/// "Uninstall QuotaPilot…": shows what will be removed, runs the same cleanup as `quotapilot uninstall` in this process,
/// moves the app to the Trash (or, for a Homebrew install, tells the person to run `brew uninstall`), then quits.
enum AppUninstaller {
    static let brewCommand = "brew uninstall dwagwd/quotapilot/quotapilot"

    static func context(keepData: Bool) -> UninstallContext {
        var system = DefaultUninstallSystem()
        system.loginItemEnabledProvider = { LoginItem.isEnabled }
        system.loginItemRemover = { LoginItem.set(false) }
        let executable = Bundle.main.executablePath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        return UninstallContext(keepData: keepData, system: system, executablePath: executable)
    }

    static var isHomebrewInstall: Bool {
        let paths = [Bundle.main.executablePath, Bundle.main.bundlePath].compactMap { $0 }
        return paths.contains { Uninstaller.homebrewInstall(executable: URL(fileURLWithPath: $0).resolvingSymlinksInPath().path) || Uninstaller.homebrewInstall(executable: $0) }
    }

    /// `stop` halts the app's timers and background work so nothing writes its files again while they are removed.
    static func present(l: L10n, stop: () -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let brew = isHomebrewInstall
        let plan = Uninstaller.plan(context(keepData: false))
        var lines = [l.text("uninstallBody"), ""]
        if !brew { lines.append("• " + l.text("uninstallItemApp")) }
        if plan.contains(where: { $0.category == .agents }) { lines.append("• " + l.text("uninstallItemAgents")) }
        lines.append("• " + l.text("uninstallItemData"))
        if plan.contains(where: { $0.category == .autostart }) { lines.append("• " + l.text("uninstallItemLogin")) }
        if plan.contains(where: { $0.category == .links }) { lines.append("• " + l.text("uninstallItemLinks")) }
        if brew { lines += ["", l.text("uninstallBrewNote"), brewCommand] }
        let keep = NSButton(checkboxWithTitle: l.text("uninstallKeepData"), target: nil, action: nil)
        keep.sizeToFit()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = l.text("uninstallTitle")
        alert.informativeText = lines.joined(separator: "\n")
        alert.accessoryView = keep
        alert.addButton(withTitle: l.text(brew ? "uninstallBrewButton" : "uninstallButton")).hasDestructiveAction = true
        alert.addButton(withTitle: l.text("cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        stop()
        let context = context(keepData: keep.state == .on)
        _ = Uninstaller.run(Uninstaller.plan(context), context)
        // Work that was already running may have written a file again; a second pass takes care of it.
        Thread.sleep(forTimeInterval: 0.4)
        _ = Uninstaller.run(Uninstaller.plan(context), context)
        let remaining = Uninstaller.plan(context).filter { $0.kind != .note }
        if !remaining.isEmpty {
            let failure = NSAlert()
            failure.alertStyle = .warning
            failure.messageText = l.text("uninstallFailedTitle")
            failure.informativeText = String(format: l.text("uninstallFailedBody"), remaining.map { "• " + $0.title }.joined(separator: "\n"))
            failure.addButton(withTitle: l.text("done"))
            failure.runModal()
            // Timers and readers are already stopped, so the app cannot go on as it was.
            exit(0)
        }

        if brew {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(brewCommand, forType: .string)
            let done = NSAlert()
            done.messageText = l.text("uninstallBrewDoneTitle")
            done.informativeText = l.text("uninstallBrewDoneBody") + "\n\n" + brewCommand
            done.addButton(withTitle: l.text("done"))
            done.runModal()
            exit(0)
        }
        // Only a real app bundle goes to the Trash (a build folder or loose binary must never).
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            let done = NSAlert()
            done.alertStyle = .warning
            done.messageText = l.text("uninstallDoneTitle")
            done.informativeText = String(format: l.text("uninstallTrashFailed"), "not running from a .app bundle")
            done.addButton(withTitle: l.text("done"))
            done.runModal()
            exit(0)
        }
        NSWorkspace.shared.recycle([Bundle.main.bundleURL]) { _, error in
            DispatchQueue.main.async {
                let done = NSAlert()
                if let error {
                    done.alertStyle = .warning
                    done.messageText = l.text("uninstallDoneTitle")
                    done.informativeText = String(format: l.text("uninstallTrashFailed"), error.localizedDescription)
                } else {
                    done.messageText = l.text("uninstallDoneTitle")
                }
                done.addButton(withTitle: l.text("done"))
                done.runModal()
                // exit, not terminate: the normal quit path saves history and settings again.
                exit(0)
            }
        }
    }
}
