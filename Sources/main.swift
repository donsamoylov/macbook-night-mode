import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var night: NightMode!
    private var keys: BrightnessKeys!
    private var schedule: Schedule!
    private let players = PlayerPause()
    private let popover = NSPopover()
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Второй экземпляр спорил бы с первым за экран.
        let same = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if same.contains(where: { $0.processIdentifier != getpid() }) {
            NSApp.terminate(nil)
            return
        }
        guard let screen = Screen() else {
            NSLog("DisplayServices is unavailable")
            NSApp.terminate(nil)
            return
        }
        night = NightMode(screen: screen)
        night.onChange = { [weak self] in
            guard let self else { return }
            self.updateIcon()
            // Таймер — часть ночного режима и без него не идет.
            if !self.night.isOn { self.players.stop() }
        }
        keys = BrightnessKeys(wants: { [weak self] in self?.night.takesBrightnessKeys ?? false },
                              step: { [weak self] up, fine in self?.night.stepBrightness(up: up, fine: fine) })

        schedule = Schedule(night: night)
        night.onWake = { [weak self] in
            self?.schedule.check()
            self?.players.check()
        }

        let hosting = NSHostingController(rootView: PanelView(night: night, keys: keys, schedule: schedule, players: players))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        // Сами закрываем по клику снаружи: transient закрылся бы на нажатии и тут же открылся снова по иконке.
        popover.behavior = .applicationDefined

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()

        keys.start()
        schedule.start()
        LoginItem.install()
    }

    func applicationWillTerminate(_ notification: Notification) {
        night?.exit(quitting: true)
    }

    @objc private func clicked() {
        if popover.isShown { closePanel() } else { openPanel() }
    }

    private func openPanel() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        night.panelIsOpen = true
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePanel()
        }
    }

    private func closePanel() {
        popover.performClose(nil)
        night.panelIsOpen = false
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    private func updateIcon() {
        statusItem.button?.image = moon(filled: night.isOn)
        statusItem.button?.toolTip = night.isOn ? "Night Mode is on" : "Night Mode is off"
        statusItem.button?.setAccessibilityLabel(statusItem.button?.toolTip)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
