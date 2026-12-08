import AppKit
import Combine
import os

// Ночной режим расширяет диапазон яркости вниз. Пока он включен, ниже системного минимума есть ночная
// зона: подсветка стоит на нижнем шаге, дальше темнит гамма. Выше минимума — обычная системная яркость,
// режим при этом остается включенным, и «темнее» с минимума снова уходит в ночную зону.
final class NightMode: ObservableObject, NightSwitch {
    // Глубина ниже системного минимума. У экрана потолок ниже: гамма в ноль — это черный экран.
    static let screenRange: ClosedRange<Double> = 0...0.8
    static let keyboardRange: ClosedRange<Double> = 0...0.9
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "mode")
    private static let keyStep = 0.1

    @Published private(set) var isOn = false
    // Текущая глубина. Ноль — системная зона.
    @Published private(set) var screenLevel = 0.0
    @Published private(set) var keyboardLevel = 0.0
    // Системная яркость для бегунков.
    @Published private(set) var screenSystem = Double(Screen.minimum)
    @Published private(set) var keyboardSystem = Double(Backlight.floorBrightness)
    // Уровни, на которые режим встает при включении. На бегунках это метки, их можно перетаскивать.
    @Published var screenDefault: Double {
        didSet { UserDefaults.standard.set(screenDefault, forKey: "screenDefault") }
    }
    @Published var keyboardDefault: Double {
        didSet { UserDefaults.standard.set(keyboardDefault, forKey: "keyboardDefault") }
    }
    var panelIsOpen = false {
        didSet {
            refresh()
            updateTimer()
        }
    }

    private let screen: Screen
    private let backlight: Backlight?
    private let keyboard: KeyboardHold?
    private var saved: (screen: Float, keyboard: Float)?
    private var timer: Timer?
    private(set) var asleep = false
    private(set) var enteredAt = Date.distantPast
    // До этого момента яркость экрана после нашей установки или пробуждения еще может доезжать: не ручная правка.
    private var settleUntil = Date.distantPast

    var onChange: (() -> Void)?
    var onWake: (() -> Void)?

    init(screen: Screen) {
        self.screen = screen
        let defaults = UserDefaults.standard
        defaults.register(defaults: ["screenDefault": 0.5, "keyboardDefault": 0.9])
        screenDefault = defaults.double(forKey: "screenDefault")
        keyboardDefault = defaults.double(forKey: "keyboardDefault")
        backlight = Backlight()
        keyboard = backlight.map { KeyboardHold(backlight: $0, fraction: 1 - defaults.double(forKey: "keyboardDefault")) }
        keyboard?.onUserChange = { [weak self] in self?.keyboardLevel = 0 }
        screen.onGlide = { [weak self] in self?.screenSystem = Double($0) }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.sleep(true) }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.sleep(false) }
        }
    }

    func enter() {
        guard !isOn else { return }
        saved = (max(screen.brightness ?? Screen.minimum, Screen.minimum), backlight?.brightness ?? 0)
        isOn = true
        enteredAt = Date()
        settleUntil = Date().addingTimeInterval(1.5)
        setScreenLevel(screenDefault)
        setKeyboardLevel(keyboardDefault)
        updateTimer()
        onChange?()
    }

    // К яркости до режима возвращаемся только из ночной зоны. Выше минимума яркость уже выставлена руками.
    func exit(quitting: Bool = false) {
        guard let saved else { return }
        self.saved = nil
        isOn = false
        updateTimer()
        let wasInNight = screenLevel > 0
        screenLevel = 0
        screen.restoreGamma()
        if wasInNight { screen.setBrightness(saved.screen) }
        if keyboardLevel > 0 { keyboard?.release(to: max(saved.keyboard, Backlight.floorBrightness), confirm: !quitting) }
        keyboardLevel = 0
        refresh()
        onChange?()
    }

    func toggle() {
        if isOn { exit() } else { enter() }
    }

    func setScreenLevel(_ level: Double) {
        guard isOn else { return }
        // Из системной зоны: яркость выше минимума опускаем мы сами, это не ручная правка.
        if screenLevel == 0, level > 0 {
            settleUntil = max(settleUntil, Date().addingTimeInterval(0.5))
            screen.setBrightness(Screen.minimum)
            screenSystem = Double(Screen.minimum)
        }
        screenLevel = min(max(level, NightMode.screenRange.lowerBound), NightMode.screenRange.upperBound)
        if screenLevel > 0 { holdScreen() } else { screen.restoreGamma() }
    }

    func setScreenSystem(_ value: Double) {
        if screenLevel > 0 {
            screenLevel = 0
            screen.restoreGamma()
        }
        screen.setBrightness(Float(value))
        screenSystem = value
    }

    func setKeyboardLevel(_ level: Double) {
        guard isOn, let keyboard else { return }
        keyboardLevel = min(max(level, NightMode.keyboardRange.lowerBound), NightMode.keyboardRange.upperBound)
        if keyboardLevel > 0 {
            keyboard.fraction = 1 - keyboardLevel
            keyboard.start()
        } else {
            keyboard.release(to: Backlight.floorBrightness)
        }
    }

    func setKeyboardSystem(_ value: Double) {
        keyboardLevel = 0
        keyboard?.release(to: Float(value))
        keyboard?.setSystem(Float(value))
        keyboardSystem = value
    }

    // Пока режим включен, F1 и F2 целиком наши, и выше минимума тоже. Если отдать системе нажатие, она
    // меняет яркость с задержкой и повторяет шаг сама, пока клавишу держат: на минимуме это гасит экран.
    var takesBrightnessKeys: Bool { isOn && !asleep && (screenLevel > 0 || screen.hasBuiltIn) }

    // fine — мелкий шаг с Option и Shift, как у системы.
    func stepBrightness(up: Bool, fine: Bool) {
        guard isOn, !asleep else { return }
        guard screenLevel == 0 else {
            stepNight(up: up)
            return
        }
        guard let b = screen.glideTarget ?? screen.current else { return }
        if !up, b <= Screen.minimum + Screen.epsilon {
            stepNight(up: false)
            return
        }
        let target = min(max(b + (up ? 1 : -1) * (fine ? Screen.fineStep : Screen.keyStep), Screen.minimum), 1)
        screen.glide(to: target)
    }

    private func stepNight(up: Bool) {
        setScreenLevel(((screenLevel + (up ? -1 : 1) * NightMode.keyStep) * 20).rounded() / 20)
        NightMode.log.notice("screen level \(self.screenLevel)")
    }

    private func updateTimer() {
        let needed = isOn || panelIsOpen
        guard needed != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard needed else { return }
        // Часто, чтобы бегунки и удержание не отставали от клавиш.
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        refresh()
        guard isOn, !asleep else { return }
        if screenLevel > 0 {
            holdScreen()
        } else if let b = screen.brightness, b < Screen.minimum - Screen.handStep, isHandChange {
            movedByHand(b)
        }
    }

    private var isHandChange: Bool { Date() > settleUntil && UserInput.isRecent }

    private func holdScreen() {
        guard !asleep else { return }
        if let b = screen.brightness, abs(b - Screen.minimum) > Screen.epsilon {
            // Без касаний яркость двигает система: подстройка по освещению или пробуждение. Возвращаем.
            if abs(b - Screen.minimum) >= Screen.handStep, isHandChange {
                movedByHand(b)
                if screenLevel == 0 { return }
            } else {
                screen.setBrightness(Screen.minimum)
            }
        }
        screen.holdGamma(Float(1 - screenLevel))
    }

    // Яркость сдвинули мимо перехвата: разрешения на клавиши нет или это ползунок в Пункте управления.
    // Вверх — переходим в системную зону. Вниз система гасит панель: возвращаем нижний шаг и уходим глубже.
    // Панель возвращается примерно через полсекунды, до этого новые сдвиги не считаем.
    private func movedByHand(_ b: Float) {
        NightMode.log.notice("screen moved by hand to \(b)")
        if b > Screen.minimum {
            screenLevel = 0
            screen.restoreGamma()
        } else {
            settleUntil = Date().addingTimeInterval(1)
            screen.setBrightness(Screen.minimum)
            stepNight(up: false)
        }
    }

    private func refresh() {
        if let b = screen.current, abs(Double(b) - screenSystem) > 0.001 { screenSystem = Double(b) }
        if keyboardLevel == 0, let k = backlight?.brightness {
            let value = Double(max(k, Backlight.floorBrightness))
            if abs(value - keyboardSystem) > 0.001 { keyboardSystem = value }
        }
    }

    private func sleep(_ on: Bool) {
        asleep = on
        keyboard?.suspend(on)
        if !on {
            settleUntil = Date().addingTimeInterval(3)
            tick()
            onWake?()
        }
    }
}
