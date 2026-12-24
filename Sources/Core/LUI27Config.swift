import Foundation
import Darwin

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
    static let snapshotPath = "/var/mobile/Library/Accessibility/com.ning.liquidui27.plist"
    static let sandyProfileName = "LiquidUI27_ReadConfig"
    static let changedNotification = Notification.Name("com.ning.liquidui27.configChanged")

    private static var sandyApplied = false

    @objc var enabled: Bool = true
    @objc var materialMode: Int = LUI27MaterialMode.regular.rawValue
    @objc var appearanceMode: Int = LUI27AppearanceMode.auto.rawValue
    @objc var fingerGlowEnabled: Bool = true

    // Per-component toggles (all 10 @glass-hq/liquid-glass controls)
    @objc var tabBarEnabled: Bool = true
    @objc var tabBarStandaloneSearch: Bool = true
    @objc var tabBarAdaptiveWidth: Bool = false
    @objc var switchEnabled: Bool = true
    @objc var sliderEnabled: Bool = true
    @objc var segmentedEnabled: Bool = true
    @objc var buttonToolbarEnabled: Bool = true
    @objc var menuEnabled: Bool = true
    @objc var surfaceEnabled: Bool = true
    @objc var progressiveBlurEnabled: Bool = true
    @objc var colorPickerEnabled: Bool = true

    private static func applyLibSandyIfNeeded() {
        guard !sandyApplied else { return }
        sandyApplied = true
        typealias ApplyFn = @convention(c) (UnsafePointer<CChar>) -> Int32
        let paths = [
            "/usr/lib/libsandy.dylib",
            "/var/jb/usr/lib/libsandy.dylib",
            "/Library/Frameworks/libsandy.dylib"
        ]
        var sym: UnsafeMutableRawPointer? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "libSandy_applyProfile")
        if sym == nil {
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) {
                    if let s = dlsym(h, "libSandy_applyProfile") {
                        sym = s
                        break
                    }
                }
            }
        }
        if let sym {
            let fn = unsafeBitCast(sym, to: ApplyFn.self)
            _ = Self.sandyProfileName.withCString { fn($0) }
        }
    }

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
                    NG27TBReloadPreferences()
                    LGGlassSurface.refreshAllActive()
                }
            },
            name,
            nil,
            .deliverImmediately
        )
    }

    @objc func reload() {
        Self.applyLibSandyIfNeeded()

        var snapDict: [String: Any]? = nil
        if let data = try? Data(contentsOf: URL(fileURLWithPath: Self.snapshotPath)),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            snapDict = plist
        }

        let domain = Self.suiteName as CFString
        CFPreferencesAppSynchronize(domain)

        func rawVal(_ key: String) -> Any? {
            if let s = snapDict, let v = s[key] { return v }
            if let v = CFPreferencesCopyAppValue(key as CFString, domain) { return v }
            return nil
        }
        func boolVal(_ key: String, _ fallback: Bool) -> Bool {
            guard let v = rawVal(key) else { return fallback }
            if let b = v as? Bool { return b }
            if let n = v as? NSNumber { return n.boolValue }
            return fallback
        }
        func intVal(_ key: String, _ fallback: Int) -> Int {
            guard let v = rawVal(key) else { return fallback }
            if let i = v as? Int { return i }
            if let n = v as? NSNumber { return n.intValue }
            return fallback
        }

        enabled = boolVal("Enabled", true)
        materialMode = intVal("MaterialMode", LUI27MaterialMode.regular.rawValue)
        appearanceMode = intVal("AppearanceMode", LUI27AppearanceMode.auto.rawValue)
        fingerGlowEnabled = boolVal("FingerGlowEnabled", true)
        tabBarEnabled = boolVal("TabBarEnabled", true)
        tabBarStandaloneSearch = boolVal("TabBarStandaloneSearchEnabled", true)
        tabBarAdaptiveWidth = boolVal("TabBarAdaptiveWidthEnabled", false)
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
