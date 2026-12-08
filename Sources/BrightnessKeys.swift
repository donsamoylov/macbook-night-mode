import AppKit
import ApplicationServices
import os

// Нажатие от начала до конца либо наше, либо системное. Если система увидит нажатие без отпускания, она
// считает клавишу зажатой и дальше шагает сама: яркость уходит в ноль, и экран моргает без остановки.
struct KeyOwnership {
    private var owned: Set<Int> = []

    mutating func takes(key: Int, isDown: Bool, isRepeat: Bool, wanted: Bool) -> Bool {
        if isDown, !isRepeat {
            if wanted { owned.insert(key) } else { owned.remove(key) }
        }
        let mine = owned.contains(key)
        if !isDown { owned.remove(key) }
        return mine
    }
}

// Клавиши яркости в ночном режиме. Без перехвата «темнее» с нижнего шага гасит панель примерно на
// полсекунды, и отменить это нельзя: наша команда применяется только после системного перехода.
// Перехвату, который забирает нажатие себе, нужно разрешение «Универсальный доступ». Без разрешения
// следим за сдвигом яркости, см. NightMode.movedByHand.
final class BrightnessKeys: ObservableObject {
    private static let up = 2
    private static let down = 3
    private static let pressed = 0x0A
    private static let auxControlButtons: Int16 = 8
    private static let systemDefinedEvent = 14
    private static let askedKey = "askedBrightnessKeysAccess"
    private static let settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    private static let log = Logger(subsystem: "io.github.donsamoylov.nightmode", category: "keys")

    @Published private(set) var isActive = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var ownership = KeyOwnership()
    // Нужны ли нам сейчас нажатия.
    private let wants: () -> Bool
    // Шаг: «ярче» или нет, мелкий или обычный.
    private let step: (Bool, Bool) -> Void

    init(wants: @escaping () -> Bool, step: @escaping (Bool, Bool) -> Void) {
        self.wants = wants
        self.step = step
    }

    // Разрешение могут выдать и забрать в любой момент, поэтому проверяем все время.
    func start() {
        check()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
    }

    private func check() {
        guard let tap else {
            install()
            return
        }
        if AXIsProcessTrusted(), CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // Без разрешения перехват не работает, а оставленный может задерживать ввод.
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        isActive = false
        BrightnessKeys.log.notice("event tap removed, no access")
    }

    // Системный диалог появляется один раз. При повторном нажатии в настройках уже есть запись, но у сборки
    // без сертификата она действует только для той версии, которой выдана: переключатель включен, а доступа нет.
    // Поэтому снимаем свою запись, система заводит новую для этой сборки, и кнопка открывает нужный раздел настроек.
    func requestAccess() {
        let asked = UserDefaults.standard.bool(forKey: BrightnessKeys.askedKey)
        UserDefaults.standard.set(true, forKey: BrightnessKeys.askedKey)
        if asked { resetOwnEntry() }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        if asked, let url = URL(string: BrightnessKeys.settingsURL) { NSWorkspace.shared.open(url) }
    }

    private func resetOwnEntry() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", id]
        do {
            try reset.run()
            reset.waitUntilExit()
            BrightnessKeys.log.notice("reset the Accessibility entry, status \(reset.terminationStatus)")
        } catch {
            BrightnessKeys.log.error("could not reset the Accessibility entry")
        }
    }

    private func install() {
        guard AXIsProcessTrusted() else { return }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let keys = Unmanaged<BrightnessKeys>.fromOpaque(refcon!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = keys.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return keys.takes(event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: CGEventMask(1 << BrightnessKeys.systemDefinedEvent),
                                              callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            BrightnessKeys.log.error("could not create the event tap")
            return
        }
        tap = created
        source = CFMachPortCreateRunLoopSource(nil, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        isActive = true
        BrightnessKeys.log.notice("event tap installed")
    }

    private func takes(_ event: CGEvent) -> Bool {
        guard let e = NSEvent(cgEvent: event), e.subtype.rawValue == BrightnessKeys.auxControlButtons else { return false }
        let key = (e.data1 & 0xFFFF0000) >> 16
        guard key == BrightnessKeys.up || key == BrightnessKeys.down else { return false }
        let isDown = (e.data1 & 0xFF00) >> 8 == BrightnessKeys.pressed
        // С Control система меняет внешний экран, с одним Option или с Command открывает настройки.
        let flags = e.modifierFlags
        let fine = flags.contains([.option, .shift])
        let isPlain = !flags.contains(.control) && !flags.contains(.command) && (fine || !flags.contains(.option))
        let mine = ownership.takes(key: key, isDown: isDown, isRepeat: e.data1 & 1 == 1, wanted: isPlain && wants())
        // Сам шаг после возврата: пока обработчик перехвата занят, ждет весь ввод.
        if mine, isDown {
            DispatchQueue.main.async { [weak self] in self?.step(key == BrightnessKeys.up, fine) }
        }
        return mine
    }
}
