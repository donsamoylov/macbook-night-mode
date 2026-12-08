import AppKit
import os

// macOS зажимает ненулевую яркость на полу PWM, но плавный переход идет по сырому duty до нуля.
// Ведем переход вниз, читаем живой duty и держим его на цели медленными переходами.
// Способ и логика удержания — из Lowlight (Isaac Harper, MIT).
//
// Системное гашение по простою на время удержания отключаем. Если система приглушит подсветку посреди
// нашего перехода, подсветка застревает: команды игнорируются, касание свет не возвращает. Снимает это
// только повторное отключение гашения по простою. Поэтому гасим по простою сами: срок тот же, что в
// настройках macOS, при касании подсветка возвращается на свой уровень.
final class KeyboardHold {
    private static let approachMs = 400.0
    private static let releaseTries = 30
    // В долях шага: размах колебаний внутри шага и подъем после входа на цель снизу.
    private static let swing = 0.3
    private static let entryRise = 0.5
    // Гашение по простою: за сколько гаснет, за сколько после касания доходит до уровня, как часто ждем касания.
    private static let idleFadeMs = 1_000
    private static let wakeSeconds = 0.3
    private static let idlePoll = 0.1
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "keyboard")

    private enum Motion { case none, fastDown, fastUp, center, holdDown, holdUp }

    private let backlight: Backlight
    // Доля от системного минимума, которую держим.
    var fraction: Double {
        didSet { targetDuty = duty() }
    }
    private var timer: Timer?
    private var motion: Motion = .none
    private var phaseStart = Date.distantPast
    private var phaseLength = 0.0
    // Поправка длины спада: спад и подъем считаны по модели и могут расходиться с настоящими.
    private var downBias = 1.0
    private var heldDuty = 0
    private var activity: NSObjectProtocol?
    private var targetDuty = 0
    private var suspended = false
    private var offSince: Date?
    // Уровень, к которому возвращаемся после удержания, и сколько раз еще можно его поставить.
    private var releaseLevel: Float?
    private var releaseTriesLeft = 0
    // После включения и пробуждения подсветка зажигается не сразу: погасшую не считаем выключенной руками.
    private var settleUntil = Date.distantPast
    // Погасили по простою. До этого момента после касания подсветка еще разгорается.
    private var idleOff = false
    private var wakeUntil = Date.distantPast
    private(set) var isHolding = false
    // Подсветку поменяли руками: удержание уже снято, клавиатура перешла в системную зону.
    var onUserChange: (() -> Void)?

    private var floorDuty = UserDefaults.standard.object(forKey: "floorDuty") as? Int ?? 54 {
        didSet { UserDefaults.standard.set(floorDuty, forKey: "floorDuty") }
    }
    private var needsFloorReading = false
    private var floorCandidate: Int?

    private var pausedAutoBrightness: Bool {
        get { UserDefaults.standard.bool(forKey: "pausedAutoBrightness") }
        set { UserDefaults.standard.set(newValue, forKey: "pausedAutoBrightness") }
    }

    init(backlight: Backlight, fraction: Double) {
        self.backlight = backlight
        self.fraction = fraction
        // После падения приложения подстройка могла остаться на паузе, гашение по простою отключенным,
        // а подсветка — уходить к нулю.
        resumeAutoBrightness()
        if backlight.isIdleDimmingSuspended { backlight.isIdleDimmingSuspended = false }
        if let d = backlight.duty, d < floorDuty - 1 { backlight.set(Backlight.floorBrightness) }
    }

    func start() {
        guard !isHolding else { return }
        releaseLevel = nil
        isHolding = true
        settleUntil = Date().addingTimeInterval(3)
        pauseAutoBrightness()
        backlight.isIdleDimmingSuspended = true
        backlight.set(Backlight.floorBrightness)
        needsFloorReading = true
        floorCandidate = nil
        motion = .none
        targetDuty = duty()
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Holding keyboard backlight")
        schedule(0.25)
    }

    // Клавиатуру поменяли руками: отдаем как есть.
    func stop() {
        guard isHolding else { return }
        endHold()
        backlight.isIdleDimmingSuspended = false
    }

    // Конец удержания с возвратом подсветки. Начатый переход к нулю без нас идет дальше, поэтому ставим
    // уровень и проверяем, что он встал; гашение по простою возвращаем, только когда встал.
    // При выходе из приложения проверять некому: ставим один раз.
    func release(to level: Float, confirm: Bool = true) {
        guard isHolding else { return }
        endHold()
        // Сначала подстройка, потом значение: иначе она сразу уводит клавиатуру от выставленного.
        resumeAutoBrightness()
        backlight.set(level)
        guard confirm else {
            backlight.isIdleDimmingSuspended = false
            return
        }
        releaseLevel = level
        releaseTriesLeft = KeyboardHold.releaseTries
        schedule(0.3)
    }

    // Системная яркость при выключенном удержании. Если возврат еще подтверждается, он идет уже к новому уровню.
    func setSystem(_ level: Float) {
        guard !isHolding else { return }
        if releaseLevel != nil { releaseLevel = level }
        backlight.set(level)
    }

    func resumeAutoBrightness() {
        guard pausedAutoBrightness else { return }
        backlight.isAutoBrightnessEnabled = true
        pausedAutoBrightness = false
    }

    private func pauseAutoBrightness() {
        guard !pausedAutoBrightness, backlight.isAutoBrightnessEnabled else { return }
        backlight.isAutoBrightnessEnabled = false
        pausedAutoBrightness = true
    }

    private func handOver(_ reason: String) {
        KeyboardHold.log.notice("\(reason, privacy: .public)")
        stop()
        resumeAutoBrightness()
        onUserChange?()
    }

    private func endHold() {
        isHolding = false
        idleOff = false
        offSince = nil
        timer?.invalidate()
        timer = nil
        motion = .none
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    func suspend(_ on: Bool) {
        suspended = on
        guard isHolding || releaseLevel != nil else { return }
        if on {
            timer?.invalidate()
            timer = nil
        } else {
            motion = .none
            offSince = nil
            settleUntil = Date().addingTimeInterval(3)
            schedule(0.5)
        }
    }

    private func duty() -> Int {
        max(2, min(floorDuty - 1, Int((fraction * Double(floorDuty)).rounded())))
    }

    private func schedule(_ seconds: TimeInterval) {
        timer?.invalidate()
        guard !suspended else { timer = nil; return }
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.tick() }
        t.tolerance = seconds * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        timer = nil
        if let level = releaseLevel {
            finishRelease(level)
            return
        }
        guard isHolding else { return }

        if backlight.isLidClosed {
            motion = .fastUp
            schedule(0.5)
            return
        }

        // Флаг общий для всей системы, его может снять другая программа. Возвращаем на каждом шаге:
        // заодно это снимает «приглушена», если система успела.
        if backlight.canSuspendIdleDimming && !backlight.isIdleDimmingSuspended {
            KeyboardHold.log.notice("idle dimming came back, suspending it again")
            backlight.isIdleDimmingSuspended = true
        }

        if handleIdle() { return }

        // Яркость подняли руками в Пункте управления или клавишами: клавиатуру отдаем как есть.
        // Ноль по сохраненной яркости не отличить: она показывает и цель нашего перехода вниз.
        let stored = backlight.brightness
        if stored > Backlight.floorBrightness + 0.0001 && abs(stored - backlight.lastTarget) > 0.0001 {
            handOver("raised by hand, stored \(stored)")
            return
        }

        guard let d = backlight.duty else {
            // После касания подсветка разгорается из нуля не сразу.
            if Date() < wakeUntil {
                schedule(0.05)
                return
            }
            // Горела ровно и погасла при касаниях — выключили в Пункте управления.
            if isHoldingLevel, Date() > settleUntil, UserInput.isRecent {
                handOver("turned off by hand")
            } else {
                relight()
            }
            return
        }
        offSince = nil

        if needsFloorReading {
            guard d == floorCandidate else {
                floorCandidate = d
                schedule(0.15)
                return
            }
            needsFloorReading = false
            if d > 10 { floorDuty = d }
            targetDuty = duty()
        }

        let err = d - targetDuty
        if err == 0 {
            holdLevel(d)
            return
        }
        if isHoldingLevel, heldDuty == targetDuty {
            // Граница шага перейдена: подъем и спад не сошлись. Правим соотношение, чтобы не повторялось.
            downBias = min(max(downBias * (err < 0 ? 0.9 : 1.1), 0.5), 2)
            KeyboardHold.log.notice("crossed a step, error \(err), down bias \(self.downBias)")
        }
        if err > 0 {
            let ms = Int(KeyboardHold.approachMs * Double(d) / Double(err))
            fade(.fastDown, to: 0, ms: ms)
            schedule(0.1)
        } else if err < 0 {
            let span = max(1, floorDuty - d)
            let ms = Int(KeyboardHold.approachMs * Double(span) / Double(-err))
            fade(.fastUp, to: Backlight.floorBrightness, ms: ms)
            schedule(0.1)
        }
    }

    private var isHoldingLevel: Bool { motion == .center || motion == .holdDown || motion == .holdUp }

    // Простой дольше срока из настроек: гасим и ждем касания. После касания поднимаемся из нуля прямо
    // к цели, без вспышки до системного минимума. true — шаг занят простоем.
    private func handleIdle() -> Bool {
        if let dimAfter = backlight.idleDimSeconds, let idle = UserInput.idleSeconds, idle >= dimAfter {
            if !idleOff {
                idleOff = true
                KeyboardHold.log.notice("idle for \(Int(idle)) s, dimming")
                fade(.none, to: 0, ms: KeyboardHold.idleFadeMs)
            }
            schedule(KeyboardHold.idlePoll)
            return true
        }
        guard idleOff else { return false }
        idleOff = false
        wakeUntil = Date().addingTimeInterval(1)
        settleUntil = wakeUntil
        offSince = nil
        // Переход идет от нуля до системного минимума, до цели он доходит за долю этого времени.
        let ms = KeyboardHold.wakeSeconds * 1000 * Double(floorDuty) / Double(max(targetDuty, 1))
        fade(.fastUp, to: Backlight.floorBrightness, ms: Int(ms))
        schedule(0.05)
        return true
    }

    // Держим значение внутри одного шага: чередуем медленный спад и медленный подъем, не давая перейти
    // границу. На низких уровнях шаг ШИМ — заметная доля света, и его переход виден как мерцание.
    // Дробную часть не видно, считаем ее по времени:
    // самый медленный переход идет от текущего значения до цели за одно и то же время.
    private func holdLevel(_ d: Int) {
        let slowest = Double(Backlight.slowestFadeMs) / 1000
        let rateUp = Double(max(floorDuty - d, 1)) / slowest
        let rateDown = Double(max(d, 1)) / slowest
        let elapsed = Date().timeIntervalSince(phaseStart)
        switch motion {
        case .fastUp:
            begin(.center, rising: true, seconds: KeyboardHold.entryRise / rateUp)
        case .fastDown:
            begin(.holdDown, rising: false, seconds: 2 * KeyboardHold.swing / rateDown)
        case .none:
            begin(.holdDown, rising: false, seconds: KeyboardHold.swing / rateDown)
        case .center where elapsed >= phaseLength:
            begin(.holdDown, rising: false, seconds: KeyboardHold.swing / rateDown * downBias)
        case .holdDown where elapsed >= phaseLength:
            begin(.holdUp, rising: true, seconds: KeyboardHold.swing / rateUp)
        case .holdUp where elapsed >= phaseLength:
            // Спад считаем от того, сколько подъем шел на деле: таймер срабатывает с опозданием.
            begin(.holdDown, rising: false, seconds: elapsed * rateUp / rateDown * downBias)
        default:
            break
        }
        schedule(min(max(phaseLength - Date().timeIntervalSince(phaseStart), 0.02), 0.15))
    }

    private func begin(_ m: Motion, rising: Bool, seconds: Double) {
        fade(m, to: rising ? Backlight.floorBrightness : 0, ms: Backlight.slowestFadeMs)
        heldDuty = targetDuty
        phaseStart = Date()
        phaseLength = seconds
    }

    // Подсветка не горит: проскочили ноль, вышли из сна или ее погасил кто-то другой, не руками.
    // Зажигаем снова: темная клавиатура хуже лишнего включения. Без отключенного гашения по простою
    // ждем касания: до него система команды игнорирует.
    private func relight() {
        if backlight.isIdleDimmed && !backlight.isIdleDimmingSuspended {
            offSince = nil
            motion = .none
            schedule(0.25)
            return
        }
        let since = offSince ?? Date()
        offSince = since
        if motion == .fastDown || motion == .fastUp, Date().timeIntervalSince(since) < 1 {
            // Проскочили цель и погасли: поднимаемся плавно.
            fade(.fastUp, to: Backlight.floorBrightness, ms: 1_000)
            schedule(0.1)
            return
        }
        if motion != .none { KeyboardHold.log.notice("backlight off while holding, relighting") }
        backlight.set(Backlight.floorBrightness)
        motion = .none
        needsFloorReading = true
        floorCandidate = nil
        schedule(0.3)
    }

    private func finishRelease(_ level: Float) {
        if let d = backlight.duty, d >= floorDuty - 1 {
            releaseLevel = nil
            backlight.isIdleDimmingSuspended = false
            return
        }
        guard releaseTriesLeft > 0 else {
            KeyboardHold.log.error("backlight did not come back after the hold, duty \(self.backlight.duty ?? -1)")
            releaseLevel = nil
            backlight.isIdleDimmingSuspended = false
            return
        }
        releaseTriesLeft -= 1
        backlight.isIdleDimmingSuspended = true
        backlight.set(level)
        schedule(0.3)
    }

    private func fade(_ m: Motion, to value: Float, ms: Int) {
        backlight.fade(to: value, ms: min(max(ms, 20), Backlight.slowestFadeMs), commit: false)
        motion = m
    }
}
