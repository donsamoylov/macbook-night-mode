import SwiftUI

// Google Material Symbols, bedtime (Apache 2.0): контур — режим выключен, заливка — включен.
func moon(filled: Bool, size: CGFloat = 18) -> NSImage {
    let path = filled
        ? "M524-40q-84 0-157.5-32t-128-86.5Q184-213 152-286.5T120-444q0-146 93-257.5T450-840q-18 99 11 193.5T561-481q71 71 165.5 100T920-370q-26 144-138 237T524-40Z"
        : "M524-40q-84 0-157.5-32t-128-86.5Q184-213 152-286.5T120-444q0-146 93-257.5T450-840q-18 99 11 193.5T561-481q71 71 165.5 100T920-370q-26 144-138 237T524-40Zm0-80q88 0 163-44t118-121q-86-8-163-43.5T504-425q-61-61-97-138t-43-163q-77 43-120.5 118.5T200-444q0 135 94.5 229.5T524-120Zm-20-305Z"
    let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" height=\"24\" viewBox=\"0 -960 960 960\" width=\"24\"><path d=\"\(path)\"/></svg>"
    let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
    image.size = NSSize(width: size, height: size)
    image.isTemplate = true
    return image
}

struct PanelView: View {
    @ObservedObject var night: NightMode
    @ObservedObject var keys: BrightnessKeys
    @ObservedObject var schedule: Schedule
    @ObservedObject var players: PlayerPause

    var body: some View {
        PanelContent(
            isOn: night.isOn, status: schedule.statusText(isOn: night.isOn), toggle: night.toggle,
            screen: ZoneSlider(title: "Screen", depth: NightMode.screenRange.upperBound, floor: Double(Screen.minimum),
                               isOn: night.isOn, level: night.screenLevel, system: night.screenSystem,
                               defaultLevel: $night.screenDefault,
                               setLevel: night.setScreenLevel, setSystem: night.setScreenSystem),
            keyboard: ZoneSlider(title: "Keyboard", depth: NightMode.keyboardRange.upperBound, floor: Double(Backlight.floorBrightness),
                                 isOn: night.isOn, level: night.keyboardLevel, system: night.keyboardSystem,
                                 defaultLevel: $night.keyboardDefault,
                                 setLevel: night.setKeyboardLevel, setSystem: night.setKeyboardSystem),
            turnOn: ScheduleRow(title: "Turn on", isScheduled: $schedule.turnsOn, minutes: $schedule.onMinutes),
            turnOff: ScheduleRow(title: "Turn off", isScheduled: $schedule.turnsOff, minutes: $schedule.offMinutes),
            pause: PauseRow(minutes: $players.minutes, status: players.statusText, progress: players.progress,
                            isRunning: players.isRunning, isLocking: players.isLocking,
                            start: players.start, stop: players.stop),
            keysActive: keys.isActive, allowKeys: keys.requestAccess)
    }
}

struct PanelContent: View {
    let isOn: Bool
    let status: String
    let toggle: () -> Void
    let screen: ZoneSlider
    let keyboard: ZoneSlider
    let turnOn: ScheduleRow
    let turnOff: ScheduleRow
    let pause: PauseRow
    let keysActive: Bool
    let allowKeys: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            PowerCard(isOn: isOn, status: status, action: toggle, pause: pause)
            if !keysActive { KeysWarning(allow: allowKeys) }
            VStack(spacing: 14) {
                screen
                keyboard
            }
            Divider()
            VStack(spacing: 8) {
                turnOn
                turnOff
            }
            HStack {
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

// Без разрешения F1 на минимуме гасит экран. Строка заметная: доступ теряется молча при обновлении.
private struct KeysWarning: View {
    let allow: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("No access to F1 and F2")
                    .font(.system(size: 12, weight: .medium))
                Text("The screen will blink")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Allow", action: allow)
                .controlSize(.small)
                .help("Opens Accessibility settings. Turn on Night Mode there.")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.14)))
    }
}

struct ScheduleRow: View {
    let title: String
    @Binding var isScheduled: Bool
    @Binding var minutes: Int

    private var time: Binding<Date> {
        Binding(get: { Schedule.date(minutes) }, set: { minutes = Schedule.minutes($0) })
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Picker(title, selection: $isScheduled) {
                Text("Manually").tag(false)
                Text("At").tag(true)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            if isScheduled {
                DatePicker(title, selection: time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.stepperField)
                    .labelsHidden()
                    .fixedSize()
                    .padding(.trailing, 4)
            }
        }
        .frame(height: 24)
    }
}

// Остановка плееров, живет на цветной кнопке режима, поэтому вся белая. До запуска дорожка — бегунок с минутами, во время отсчета — прогресс.
struct PauseRow: View {
    @Binding var minutes: Int
    let status: (Date) -> String
    let progress: (Date) -> Double?
    let isRunning: Bool
    let isLocking: Bool
    let start: () -> Void
    let stop: () -> Void

    private static let thumb: CGFloat = 20

    private var position: Double {
        let range = PlayerPause.range
        return Double(minutes - range.lowerBound) / Double(range.upperBound - range.lowerBound)
    }

    private func apply(_ raw: Double) {
        let range = PlayerPause.range, step = Double(PlayerPause.step)
        let value = Double(range.lowerBound) + min(max(raw, 0), 1) * Double(range.upperBound - range.lowerBound)
        minutes = Int((value / step).rounded() * step)
    }

    private var title: String { isLocking ? "Lock screen in" : "Stop players in" }

    var body: some View {
        // Раз в секунду: остаток и прогресс идут сами, пока панель открыта.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    main(status(context.date))
                    // Плееры остановлены: Play запускает таймер заново, Stop отменяет экран входа.
                    if isLocking || !isRunning { startButton }
                    if isRunning { stopButton }
                }
                track(progress(context.date))
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.16)))
        }
    }

    // Нажимается вся строка, как у большой кнопки.
    private func main(_ status: String) -> some View {
        Button(action: isRunning && !isLocking ? stop : start) {
            HStack(spacing: 10) {
                Image(systemName: isLocking ? "lock.fill" : "timer")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(status)
                        .font(.system(size: 12).monospacedDigit())
                        .opacity(0.8)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(status)
    }

    private var startButton: some View {
        button("play.fill", isLocking ? "Restart the timer" : "Start the timer",
               help: "Stops the players when it runs out and locks the screen 10 minutes later", action: start)
    }

    private var stopButton: some View {
        button("stop.fill", isLocking ? "Don't lock the screen" : "Stop the timer", action: stop)
    }

    private func button(_ symbol: String, _ title: String, help: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(Color.indigo)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(help.map { "\(title). \($0)." } ?? title)
        .accessibilityLabel(title)
    }

    private func track(_ progress: Double?) -> some View {
        GeometryReader { geo in
            let inset = PauseRow.thumb / 2
            let span = geo.size.width - PauseRow.thumb
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: span, height: 6)
                    .offset(x: inset, y: 8)
                Capsule()
                    .fill(Color.white.opacity(progress == nil ? 0.7 : 1))
                    .frame(width: span * (progress ?? position), height: 6)
                    .offset(x: inset, y: 8)
                if progress == nil {
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .frame(width: PauseRow.thumb, height: PauseRow.thumb)
                        .position(x: inset + span * position, y: 11)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                apply(Double(($0.location.x - inset) / span))
            })
            .allowsHitTesting(progress == nil)
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress == nil ? "Minutes until players stop" : "Timer progress")
        .accessibilityValue(progress.map { "\(Int($0 * 100))%" } ?? "\(minutes) minutes")
        .accessibilityAdjustableAction { direction in
            guard progress == nil else { return }
            let range = PlayerPause.range
            let next = minutes + (direction == .increment ? 1 : -1) * PlayerPause.step
            minutes = min(max(next, range.lowerBound), range.upperBound)
        }
    }
}

// Большая кнопка режима. Пока режим включен, внутри нее вторая такая же кнопка: таймер плееров.
private struct PowerCard: View {
    let isOn: Bool
    let status: String
    let action: () -> Void
    let pause: PauseRow
    @State private var isHovered = false

    private var fill: Color {
        isOn ? .indigo : .primary.opacity(isHovered ? 0.13 : 0.08)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 14) {
                    Image(nsImage: moon(filled: isOn, size: 30))
                        .renderingMode(.template)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Night Mode")
                            .font(.system(size: 15, weight: .semibold))
                        Text(status)
                            .font(.system(size: 13))
                            .opacity(0.8)
                    }
                    Spacer(minLength: 0)
                    PowerIndicator(isOn: isOn)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 76)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .onHover { isHovered = $0 }
            .accessibilityLabel("Night Mode")
            .accessibilityValue(status)
            if isOn {
                pause
                    .padding([.horizontal, .bottom], 8)
            }
        }
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(fill))
        .animation(.easeOut(duration: 0.18), value: isOn)
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct PowerIndicator: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? Color.white.opacity(0.3) : Color.primary.opacity(0.18))
            .frame(width: 46, height: 28)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .padding(3)
            }
    }
}

// Один бегунок на весь диапазон: слева ночная зона, справа системная, между ними системный минимум.
// Ночная зона доступна, только пока режим включен. Треугольник под дорожкой — уровень при включении.
struct ZoneSlider: View {
    let title: String
    let depth: Double
    let floor: Double
    let isOn: Bool
    let level: Double
    let system: Double
    @Binding var defaultLevel: Double
    let setLevel: (Double) -> Void
    let setSystem: (Double) -> Void
    @State private var isDraggingDefault = false

    private static let nightShare = 0.4
    private static let thumb: CGFloat = 20
    private static let height: CGFloat = 48
    private static let trackY: CGFloat = 11

    private var inNight: Bool { isOn && level > 0 }

    private func position(level: Double) -> Double { ZoneSlider.nightShare * (1 - min(level, depth) / depth) }

    private func position(system: Double) -> Double {
        ZoneSlider.nightShare + (1 - ZoneSlider.nightShare) * (min(max(system, floor), 1) - floor) / (1 - floor)
    }

    private var thumbPosition: Double { inNight ? position(level: level) : position(system: system) }

    private func percent(_ value: Double) -> Int { Int((value * 100).rounded()) }

    private var valueText: String {
        if isDraggingDefault { return "default −\(percent(defaultLevel))%" }
        if inNight { return "−\(percent(level))%" }
        return system <= floor + 0.002 ? "minimum" : "\(percent(system))%"
    }

    private func snapped(_ value: Double) -> Double { (value / 0.05).rounded() * 0.05 }

    private func apply(_ raw: Double) {
        let share = ZoneSlider.nightShare
        let p = min(max(raw, isOn ? 0 : share), 1)
        let night = p < share ? snapped(depth * (1 - p / share)) : 0
        if night > 0 {
            setLevel(night)
        } else {
            setSystem(floor + (max(p, share) - share) / (1 - share) * (1 - floor))
        }
    }

    private func applyDefault(_ raw: Double) {
        let share = ZoneSlider.nightShare
        defaultLevel = max(snapped(depth * (1 - min(max(raw, 0), share) / share)), 0.05)
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let inset = ZoneSlider.thumb / 2
                let span = geo.size.width - ZoneSlider.thumb
                let x = { (p: Double) -> CGFloat in inset + span * p }
                let value = { (location: CGFloat) -> Double in Double((location - inset) / span) }
                ZStack(alignment: .topLeading) {
                    track(x: x)
                    captions(x: x, width: geo.size.width)
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(height: ZoneSlider.thumb + 2)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { apply(value($0.location.x)) })
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .frame(width: ZoneSlider.thumb, height: ZoneSlider.thumb)
                        .position(x: x(thumbPosition), y: ZoneSlider.trackY)
                        .allowsHitTesting(false)
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: 26, height: 14)
                        .position(x: x(position(level: defaultLevel)), y: 28)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(title))
                            .onChanged {
                                isDraggingDefault = true
                                applyDefault(value($0.location.x))
                            }
                            .onEnded { _ in isDraggingDefault = false })
                        .help("Level Night Mode turns on at. Drag to change.")
                }
                .coordinateSpace(name: title)
            }
            .frame(height: ZoneSlider.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            apply(thumbPosition + (direction == .increment ? 0.05 : -0.05))
        }
    }

    private func track(x: @escaping (Double) -> CGFloat) -> some View {
        Canvas { context, _ in
            let share = ZoneSlider.nightShare
            let left = x(0), middle = x(share), right = x(1), thumbX = x(thumbPosition)
            let top = ZoneSlider.trackY - 3
            func bar(_ from: CGFloat, _ to: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: from, y: top, width: max(to - from, 0), height: 6), cornerRadius: 3)
            }
            let nightBar = bar(left, middle - 1)
            if isOn {
                context.fill(nightBar, with: .color(.indigo.opacity(0.25)))
                context.fill(bar(left, inNight ? thumbX : middle - 1), with: .color(.indigo))
            } else {
                context.fill(nightBar, with: .color(.primary.opacity(0.07)))
                context.drawLayer { layer in
                    layer.clip(to: nightBar)
                    for lineX in stride(from: left - 6, to: middle, by: 5) {
                        var line = Path()
                        line.move(to: CGPoint(x: lineX, y: top + 6))
                        line.addLine(to: CGPoint(x: lineX + 6, y: top))
                        layer.stroke(line, with: .color(.primary.opacity(0.28)), lineWidth: 1)
                    }
                }
            }
            context.fill(bar(middle + 1, right), with: .color(.primary.opacity(0.14)))
            if !inNight { context.fill(bar(middle + 1, thumbX), with: .color(.accentColor)) }
            context.fill(Path(CGRect(x: middle - 1, y: ZoneSlider.trackY - 8, width: 2, height: 16)), with: .color(.secondary))

            let markX = x(position(level: defaultLevel))
            var mark = Path()
            mark.move(to: CGPoint(x: markX, y: 23))
            mark.addLine(to: CGPoint(x: markX - 5, y: 32))
            mark.addLine(to: CGPoint(x: markX + 5, y: 32))
            mark.closeSubpath()
            context.fill(mark, with: .color(isOn ? .indigo : .secondary))
        }
    }

    private func captions(x: @escaping (Double) -> CGFloat, width: CGFloat) -> some View {
        let y: CGFloat = 41
        return ZStack {
            Text(isOn ? "Night on" : "Night off")
                .foregroundStyle(isOn ? Color.indigo : Color.secondary)
                .frame(width: 70, alignment: .leading)
                .position(x: 35, y: y)
            Text("min")
                .foregroundStyle(.secondary)
                .position(x: x(ZoneSlider.nightShare), y: y)
            Text("System")
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .trailing)
                .position(x: width - 35, y: y)
        }
        .font(.system(size: 10))
    }
}
