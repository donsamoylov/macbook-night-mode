import AppKit
import Combine
import os

// Пауза всех плееров через заданное время: заснули под музыку или видео, дальше тишина.
// Срабатывает один раз, после этого выключатель гаснет сам.
final class PlayerPause: ObservableObject {
    static let range = 5...120
    static let step = 5
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "players")

    // Новое время при включенном отсчете считаем заново, от этой минуты.
    @Published var minutes: Int {
        didSet {
            guard minutes != oldValue else { return }
            defaults.set(minutes, forKey: "pauseMinutes")
            if deadline != nil { arm() }
        }
    }
    @Published private(set) var deadline: Date?

    private let defaults: UserDefaults
    private let now: () -> Date
    private let pause: () -> Void
    private let prepare: () -> Void
    private var timer: Timer?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         prepare: @escaping () -> Void = Players.requestAccess, pause: @escaping () -> Void = Players.pauseAll) {
        self.defaults = defaults
        self.now = now
        self.prepare = prepare
        self.pause = pause
        defaults.register(defaults: ["pauseMinutes": 15])
        minutes = min(max(defaults.integer(forKey: "pauseMinutes"), PlayerPause.range.lowerBound), PlayerPause.range.upperBound)
        // Плеер открыли уже во время отсчета: разрешение спрашиваем сразу, а не когда хозяин уснул.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.deadline != nil else { return }
            self.prepare()
        }
    }

    var isOn: Bool {
        get { deadline != nil }
        set {
            guard newValue != isOn else { return }
            if newValue {
                arm()
                prepare()
            } else {
                disarm()
            }
        }
    }

    // Таймер во сне не идет, поэтому после пробуждения проверяем и его.
    func check() {
        guard let deadline, now() >= deadline else { return }
        disarm()
        PlayerPause.log.notice("pausing players by timer")
        pause()
    }

    func statusText(at date: Date) -> String {
        guard let deadline else { return "\(minutes) min" }
        return "\(max(Int((deadline.timeIntervalSince(date) / 60).rounded(.up)), 1)) min left"
    }

    private func arm() {
        timer?.invalidate()
        let interval = TimeInterval(minutes * 60)
        deadline = now().addingTimeInterval(interval)
        let t = Timer(timeInterval: interval + 0.1, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func disarm() {
        timer?.invalidate()
        timer = nil
        deadline = nil
    }
}

// macOS передает команду «пауза» только текущему плееру: тому, которым управляют клавиши Play и
// Пункт управления, в том числе видео в браузере. Остальных просим по одному через AppleScript.
enum Players {
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "players")
    private static let queue = DispatchQueue(label: "io.github.donsamoylov.nightmode.players")

    // Каждая команда сначала проверяет, что плеер играет: у VLC play — это переключатель.
    private static let scripts = [
        "com.apple.Music": "if player state is playing then pause",
        "com.apple.TV": "if player state is playing then pause",
        "com.spotify.client": "if player state is playing then pause",
        "com.apple.QuickTimePlayerX": "pause (every document whose playing is true)",
        "org.videolan.vlc": "if playing then play",
    ]

    private static var running: [String] {
        scripts.keys.filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }.sorted()
    }

    static func pauseAll() {
        let targets = running
        // Не в главном потоке: зависший плеер не должен остановить удержание яркости.
        queue.async {
            for id in targets where access(to: id, ask: false) == noErr { run(id) }
            sendPause()
        }
    }

    // Запрос на управление плеером появляется, пока пользователь у экрана, и один раз на плеер.
    static func requestAccess() {
        let targets = running
        queue.async {
            for id in targets { _ = access(to: id, ask: true) }
        }
    }

    private static func access(to id: String, ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        if status != noErr { log.notice("no access to \(id, privacy: .public): \(status)") }
        return status
    }

    private static func run(_ id: String) {
        guard let command = scripts[id] else { return }
        let source = "with timeout of 5 seconds\ntell application id \"\(id)\"\n\(command)\nend tell\nend timeout"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            log.notice("\(id, privacy: .public): script exit \(process.terminationStatus)")
        } catch {
            log.error("osascript: \(error.localizedDescription, privacy: .public)")
        }
    }

    // Именно «пауза», а не переключатель: стоящий плеер она не запустит.
    private static func sendPause() {
        typealias Send = @convention(c) (UInt32, CFDictionary?) -> Bool
        guard let lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
              let symbol = dlsym(lib, "MRMediaRemoteSendCommand") else {
            log.error("MediaRemote is unavailable")
            return
        }
        let pauseCommand: UInt32 = 1
        let sent = unsafeBitCast(symbol, to: Send.self)(pauseCommand, nil)
        log.notice("pause sent to the current player: \(sent)")
    }
}
