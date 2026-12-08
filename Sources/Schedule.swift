import AppKit
import Combine
import os

// Правила расписания: время — минуты от полуночи, nil — только вручную.
struct ScheduleRules {
    enum Action { case turnOn, turnOff }

    // Mac спал во время включения, а выключение только вручную: позже этого срока уже не включаем.
    static let lateLimit: TimeInterval = 6 * 3600

    let on: Int?
    let off: Int?
    var calendar = Calendar.current

    init(on: Int?, off: Int?) {
        self.on = on
        // Одинаковое время включило бы режим и тут же выключило.
        self.off = off == on ? nil : off
    }

    // Что пора сделать. Событие срабатывает, если его время прошло после прошлой проверки, поэтому
    // пропущенное во сне срабатывает при пробуждении. enteredAt — когда режим включили: выключаем
    // только по времени, которое наступило уже после этого.
    func action(now: Date, isOn: Bool, handledAt: Date, enteredAt: Date) -> Action? {
        let lastOn = on.flatMap { latest($0, before: now) }
        let lastOff = off.flatMap { latest($0, before: now) }
        if isOn {
            guard let lastOff, lastOff > max(handledAt, enteredAt) else { return nil }
            // Во сне прошло и выключение, и следующее включение: остаемся включенными.
            if let lastOn, lastOn > lastOff { return nil }
            return .turnOff
        }
        guard let lastOn, lastOn > handledAt else { return nil }
        if let lastOff { return lastOff > lastOn ? nil : .turnOn }
        return now.timeIntervalSince(lastOn) < ScheduleRules.lateLimit ? .turnOn : nil
    }

    func next(after date: Date) -> Date? {
        [on, off].compactMap { $0 }.compactMap { occurrence($0, from: date, direction: .forward) }.min()
    }

    // С запасом в секунду: таймер срабатывает ровно в момент события.
    private func latest(_ minutes: Int, before now: Date) -> Date? {
        occurrence(minutes, from: now.addingTimeInterval(1), direction: .backward)
    }

    private func occurrence(_ minutes: Int, from date: Date, direction: Calendar.SearchDirection) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: minutes / 60, minute: minutes % 60, second: 0),
                          matchingPolicy: .nextTime, direction: direction)
    }
}

protocol NightSwitch: AnyObject {
    var isOn: Bool { get }
    var asleep: Bool { get }
    var enteredAt: Date { get }
    func toggle()
}

// Включение и выключение режима по времени. По умолчанию выключение в 8:00, включение вручную.
final class Schedule: ObservableObject {
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "schedule")

    @Published var turnsOn: Bool { didSet { changed() } }
    @Published var onMinutes: Int { didSet { changed() } }
    @Published var turnsOff: Bool { didSet { changed() } }
    @Published var offMinutes: Int { didSet { changed() } }

    private let night: NightSwitch
    private let defaults: UserDefaults
    private let now: () -> Date
    private var timer: Timer?
    private var handledAt: Date {
        didSet { defaults.set(handledAt.timeIntervalSinceReferenceDate, forKey: "scheduleHandledAt") }
    }

    init(night: NightSwitch, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.night = night
        self.defaults = defaults
        self.now = now
        defaults.register(defaults: ["scheduleOn": false, "scheduleOnMinutes": 22 * 60,
                                     "scheduleOff": true, "scheduleOffMinutes": 8 * 60])
        turnsOn = defaults.bool(forKey: "scheduleOn")
        onMinutes = defaults.integer(forKey: "scheduleOnMinutes")
        turnsOff = defaults.bool(forKey: "scheduleOff")
        offMinutes = defaults.integer(forKey: "scheduleOffMinutes")
        let stored = defaults.object(forKey: "scheduleHandledAt") as? Double
        handledAt = stored.map(Date.init(timeIntervalSinceReferenceDate:)) ?? now()
    }

    // Таймер во сне не идет: после пробуждения и перевода часов проверяем сразу.
    func start() {
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.check() }
        }
        check()
    }

    // Пока экран спит, ждем: проверка придет при пробуждении.
    func check() {
        guard !night.asleep else { return }
        let date = now()
        if let action = rules.action(now: date, isOn: night.isOn, handledAt: handledAt, enteredAt: night.enteredAt) {
            Schedule.log.notice("\(action == .turnOn ? "turning on" : "turning off", privacy: .public) by schedule")
            night.toggle()
        }
        handledAt = date
        arm()
    }

    func statusText(isOn: Bool) -> String {
        let rules = rules
        guard let minutes = isOn ? rules.off : rules.on else { return isOn ? "On" : "Off" }
        return "\(isOn ? "On" : "Off") until \(Schedule.timeText(minutes))"
    }

    static func date(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    static func minutes(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private static func timeText(_ minutes: Int) -> String {
        DateFormatter.localizedString(from: date(minutes), dateStyle: .none, timeStyle: .short)
    }

    private var rules: ScheduleRules {
        ScheduleRules(on: turnsOn ? onMinutes : nil, off: turnsOff ? offMinutes : nil)
    }

    // Новое время действует вперед: уже прошедшее сегодня не срабатывает.
    private func changed() {
        defaults.set(turnsOn, forKey: "scheduleOn")
        defaults.set(onMinutes, forKey: "scheduleOnMinutes")
        defaults.set(turnsOff, forKey: "scheduleOff")
        defaults.set(offMinutes, forKey: "scheduleOffMinutes")
        handledAt = now()
        arm()
    }

    private func arm() {
        timer?.invalidate()
        timer = nil
        let date = now()
        guard let next = rules.next(after: date) else { return }
        let t = Timer(timeInterval: max(next.timeIntervalSince(date), 0) + 0.2, repeats: false) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
