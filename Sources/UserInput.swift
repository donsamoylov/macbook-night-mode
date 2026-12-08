import Foundation
import IOKit

// Касания клавиатуры, трекпада и мыши. По ним отличаем ручную правку яркости от системной:
// подстройки по освещению, пробуждения, гашения по простою.
enum UserInput {
    static var idleSeconds: Double? {
        let hid = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        defer { IOObjectRelease(hid) }
        guard hid != 0,
              let ns = IORegistryEntryCreateCFProperty(hid, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber else { return nil }
        return ns.doubleValue / 1e9
    }

    // Клавиша яркости и ползунок в Пункте управления — это тоже касание.
    static var isRecent: Bool { (idleSeconds ?? 0) < 2 }
}
