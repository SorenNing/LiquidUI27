import Foundation

enum LUI27MaterialMode: Int {
    case regular = 0
    case clear = 1
}

enum LUI27AppearanceMode: Int {
    case auto = 0
    case light = 1
    case dark = 2
}

@objc final class LUI27Config: NSObject {
    @objc static let shared = LUI27Config()
    private static let suiteName = "com.ning.liquidui27"
    static let changedNotification = Notification.Name("com.ning.liquidui27.configChanged")

    @objc var enabled: Bool = true
    @objc var materialMode: Int = LUI27MaterialMode.regular.rawValue
    @objc var appearanceMode: Int = LUI27AppearanceMode.auto.rawValue
    @objc var fingerGlowEnabled: Bool = true

    // Per-component toggles (all 10 @glass-hq/liquid-glass controls)
    @objc var tabBarEnabled: Bool = true
    @objc var switchEnabled: Bool = true
    @objc var sliderEnabled: Bool = true
    @objc var segmentedEnabled: Bool = true
    @objc var buttonToolbarEnabled: Bool = true
    @objc var menuEnabled: Bool = true
    @objc var surfaceEnabled: Bool = true
    @objc var progressiveBlurEnabled: Bool = true
    @objc var colorPickerEnabled: Bool = true

    private var token: Int32 = 0

    override init() {
        super.init()
        reload()
        let name = "com.ning.liquidui27/changed" as CFString
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let cfg = Unmanaged<LUI27Config>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async {
                    cfg.reload()
                    NotificationCenter.default.post(name: LUI27Config.changedNotification, object: nil)
                }
            },
            name,
            nil,
            .deliverImmediately
        )
    }

    @objc func reload() {
        let defaults = UserDefaults(suiteName: Self.suiteName)
        let dict = defaults?.dictionaryRepresentation() ?? [:]
        func boolVal(_ key: String, _ fallback: Bool) -> Bool {
            if let v = dict[key] as? Bool { return v }
            if let n = dict[key] as? NSNumber { return n.boolValue }
            return fallback
        }
        func intVal(_ key: String, _ fallback: Int) -> Int {
            if let v = dict[key] as? Int { return v }
            if let n = dict[key] as? NSNumber { return n.intValue }
            return fallback
        }
        enabled = boolVal("Enabled", true)
        materialMode = intVal("MaterialMode", LUI27MaterialMode.regular.rawValue)
        appearanceMode = intVal("AppearanceMode", LUI27AppearanceMode.auto.rawValue)
        fingerGlowEnabled = boolVal("FingerGlowEnabled", true)
        tabBarEnabled = boolVal("TabBarEnabled", true)
        switchEnabled = boolVal("SwitchEnabled", true)
        sliderEnabled = boolVal("SliderEnabled", true)
        segmentedEnabled = boolVal("SegmentedEnabled", true)
        buttonToolbarEnabled = boolVal("ButtonToolbarEnabled", true)
        menuEnabled = boolVal("MenuEnabled", true)
        surfaceEnabled = boolVal("SurfaceEnabled", true)
        progressiveBlurEnabled = boolVal("ProgressiveBlurEnabled", true)
        colorPickerEnabled = boolVal("ColorPickerEnabled", true)
    }
}
