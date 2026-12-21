import AppKit
import Combine
import os

// Остановка плееров через заданное время: заснули под музыку или видео, дальше тишина.
// Если за 10 минут после этого таймер не запустили снова, показываем экран входа и гасим дисплей.
final class PlayerPause: ObservableObject {
    static let range = 5...120
    static let step = 5
    private static let lockDelay: TimeInterval = 10 * 60
    // Позже этого срока событие пришло уже после пробуждения: Mac проспал его, блокировать поздно.
    private static let lateLimit: TimeInterval = 30
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "players")

    @Published var minutes: Int {
        didSet { defaults.set(minutes, forKey: "pauseMinutes") }
    }
    @Published private(set) var deadline: Date?
    // Плееры уже остановлены, идет отсчет до экрана входа.
    @Published private(set) var isLocking = false

    private let defaults: UserDefaults
    private let now: () -> Date
    private let pause: () -> Void
    private let prepare: () -> Void
    private let lock: () -> Void
    private var timer: Timer?
    private var duration: TimeInterval = 1

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         prepare: @escaping () -> Void = Players.requestAccess, pause: @escaping () -> Void = Players.pauseAll,
         lock: @escaping () -> Void = LoginScreen.show) {
        self.defaults = defaults
        self.now = now
        self.prepare = prepare
        self.pause = pause
        self.lock = lock
        defaults.register(defaults: ["pauseMinutes": 15])
        minutes = min(max(defaults.integer(forKey: "pauseMinutes"), PlayerPause.range.lowerBound), PlayerPause.range.upperBound)
        // Плеер открыли уже во время отсчета: разрешение спрашиваем сразу, а не когда хозяин уснул.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isRunning, !self.isLocking else { return }
            self.prepare()
        }
    }

    var isRunning: Bool { deadline != nil }

    func start() {
        guard !isRunning || isLocking else { return }
        isLocking = false
        arm(TimeInterval(minutes * 60))
        prepare()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        deadline = nil
        isLocking = false
    }

    // Таймер во сне не идет, поэтому после пробуждения проверяем и его.
    func check() {
        guard let deadline, now() >= deadline else { return }
        let isLate = now().timeIntervalSince(deadline) > PlayerPause.lateLimit
        let wasLocking = isLocking
        stop()
        if wasLocking {
            PlayerPause.log.notice("login screen by timer, late: \(isLate)")
            if !isLate { lock() }
            return
        }
        PlayerPause.log.notice("pausing players by timer, late: \(isLate)")
        pause()
        guard !isLate else { return }
        isLocking = true
        arm(PlayerPause.lockDelay)
    }

    func statusText(at date: Date) -> String {
        guard let left = secondsLeft(at: date) else { return "\(minutes) min" }
        let seconds = Int(left.rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // Доля прошедшего времени, пока идет отсчет.
    func progress(at date: Date) -> Double? {
        secondsLeft(at: date).map { 1 - $0 / duration }
    }

    private func secondsLeft(at date: Date) -> TimeInterval? {
        deadline.map { min(max($0.timeIntervalSince(date), 0), duration) }
    }

    private func arm(_ interval: TimeInterval) {
        timer?.invalidate()
        duration = interval
        deadline = now().addingTimeInterval(duration)
        let t = Timer(timeInterval: duration + 0.1, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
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

    // Одной команды мало: плеер может переключиться на следующий ролик, а текущим стать другой.
    // Повторяем раз в секунду. Команда именно «пауза», поэтому стоящий плеер повтор не запустит.
    private static let attempts = 6

    static func pauseAll() {
        // Не в главном потоке: зависший плеер не должен остановить удержание яркости.
        queue.async {
            for attempt in 0..<attempts {
                if attempt > 0 { Thread.sleep(forTimeInterval: 1) }
                for id in running where access(to: id, ask: false) == noErr { run(id) }
                sendPause()
            }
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
        let status = launch("/usr/bin/osascript", ["-e", source])
        log.notice("\(id, privacy: .public): script exit \(status)")
    }

    static func launch(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            log.error("\(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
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

// Экран входа. Дисплей гасим отдельно: другая программа, например звонок, может держать его включенным всю ночь.
enum LoginScreen {
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "players")

    static func show() {
        typealias Lock = @convention(c) () -> Int32
        if let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
           let symbol = dlsym(lib, "SACLockScreenImmediate") {
            let status = unsafeBitCast(symbol, to: Lock.self)()
            log.notice("lock: \(status)")
        } else {
            log.error("login.framework is unavailable")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            let status = Players.launch("/usr/bin/pmset", ["displaysleepnow"])
            log.notice("display off: \(status)")
        }
    }
}
