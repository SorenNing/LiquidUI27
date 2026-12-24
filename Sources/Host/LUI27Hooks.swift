import UIKit
import ObjectiveC.runtime

private enum LUI27Assoc {
    static var tabHostKey: UInt8 = 0
    static var switchHostKey: UInt8 = 0
    static var sliderHostKey: UInt8 = 0
    static var segHostKey: UInt8 = 0
    static var toolbarHostKey: UInt8 = 0
    static var navBlurKey: UInt8 = 0
    static var navBtnGlassKey: UInt8 = 0
    static var panelHostKey: UInt8 = 0
}

private func swizzle(_ cls: AnyClass, _ orig: Selector, _ repl: Selector) {
    guard let m1 = class_getInstanceMethod(cls, orig),
          let m2 = class_getInstanceMethod(cls, repl) else {
        LUI27Note("swizzle-miss", "\(NSStringFromClass(cls)).\(NSStringFromSelector(orig))")
        return
    }
    if class_addMethod(cls, orig, method_getImplementation(m2), method_getTypeEncoding(m2)) {
        class_replaceMethod(cls, repl, method_getImplementation(m1), method_getTypeEncoding(m1))
    } else {
        method_exchangeImplementations(m1, m2)
    }
    LUI27Note("swizzle-ok", "\(NSStringFromClass(cls)).\(NSStringFromSelector(orig))")
}

@objc(LUI27Bootstrap)
final class LUI27Bootstrap: NSObject {
    private static var didInstall = false

    @objc static func installAllHooks() {
        guard !didInstall else { return }
        didInstall = true

        // UITabBar is owned by TabBarHost/Host.m + Bridge.swift (QQ/WeChat/Photos/Phone/Files + anti-flash reveal)

        // UISwitch -> LGSwitch
        swizzle(UISwitch.self, #selector(UISwitch.layoutSubviews), #selector(UISwitch.lui27_layoutSubviews))
        swizzle(UISwitch.self, #selector(UISwitch.didMoveToWindow), #selector(UISwitch.lui27_didMoveToWindow))
        swizzle(UISwitch.self, #selector(UISwitch.setOn(_:animated:)), #selector(UISwitch.lui27_setOn(_:animated:)))

        // UISlider -> LGSlider
        swizzle(UISlider.self, #selector(UISlider.layoutSubviews), #selector(UISlider.lui27_layoutSubviews))
        swizzle(UISlider.self, #selector(UISlider.didMoveToWindow), #selector(UISlider.lui27_didMoveToWindow))
        swizzle(UISlider.self, #selector(UISlider.setValue(_:animated:)), #selector(UISlider.lui27_setValue(_:animated:)))

        // UISegmentedControl -> LGSegmentedControl
        swizzle(UISegmentedControl.self, #selector(UISegmentedControl.layoutSubviews), #selector(UISegmentedControl.lui27_layoutSubviews))
        swizzle(UISegmentedControl.self, #selector(UISegmentedControl.didMoveToWindow), #selector(UISegmentedControl.lui27_didMoveToWindow))
        swizzle(UISegmentedControl.self, NSSelectorFromString("setSelectedSegmentIndex:"), #selector(UISegmentedControl.lui27_setSelectedSegmentIndex(_:)))

        // UIToolbar -> LGToolbarGlassView
        swizzle(UIToolbar.self, #selector(UIToolbar.layoutSubviews), #selector(UIToolbar.lui27_layoutSubviews))
        swizzle(UIToolbar.self, #selector(UIToolbar.didMoveToWindow), #selector(UIToolbar.lui27_didMoveToWindow))

        // UINavigationBar -> LGProgressiveBlurView
        swizzle(UINavigationBar.self, #selector(UINavigationBar.layoutSubviews), #selector(UINavigationBar.lui27_layoutSubviews))
        swizzle(UINavigationBar.self, #selector(UINavigationBar.didMoveToWindow), #selector(UINavigationBar.lui27_didMoveToWindow))

        // GlassSurface / Menu / Popover / ColorPicker panels (each class MUST have its own unique replacement selector!)
        if let ctxCls = NSClassFromString("_UIContextMenuListView") {
            swizzle(ctxCls, #selector(UIView.didMoveToWindow), #selector(UIView.lui27_ctxMenuDidMoveToWindow))
            swizzle(ctxCls, #selector(UIView.layoutSubviews), #selector(UIView.lui27_ctxMenuLayoutSubviews))
        }
        if let popCls = NSClassFromString("_UIPopoverView") {
            swizzle(popCls, #selector(UIView.didMoveToWindow), #selector(UIView.lui27_popoverDidMoveToWindow))
            swizzle(popCls, #selector(UIView.layoutSubviews), #selector(UIView.lui27_popoverLayoutSubviews))
        }
        // Navigation bar & toolbar buttons are rendered via a single non-occluding LGToolbarGlassView host
        // placed strictly below _UINavigationBarContentView / _UIToolbarContentView (never inside _UIButtonBarButton).
        swizzle(UIAlertController.self, #selector(UIViewController.viewDidLayoutSubviews), #selector(UIAlertController.lui27_viewDidLayoutSubviews))
        if #available(iOS 14.0, *) {
            swizzle(UIColorPickerViewController.self, #selector(UIViewController.viewDidLayoutSubviews), #selector(UIColorPickerViewController.lui27_colorPickerLayout))
        }
    }
}

// MARK: - UITabBar -> LGTabBar

private extension UITabBar {
    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated { lui27_syncTabBar() }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated { lui27_syncTabBar() }
    }

    @objc func lui27_setItems(_ items: [UITabBarItem]?, animated: Bool) {
        lui27_setItems(items, animated: animated)
        MainActor.assumeIsolated { lui27_syncTabBar() }
    }

    @objc func lui27_setSelectedItem(_ item: UITabBarItem?) {
        lui27_setSelectedItem(item)
        MainActor.assumeIsolated { lui27_syncTabBar() }
    }

    @MainActor
    func lui27_syncTabBar() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.tabBarEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.tabHostKey) as? LGTabBar {
                existing.isHidden = true
            }
            for sub in subviews where !(sub is LGTabBar) { sub.alpha = 1.0 }
            return
        }
        guard let tabItems = items, !tabItems.isEmpty else { return }

        let bar: LGTabBar
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.tabHostKey) as? LGTabBar {
            bar = existing
        } else {
            bar = LGTabBar(frame: .zero)
            bar.ngExcludedBar = self
            bar.ngActivateNative = { [weak self] idx in
                guard let self, let all = self.items, all.indices.contains(idx) else { return nil }
                let item = all[idx]
                if let tbc = self.findTabBarController() {
                    tbc.selectedIndex = idx
                } else {
                    self.selectedItem = item
                    self.delegate?.tabBar?(self, didSelect: item)
                }
                return idx
            }
            addSubview(bar)
            objc_setAssociatedObject(self, &LUI27Assoc.tabHostKey, bar, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        // Hide native subviews while keeping bar hit-testable
        for sub in subviews where sub !== bar {
            sub.alpha = 0.0
            sub.isUserInteractionEnabled = false
        }
        clipsToBounds = false
        bar.isHidden = false
        bringSubviewToFront(bar)

        let padX: CGFloat = 16
        let h: CGFloat = 62
        let safeBottom = safeAreaInsets.bottom
        let availableH = max(h, bounds.height - safeBottom)
        let yPos = max(-8, (availableH - h) * 0.5)
        let targetFrame = CGRect(x: padX, y: yPos, width: max(120, bounds.width - padX * 2), height: h)
        if !bar.ngHostIsInteracting && bar.frame != targetFrame {
            bar.ngApplyHostFrame(targetFrame)
        }
        if bar.overrideUserInterfaceStyle != overrideUserInterfaceStyle {
            bar.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        }

        // Collect native UITabBarButton subviews sorted in logical order so system items (e.g. Phone app
        // Favorites/Recents/Contacts where UITabBarItem.image/title are nil) still get their real icon & title.
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let nativeButtons: [UIView] = subviews
            .filter { $0 !== bar && NSStringFromClass(type(of: $0)).contains("TabBarButton") }
            .sorted { isRTL ? ($0.frame.minX > $1.frame.minX) : ($0.frame.minX < $1.frame.minX) }

        func findImage(in root: UIView) -> UIImage? {
            if let iv = root as? UIImageView, let img = iv.image { return img }
            for c in root.subviews {
                if let img = findImage(in: c) { return img }
            }
            return nil
        }

        func findTitle(in root: UIView) -> String? {
            if let lbl = root as? UILabel, let t = lbl.text, !t.isEmpty {
                let cls = NSStringFromClass(type(of: lbl))
                if !cls.contains("Badge") { return t }
            }
            for c in root.subviews {
                let cls = NSStringFromClass(type(of: c))
                if cls.contains("Badge") { continue }
                if let t = findTitle(in: c) { return t }
            }
            return nil
        }

        let mapped: [LGTabBarItem] = tabItems.enumerated().map { idx, it in
            var iconImg = it.image
            var selImg = it.selectedImage
            var titleText = it.title
            if nativeButtons.indices.contains(idx) {
                let btn = nativeButtons[idx]
                if iconImg == nil { iconImg = findImage(in: btn) }
                if selImg == nil { selImg = iconImg }
                if titleText == nil || titleText?.isEmpty == true {
                    titleText = findTitle(in: btn)
                }
            }
            var lg = LGTabBarItem(
                icon: iconImg?.withRenderingMode(.alwaysTemplate),
                selectedIcon: (selImg ?? iconImg)?.withRenderingMode(.alwaysTemplate),
                title: titleText
            )
            lg.ngBadge = it.badgeValue
            lg.ngBadgeColor = it.badgeColor
            lg.ngEnabled = it.isEnabled
            return lg
        }
        let needsRebuild = bar.items.count != mapped.count || zip(bar.items, mapped).contains { a, b in
            a.title != b.title || a.ngBadge != b.ngBadge || a.ngEnabled != b.ngEnabled || a.icon !== b.icon || a.selectedIcon !== b.selectedIcon
        }
        if needsRebuild {
            bar.items = mapped
        }
        bar.selectedTintColor = tintColor ?? .systemBlue
        if let sel = selectedItem, let idx = tabItems.firstIndex(of: sel) {
            bar.ngApplySelection(idx)
        }
    }

    func findTabBarController() -> UITabBarController? {
        var r: UIResponder? = next
        while let cur = r {
            if let tbc = cur as? UITabBarController { return tbc }
            r = cur.next
        }
        return nil
    }
}

// MARK: - UISwitch -> LGSwitch

private extension UISwitch {
    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated { lui27_syncSwitch() }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated { lui27_syncSwitch() }
    }

    @objc func lui27_setOn(_ on: Bool, animated: Bool) {
        lui27_setOn(on, animated: animated)
        MainActor.assumeIsolated {
            if let lg = objc_getAssociatedObject(self, &LUI27Assoc.switchHostKey) as? LGSwitch {
                lg.setOn(on, animated: animated)
            }
        }
    }

    @MainActor
    func lui27_syncSwitch() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.switchEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.switchHostKey) as? LGSwitch {
                existing.isHidden = true
            }
            for sub in subviews where !(sub is LGSwitch) { sub.alpha = 1.0 }
            return
        }
        let lg: LGSwitch
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.switchHostKey) as? LGSwitch {
            lg = existing
        } else {
            lg = LGSwitch(frame: bounds)
            lg.setOn(isOn, animated: false)
            lg.onValueChanged = { [weak self] newOn in
                guard let self else { return }
                self.lui27_setOn(newOn, animated: false)
                self.sendActions(for: .valueChanged)
            }
            addSubview(lg)
            objc_setAssociatedObject(self, &LUI27Assoc.switchHostKey, lg, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        for sub in subviews where sub !== lg {
            sub.alpha = 0.0
            sub.isUserInteractionEnabled = false
        }
        lg.isHidden = false
        lg.isUserInteractionEnabled = isEnabled
        lg.onTintColor = onTintColor ?? .systemGreen
        lg.frame = bounds
        bringSubviewToFront(lg)
    }
}

// MARK: - UISlider -> LGSlider

private extension UISlider {
    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated { lui27_syncSlider() }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated { lui27_syncSlider() }
    }

    @objc func lui27_setValue(_ val: Float, animated: Bool) {
        lui27_setValue(val, animated: animated)
        MainActor.assumeIsolated {
            if let lg = objc_getAssociatedObject(self, &LUI27Assoc.sliderHostKey) as? LGSlider {
                let span = max(1e-5, maximumValue - minimumValue)
                lg.setValue((val - minimumValue) / span, animated: animated)
            }
        }
    }

    @MainActor
    func lui27_syncSlider() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.sliderEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.sliderHostKey) as? LGSlider {
                existing.isHidden = true
            }
            for sub in subviews where !(sub is LGSlider) { sub.alpha = 1.0 }
            return
        }
        let lg: LGSlider
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.sliderHostKey) as? LGSlider {
            lg = existing
        } else {
            lg = LGSlider(frame: bounds)
            let span = max(1e-5, maximumValue - minimumValue)
            lg.setValue((value - minimumValue) / span, animated: false)
            lg.onChange = { [weak self] norm in
                guard let self else { return }
                let real = self.minimumValue + norm * (self.maximumValue - self.minimumValue)
                self.lui27_setValue(real, animated: false)
                if self.isContinuous {
                    self.sendActions(for: .valueChanged)
                }
            }
            lg.onCommit = { [weak self] norm in
                guard let self else { return }
                let real = self.minimumValue + norm * (self.maximumValue - self.minimumValue)
                self.lui27_setValue(real, animated: false)
                self.sendActions(for: .valueChanged)
            }
            addSubview(lg)
            objc_setAssociatedObject(self, &LUI27Assoc.sliderHostKey, lg, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        for sub in subviews where sub !== lg {
            sub.alpha = 0.0
            sub.isUserInteractionEnabled = false
        }
        lg.isHidden = false
        lg.isUserInteractionEnabled = isEnabled
        lg.tintColorOverride = minimumTrackTintColor ?? tintColor ?? .systemBlue
        lg.frame = bounds
        bringSubviewToFront(lg)
    }
}

// MARK: - UISegmentedControl -> LGSegmentedControl

private extension UISegmentedControl {
    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated { lui27_syncSegmented() }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated { lui27_syncSegmented() }
    }

    @objc func lui27_setSelectedSegmentIndex(_ idx: Int) {
        lui27_setSelectedSegmentIndex(idx)
        MainActor.assumeIsolated {
            if let lg = objc_getAssociatedObject(self, &LUI27Assoc.segHostKey) as? LGSegmentedControl,
               idx >= 0, idx < numberOfSegments {
                lg.selectedIndex = idx
            }
        }
    }

    @MainActor
    func lui27_syncSegmented() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.segmentedEnabled, window != nil, !bounds.isEmpty, numberOfSegments > 0 else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.segHostKey) as? LGSegmentedControl {
                existing.isHidden = true
            }
            for sub in subviews where !(sub is LGSegmentedControl) { sub.alpha = 1.0 }
            return
        }
        let lg: LGSegmentedControl
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.segHostKey) as? LGSegmentedControl {
            lg = existing
        } else {
            lg = LGSegmentedControl(frame: bounds)
            lg.onSelect = { [weak self] idx in
                guard let self else { return }
                self.lui27_setSelectedSegmentIndex(idx)
                self.sendActions(for: .valueChanged)
            }
            addSubview(lg)
            objc_setAssociatedObject(self, &LUI27Assoc.segHostKey, lg, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        let curTitles = (0..<numberOfSegments).map { titleForSegment(at: $0) ?? "" }
        if lg.titles != curTitles {
            lg.titles = curTitles
        }
        if selectedSegmentIndex >= 0 && selectedSegmentIndex < curTitles.count {
            lg.selectedIndex = selectedSegmentIndex
        }
        for sub in subviews where sub !== lg {
            sub.alpha = 0.0
            sub.isUserInteractionEnabled = false
        }
        lg.isHidden = false
        lg.isUserInteractionEnabled = isEnabled
        lg.frame = bounds
        bringSubviewToFront(lg)
    }
}

// MARK: - UIToolbar -> LGToolbarGlassView

private extension UIToolbar {
    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated { lui27_syncToolbar() }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated { lui27_syncToolbar() }
    }

    @MainActor
    private func lui27_findNavController() -> UINavigationController? {
        var r: UIResponder? = next
        while let cur = r {
            if let nc = cur as? UINavigationController { return nc }
            if let vc = cur as? UIViewController, let nc = vc.navigationController { return nc }
            r = cur.next
        }
        return nil
    }

    @MainActor
    private func lui27_hideBarBackgrounds(_ hide: Bool) {
        for sub in subviews {
            let cls = NSStringFromClass(type(of: sub))
            if cls.contains("BarBackground") || cls.contains("BackgroundShadow") {
                sub.alpha = hide ? 0.0 : 1.0
                sub.isHidden = hide
            }
        }
    }

    @MainActor
    func lui27_syncToolbar() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.buttonToolbarEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.toolbarHostKey) as? LGToolbarGlassView {
                existing.isHidden = true
            }
            lui27_hideBarBackgrounds(false)
            return
        }
        let contentView = subviews.first(where: { NSStringFromClass(type(of: $0)).contains("ToolbarContentView") }) ?? self
        let tv: LGToolbarGlassView
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.toolbarHostKey) as? LGToolbarGlassView {
            tv = existing
        } else {
            tv = LGToolbarGlassView(kind: .toolbar)
            tv.excludedBar = self
            tv.onPeriodicResync = { [weak self] in
                self?.lui27_syncToolbar()
            }
            objc_setAssociatedObject(self, &LUI27Assoc.toolbarHostKey, tv, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        if let coord = lui27_findNavController()?.transitionCoordinator {
            tv.setTransitionSuspended(true)
            coord.animate(alongsideTransition: nil) { [weak self, weak tv] _ in
                MainActor.assumeIsolated {
                    tv?.setTransitionSuspended(false)
                    self?.lui27_syncToolbar()
                }
            }
            return
        }
        tv.setTransitionSuspended(false)

        if contentView !== self {
            if tv.superview !== self {
                insertSubview(tv, belowSubview: contentView)
            } else if let tvIdx = subviews.firstIndex(of: tv), let cvIdx = subviews.firstIndex(of: contentView), tvIdx > cvIdx {
                insertSubview(tv, belowSubview: contentView)
            }
        } else if tv.superview !== self {
            insertSubview(tv, at: 0)
        } else if subviews.first !== tv {
            sendSubviewToBack(tv)
        }
        lui27_hideBarBackgrounds(true)

        let targetFrame: CGRect
        if contentView !== self && !contentView.frame.isEmpty {
            targetFrame = contentView.frame
        } else {
            targetFrame = CGRect(x: 0, y: 0, width: bounds.width, height: max(44, bounds.height - safeAreaInsets.bottom))
        }
        if tv.frame != targetFrame {
            tv.frame = targetFrame
        }
        let pills = LGToolbarGlassView.computePillRects(in: contentView, hostSpace: tv, kind: .toolbar)
        tv.updatePillRects(pills)
    }
}

// MARK: - UINavigationBar -> LGProgressiveBlurView & LGToolbarGlassView (NavBar Buttons)

private extension UINavigationBar {
    @MainActor
    private func lui27_findNavController() -> UINavigationController? {
        var r: UIResponder? = next
        while let cur = r {
            if let nc = cur as? UINavigationController { return nc }
            if let vc = cur as? UIViewController, let nc = vc.navigationController { return nc }
            r = cur.next
        }
        return nil
    }

    @objc func lui27_didMoveToWindow() {
        lui27_didMoveToWindow()
        MainActor.assumeIsolated {
            lui27_syncNavBlur()
            lui27_syncNavBarButtons()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.lui27_syncNavBarButtons()
            }
        }
    }

    @objc func lui27_layoutSubviews() {
        lui27_layoutSubviews()
        MainActor.assumeIsolated {
            lui27_syncNavBlur()
            lui27_syncNavBarButtons()
        }
    }

    @MainActor
    func lui27_syncNavBlur() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.progressiveBlurEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.navBlurKey) as? LGProgressiveBlurView {
                existing.isHidden = true
            }
            for sub in subviews where NSStringFromClass(type(of: sub)).contains("BarBackground") {
                sub.alpha = 1.0
            }
            return
        }
        let pb: LGProgressiveBlurView
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.navBlurKey) as? LGProgressiveBlurView {
            pb = existing
        } else {
            pb = LGProgressiveBlurView(frame: .zero)
            pb.edge = .top
            insertSubview(pb, at: 0)
            objc_setAssociatedObject(self, &LUI27Assoc.navBlurKey, pb, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        for sub in subviews where NSStringFromClass(type(of: sub)).contains("BarBackground") {
            sub.alpha = 0.0
        }
        let topPad = window?.safeAreaInsets.top ?? 0
        pb.isHidden = false
        pb.frame = CGRect(x: 0, y: -topPad, width: bounds.width, height: bounds.height + topPad + 14)
    }

    @MainActor
    func lui27_syncNavBarButtons() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.buttonToolbarEnabled, window != nil, !bounds.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.navBtnGlassKey) as? LGToolbarGlassView {
                existing.isHidden = true
            }
            return
        }
        guard let contentView = subviews.first(where: { NSStringFromClass(type(of: $0)).contains("NavigationBarContentView") }),
              !contentView.isHidden, contentView.alpha > 0.05, !contentView.frame.isEmpty else {
            if let existing = objc_getAssociatedObject(self, &LUI27Assoc.navBtnGlassKey) as? LGToolbarGlassView {
                existing.isHidden = true
            }
            return
        }
        let host: LGToolbarGlassView
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.navBtnGlassKey) as? LGToolbarGlassView {
            host = existing
        } else {
            host = LGToolbarGlassView(kind: .navigationBar)
            host.excludedBar = self
            host.onPeriodicResync = { [weak self] in
                self?.lui27_syncNavBarButtons()
            }
            objc_setAssociatedObject(self, &LUI27Assoc.navBtnGlassKey, host, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        // Cleanly hide glass capsules during interactive swipe-back / push transitions so they never ghost or flicker
        if let coord = lui27_findNavController()?.transitionCoordinator {
            host.setTransitionSuspended(true)
            coord.animate(alongsideTransition: nil) { [weak self, weak host] _ in
                MainActor.assumeIsolated {
                    host?.setTransitionSuspended(false)
                    self?.lui27_syncNavBarButtons()
                }
            }
            return
        }
        host.setTransitionSuspended(false)

        // Strictly keep glass host BELOW _UINavigationBarContentView so titles, icons & back arrows are NEVER covered
        if host.superview !== self {
            insertSubview(host, belowSubview: contentView)
        } else if let hIdx = subviews.firstIndex(of: host), let cIdx = subviews.firstIndex(of: contentView), hIdx > cIdx {
            insertSubview(host, belowSubview: contentView)
        }
        if host.frame != contentView.frame {
            host.frame = contentView.frame
        }
        let largeTitleVisible = LGToolbarGlassView.hasVisibleLargeTitle(in: self)
        let pills = LGToolbarGlassView.computePillRects(
            in: contentView,
            hostSpace: host,
            kind: .navigationBar,
            suppressInlineTitle: largeTitleVisible
        )
        host.updatePillRects(pills)
    }
}

// MARK: - Menu / Popover / Alert / ColorPicker -> LGGlassPanelView

private extension UIView {

    @objc func lui27_ctxMenuDidMoveToWindow() {
        lui27_ctxMenuDidMoveToWindow()
        MainActor.assumeIsolated { lui27_handlePanelMoveToWindow() }
    }

    @objc func lui27_ctxMenuLayoutSubviews() {
        lui27_ctxMenuLayoutSubviews()
        MainActor.assumeIsolated { lui27_handlePanelLayout() }
    }

    @objc func lui27_popoverDidMoveToWindow() {
        lui27_popoverDidMoveToWindow()
        MainActor.assumeIsolated { lui27_handlePanelMoveToWindow() }
    }

    @objc func lui27_popoverLayoutSubviews() {
        lui27_popoverLayoutSubviews()
        MainActor.assumeIsolated { lui27_handlePanelLayout() }
    }

    @MainActor
    private func lui27_handlePanelMoveToWindow() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.menuEnabled, window != nil, !bounds.isEmpty else { return }
        let rad = max(13.0, layer.cornerRadius)
        let panel = ensureGlassPanel(radius: rad)
        hideNativeBackdropViews(except: panel, depth: 3)
        panel.frame = bounds
        panel.playOpenAnimation()
    }

    @MainActor
    private func lui27_handlePanelLayout() {
        let cfg = LUI27Config.shared
        guard cfg.enabled, cfg.menuEnabled, window != nil, !bounds.isEmpty else { return }
        let rad = max(13.0, layer.cornerRadius)
        let panel = ensureGlassPanel(radius: rad)
        hideNativeBackdropViews(except: panel, depth: 3)
        panel.frame = bounds
    }

    @MainActor
    func hideNativeBackdropViews(except panel: UIView, depth: Int) {
        guard depth > 0 else { return }
        if backgroundColor != nil && backgroundColor != .clear {
            backgroundColor = .clear
        }
        for sub in subviews {
            if sub === panel || sub is LGGlassPanelView || sub is LGGlassSurface { continue }
            let clsName = NSStringFromClass(type(of: sub))
            if sub is UIVisualEffectView ||
               clsName.contains("Backdrop") ||
               clsName.contains("Background") ||
               clsName.contains("CutoutShadow") {
                sub.alpha = 0.0
            } else if clsName.contains("Container") || clsName.contains("Content") || clsName.contains("Platter") {
                sub.hideNativeBackdropViews(except: panel, depth: depth - 1)
            }
        }
    }

    @MainActor
    func ensureGlassPanel(radius: CGFloat) -> LGGlassPanelView {
        if let existing = objc_getAssociatedObject(self, &LUI27Assoc.panelHostKey) as? LGGlassPanelView {
            return existing
        }
        LUI27Note("attach-panel", "\(NSStringFromClass(type(of: self))) frame=\(NSCoder.string(for: bounds)) r=\(radius)")
        let panel = LGGlassPanelView(frame: bounds)
        panel.cornerRadiusPt = radius
        panel.excludedHost = self
        insertSubview(panel, at: 0)
        objc_setAssociatedObject(self, &LUI27Assoc.panelHostKey, panel, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return panel
    }
}

private extension UIAlertController {
    @objc func lui27_viewDidLayoutSubviews() {
        lui27_viewDidLayoutSubviews()
        MainActor.assumeIsolated {
            let cfg = LUI27Config.shared
            guard cfg.enabled, cfg.surfaceEnabled, view.window != nil, !view.bounds.isEmpty else { return }
            let panel = view.ensureGlassPanel(radius: preferredStyle == .actionSheet ? 22.0 : 28.0)
            view.hideNativeBackdropViews(except: panel, depth: 4)
            panel.frame = view.bounds
        }
    }
}

@available(iOS 14.0, *)
private extension UIColorPickerViewController {
    @objc func lui27_colorPickerLayout() {
        lui27_colorPickerLayout()
        MainActor.assumeIsolated {
            let cfg = LUI27Config.shared
            guard cfg.enabled, cfg.colorPickerEnabled, view.window != nil, !view.bounds.isEmpty else { return }
            let panel = view.ensureGlassPanel(radius: 26.0)
            view.hideNativeBackdropViews(except: panel, depth: 3)
            panel.frame = view.bounds
        }
    }
}
