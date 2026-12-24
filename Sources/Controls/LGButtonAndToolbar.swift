import UIKit
import QuartzCore
import ObjectiveC.runtime

/// 1:1 @glass-hq/liquid-glass GlassButton + GlassToolbar + GlassGroup
/// Uses LGFlex (elastic press/tilt + finger light) + LGGlassSurface.
@MainActor
final class LGGlassButton: UIView {
    private let glassView = LGGlassSurface(frame: .zero)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let flex = LGFlex()
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var isPressedState = false

    var onActivate: (() -> Void)?
    var standaloneGlass: Bool = true {
        didSet { glassView.isHidden = !standaloneGlass }
    }
    var onFlexChanged: ((CGRect, LGFingerLight?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        glassView.cornerRadiusValue = -1
        addSubview(glassView)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        titleLabel.isHidden = true
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
    }

    func configure(icon: UIImage?, title: String?, tint: UIColor) {
        iconView.image = icon?.withRenderingMode(.alwaysTemplate)
        iconView.tintColor = tint
        iconView.isHidden = (icon == nil)
        titleLabel.text = title
        titleLabel.textColor = tint
        titleLabel.isHidden = (title == nil || title?.isEmpty == true)
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && standaloneGlass {
            glassView.invalidateBackdrop()
        } else {
            displayLink?.isPaused = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        let w = bounds.width
        let h = bounds.height
        if !iconView.isHidden && titleLabel.isHidden {
            let s = min(24.0, min(w, h) * 0.48)
            iconView.frame = CGRect(x: (w - s) * 0.5, y: (h - s) * 0.5, width: s, height: s)
        } else if !titleLabel.isHidden && iconView.isHidden {
            titleLabel.frame = bounds.insetBy(dx: 12, dy: 0)
        } else {
            let s: CGFloat = 18
            iconView.frame = CGRect(x: 12, y: (h - s) * 0.5, width: s, height: s)
            titleLabel.frame = CGRect(x: 34, y: 0, width: max(0, w - 46), height: h)
        }
        if standaloneGlass {
            DispatchQueue.main.async { [weak self] in
                self?.glassView.renderFrame(forceCapture: false)
            }
        }
    }

    private func setPressed(_ pressed: Bool) {
        if isPressedState == pressed { return }
        isPressedState = pressed
        UIView.animate(withDuration: pressed ? 0.1 : 0.4, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.iconView.alpha = pressed ? 0.6 : 1.0
            self.titleLabel.alpha = pressed ? 0.6 : 1.0
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isUserInteractionEnabled, let touch = touches.first else { return }
        setPressed(true)
        let pt = touch.location(in: self)
        flex.press(at: pt, width: Float(bounds.width), height: Float(bounds.height),
                   reducedMotion: UIAccessibility.isReduceMotionEnabled)
        ensureAnimating()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        flex.move(at: touch.location(in: self), reducedMotion: UIAccessibility.isReduceMotionEnabled)
        ensureAnimating()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        setPressed(false)
        flex.release()
        ensureAnimating()
        if let pt = touches.first?.location(in: self), bounds.insetBy(dx: -12, dy: -12).contains(pt) {
            onActivate?()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        setPressed(false)
        flex.release()
        ensureAnimating()
    }

    private func ensureAnimating() {
        guard window != nil else { return }
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(onTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            lastTimestamp = 0
        }
        displayLink?.isPaused = false
    }

    @objc private func onTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt: Float = lastTimestamp > 0 ? Float(min(0.05, max(1.0 / 240.0, now - lastTimestamp))) : (1.0 / 60.0)
        lastTimestamp = now
        let moving = flex.step(dt)
        if standaloneGlass {
            glassView.stretchScale = CGPoint(x: CGFloat(flex.scaleX.value), y: CGFloat(flex.scaleY.value))
            glassView.shapeOffset = CGPoint(x: CGFloat(flex.x.value), y: CGFloat(flex.y.value))
            glassView.fingerLight = flex.light
            glassView.renderFrame(forceCapture: false)
        } else {
            let w = bounds.width * CGFloat(flex.scaleX.value)
            let h = bounds.height * CGFloat(flex.scaleY.value)
            let r = CGRect(x: bounds.midX + CGFloat(flex.x.value) - w * 0.5,
                           y: bounds.midY + CGFloat(flex.y.value) - h * 0.5,
                           width: w, height: h)
            onFlexChanged?(r, flex.light)
        }
        if !moving {
            displayLink?.isPaused = true
        }
    }
}

private var kLGAppliedTxKey: UInt8 = 0

/// 1:1 iOS 26/27 & @glass-hq/liquid-glass NavigationBar / Toolbar glass pill host.
/// - Strictly placed BELOW `_UINavigationBarContentView` / `_UIToolbarContentView` (zero text occlusion).
/// - Live scroll-aware backdrop refresh so scrolling content flows cleanly through the glass with zero stale ghosting.
/// - Cleanly hides during interactive swipe-back / push transitions to eliminate flickering & ghost capsules.
/// - Exact iOS 27 sizing & grouping: generous 44pt buttons, centered inline title pill only when title text is genuinely visible,
///   text toolbar items always standalone, adjacent right-side icon pairs merged, and 4-5 icon toolbars clustered cleanly at center.
@MainActor
final class LGToolbarGlassView: UIView {
    enum BarKind {
        case navigationBar
        case toolbar
    }

    private let glassView = LGGlassSurface(frame: .zero)
    private var lastRenderedShapes: [CGRect] = []
    private var lastRenderStamp: CFTimeInterval = 0
    private var lastResyncStamp: CFTimeInterval = 0
    private var scrollActiveUntil: CFTimeInterval = 0
    private var renderScheduled = false
    private var displayLink: CADisplayLink?
    private var isSuspendedForTransition = false

    let barKind: BarKind
    weak var excludedBar: UIView? {
        didSet { glassView.excludedBar = excludedBar }
    }
    var onPeriodicResync: (() -> Void)?

    init(kind: BarKind = .toolbar) {
        self.barKind = kind
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        isUserInteractionEnabled = false

        glassView.cornerRadiusValue = -1
        glassView.mergeSmoothing = 4.0
        addSubview(glassView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLinkIfNeeded()
            scheduleRender(forceCapture: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
                guard let self, self.window != nil else { return }
                self.onPeriodicResync?()
                if !self.isHidden && !self.isSuspendedForTransition {
                    self.scheduleRender(forceCapture: true)
                }
            }
        } else {
            displayLink?.isPaused = true
            glassView.pauseRendering()
        }
    }

    private func startDisplayLinkIfNeeded() {
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(onTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = false
    }

    @objc private func onTick(_ link: CADisplayLink) {
        guard window != nil else {
            displayLink?.isPaused = true
            return
        }
        let now = CACurrentMediaTime()
        // Lightweight resync of navigation bar title visibility / transitions every 0.12s;
        // live 120Hz zero-residue backdrop rendering is driven globally by LGGlobalBackdropLoop inside LGGlassSurface.
        if now - lastResyncStamp >= 0.12 {
            lastResyncStamp = now
            onPeriodicResync?()
        }
    }

    func setTransitionSuspended(_ suspended: Bool) {
        guard isSuspendedForTransition != suspended else { return }
        isSuspendedForTransition = suspended
        if suspended {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            alpha = 0.0
            CATransaction.commit()
        } else {
            onPeriodicResync?()
            scheduleRender(forceCapture: true)
            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.alpha = 1.0
            }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            scheduleRender(forceCapture: true)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
    }

    /// Update all pill rectangles (in `self` coordinates) for the bar's visible buttons/title/groups.
    func updatePillRects(_ rects: [CGRect]) {
        if rects.isEmpty {
            isHidden = true
            glassView.isHidden = true
            lastRenderedShapes = []
            return
        }

        let changed = rects.count != lastRenderedShapes.count || zip(rects, lastRenderedShapes).contains { a, b in
            abs(a.minX - b.minX) > 0.5 || abs(a.minY - b.minY) > 0.5 ||
            abs(a.width - b.width) > 0.5 || abs(a.height - b.height) > 0.5
        }
        lastRenderedShapes = rects

        isHidden = false
        glassView.isHidden = false
        glassView.frame = bounds
        glassView.mergeShapes = rects.map { ($0, $0.height * 0.5) }
        glassView.mergeSmoothing = 4.0

        if changed && !isSuspendedForTransition {
            scheduleRender(forceCapture: true)
        }
    }

    private func scheduleRender(forceCapture: Bool) {
        if renderScheduled && !forceCapture { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            guard self.window != nil, !self.isHidden, !self.isSuspendedForTransition,
                  !self.bounds.isEmpty, !self.glassView.mergeShapes.isEmpty else { return }
            self.lastRenderStamp = CACurrentMediaTime()
            self.glassView.renderFrame(forceCapture: forceCapture)
        }
    }

    func refresh() {
        scheduleRender(forceCapture: true)
    }

    // MARK: - Strict Visibility & Content Measurement

    private static func isEffectivelyVisible(_ view: UIView, upTo stopAt: UIView, minAlpha: CGFloat = 0.20) -> Bool {
        var cur: UIView? = view
        while let v = cur {
            if v.isHidden || v.alpha <= minAlpha || CGFloat(v.layer.opacity) <= minAlpha { return false }
            if let pres = v.layer.presentation(), CGFloat(pres.opacity) <= minAlpha { return false }
            if v === stopAt { break }
            cur = v.superview
        }
        return true
    }

    private static func labelHasVisibleText(_ lbl: UILabel) -> Bool {
        guard let txt = lbl.text, !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !lbl.bounds.isEmpty else { return false }
        if let tc = lbl.textColor {
            let resolved = tc.resolvedColor(with: lbl.traitCollection)
            if resolved.cgColor.alpha <= 0.15 { return false }
        }
        if let attr = lbl.attributedText, attr.length > 0 {
            if let fg = attr.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor {
                if fg.resolvedColor(with: lbl.traitCollection).cgColor.alpha <= 0.15 { return false }
            }
        }
        return true
    }

    /// Checks whether a UINavigationBar currently has an expanded, visible large title (e.g. Settings / Notes).
    /// When the large title is visible, UIKit keeps an invisible inline title label/control in the top row —
    /// we must NEVER draw an empty centered glass pill while the large title is expanded.
    static func hasVisibleLargeTitle(in navBar: UINavigationBar) -> Bool {
        for sub in navBar.subviews {
            let cls = NSStringFromClass(type(of: sub))
            if cls.contains("LargeTitleView") {
                if !sub.isHidden && sub.alpha > 0.20 && sub.layer.opacity > 0.20 && sub.frame.height > 20 {
                    if hasVisibleLabelDescendant(in: sub, upTo: sub) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func hasVisibleLabelDescendant(in root: UIView, upTo stopAt: UIView, depth: Int = 0) -> Bool {
        if depth > 5 { return false }
        for sub in root.subviews {
            guard isEffectivelyVisible(sub, upTo: stopAt, minAlpha: 0.20) else { continue }
            if let lbl = sub as? UILabel, labelHasVisibleText(lbl) {
                return true
            }
            if hasVisibleLabelDescendant(in: sub, upTo: stopAt, depth: depth + 1) {
                return true
            }
        }
        return false
    }

    struct VisualMeasurement {
        var rect: CGRect
        var hasText: Bool
        var hasImage: Bool
    }

    /// Measures tight rendered content (images + fitted label text) inside a button or title view.
    /// `allowFallback`: MUST be false for title candidates so empty invisible title containers never draw empty pills.
    static func measureVisualContent(
        of view: UIView,
        in targetSpace: UIView,
        stopAt: UIView,
        allowFallback: Bool,
        depth: Int = 0
    ) -> VisualMeasurement {
        guard isEffectivelyVisible(view, upTo: stopAt, minAlpha: 0.20) else {
            return VisualMeasurement(rect: .null, hasText: false, hasImage: false)
        }
        let cls = NSStringFromClass(type(of: view))
        if cls.contains("Background") || cls.contains("Backdrop") || cls.contains("Shadow") || cls.contains("VisualEffect") {
            return VisualMeasurement(rect: .null, hasText: false, hasImage: false)
        }
        if let imgView = view as? UIImageView, imgView.image != nil, !imgView.bounds.isEmpty {
            let r = imgView.convert(imgView.bounds, to: targetSpace)
            return VisualMeasurement(rect: r, hasText: false, hasImage: true)
        }
        if let lbl = view as? UILabel {
            guard labelHasVisibleText(lbl) else {
                return VisualMeasurement(rect: .null, hasText: false, hasImage: false)
            }
            let textSize = lbl.sizeThatFits(CGSize(width: lbl.bounds.width, height: max(lbl.bounds.height, 44)))
            let w = min(lbl.bounds.width, max(textSize.width, 8.0))
            let h = min(lbl.bounds.height, max(textSize.height, 12.0))
            let x: CGFloat
            switch lbl.textAlignment {
            case .right: x = lbl.bounds.maxX - w
            case .center: x = (lbl.bounds.width - w) * 0.5
            default: x = lbl.bounds.minX
            }
            let r = CGRect(x: x, y: (lbl.bounds.height - h) * 0.5, width: w, height: h)
            return VisualMeasurement(rect: lbl.convert(r, to: targetSpace), hasText: true, hasImage: false)
        }
        var acc = CGRect.null
        var hasText = false
        var hasImage = false
        if depth < 7 {
            for sub in view.subviews {
                let m = measureVisualContent(of: sub, in: targetSpace, stopAt: stopAt, allowFallback: allowFallback, depth: depth + 1)
                if !m.rect.isNull && !m.rect.isEmpty {
                    acc = acc.isNull ? m.rect : acc.union(m.rect)
                    if m.hasText { hasText = true }
                    if m.hasImage { hasImage = true }
                }
            }
        }
        if acc.isNull && allowFallback && (view is UIControl || cls.contains("Button") || cls.contains("Hosting") || cls.contains("SwiftUI")) {
            let f = view.convert(view.bounds, to: targetSpace)
            if f.width >= 8 && f.height >= 8 && f.width <= 180 {
                return VisualMeasurement(rect: f, hasText: false, hasImage: true)
            }
        }
        return VisualMeasurement(rect: acc, hasText: hasText, hasImage: hasImage)
    }

    /// Suppresses legacy opaque/gray pill UIVisualEffectView backgrounds inside custom bar buttons
    /// (e.g. Photos "Select" / "..." / "Select All" / "Cancel") without touching any icons or labels.
    static func suppressLegacyPillBackdrop(in button: UIView, depth: Int = 0) {
        if depth > 4 { return }
        for sub in button.subviews {
            if sub is UIImageView || sub is UILabel || sub is LGGlassSurface || sub is LGToolbarGlassView {
                continue
            }
            if sub is UIVisualEffectView {
                if sub.bounds.height <= 48 && sub.bounds.width <= 200 && sub.subviews.allSatisfy({ !($0 is UILabel) && !($0 is UIImageView) }) {
                    sub.alpha = 0.0
                }
                continue
            }
            let cls = NSStringFromClass(type(of: sub))
            if cls.contains("Platter") || cls.contains("Pill") || cls.contains("BackgroundView") {
                if sub.bounds.height <= 48 && sub.bounds.width <= 200 {
                    sub.backgroundColor = .clear
                }
            }
            suppressLegacyPillBackdrop(in: sub, depth: depth + 1)
        }
    }

    private static func appliedTx(for view: UIView) -> CGFloat {
        (objc_getAssociatedObject(view, &kLGAppliedTxKey) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
    }

    private static func setAppliedTx(_ tx: CGFloat, for view: UIView) {
        let prev = appliedTx(for: view)
        if abs(prev - tx) < 0.25 { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.transform = (abs(tx) < 0.25) ? .identity : CGAffineTransform(translationX: tx, y: 0)
        CATransaction.commit()
        objc_setAssociatedObject(view, &kLGAppliedTxKey, NSNumber(value: Double(tx)), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    // MARK: - iOS 27 NavigationBar & Toolbar Pill Layout

    static func computePillRects(
        in contentView: UIView,
        hostSpace: UIView,
        kind: BarKind,
        suppressInlineTitle: Bool = false
    ) -> [CGRect] {
        let hostW = hostSpace.bounds.width
        let hostH = hostSpace.bounds.height
        guard hostW >= 80, hostH >= 28 else { return [] }

        var rawButtonViews: [UIView] = []
        var titleViews: [UIView] = []
        var seenButtons = Set<ObjectIdentifier>()
        var seenTitles = Set<ObjectIdentifier>()

        func addButton(_ v: UIView) {
            let id = ObjectIdentifier(v)
            guard !seenButtons.contains(id) else { return }
            guard isEffectivelyVisible(v, upTo: contentView, minAlpha: 0.25) else { return }
            if v is LGGlassSurface || v is LGToolbarGlassView || v is LGSegmentedControl || v is UISegmentedControl || v is UISearchBar || v is UITextField {
                return
            }
            let f = v.convert(v.bounds, to: hostSpace)
            guard f.width >= 6, f.height >= 6, f.width <= hostW * 0.72 else { return }
            guard f.maxY > 0, f.minY < hostH else { return }
            seenButtons.insert(id)
            rawButtonViews.append(v)
        }

        func containsInteractiveControl(_ view: UIView, depth: Int = 0) -> Bool {
            if view is UISegmentedControl || view is LGSegmentedControl ||
               view is UISwitch || view is LGSwitch ||
               view is UISlider || view is LGSlider ||
               view is UISearchBar || view is UITextField {
                return true
            }
            if depth >= 4 { return false }
            for sub in view.subviews {
                if containsInteractiveControl(sub, depth: depth + 1) { return true }
            }
            return false
        }

        func addTitle(_ v: UIView) {
            let id = ObjectIdentifier(v)
            guard !seenTitles.contains(id) else { return }
            guard isEffectivelyVisible(v, upTo: contentView, minAlpha: 0.25) else { return }
            // Never wrap an interactive titleView (e.g. Phone Recents UISegmentedControl "所有通话 | 未接来电") in a title pill
            if containsInteractiveControl(v) { return }
            let f = v.convert(v.bounds, to: hostSpace)
            guard f.width >= 8, f.height >= 8, f.maxY > 0, f.minY < hostH else { return }
            seenTitles.insert(id)
            titleViews.append(v)
        }

        func scan(_ root: UIView, depth: Int) {
            if depth > 5 { return }
            for sub in root.subviews {
                guard isEffectivelyVisible(sub, upTo: contentView, minAlpha: 0.25) else { continue }
                if sub is LGGlassSurface || sub is LGToolbarGlassView || sub is LGProgressiveBlurView { continue }
                let cls = NSStringFromClass(type(of: sub))
                if cls.contains("BarBackground") || cls.contains("LargeTitle") || cls.contains("SearchBar") {
                    continue
                }
                if cls.contains("ButtonBarStackView") {
                    for item in sub.subviews {
                        guard isEffectivelyVisible(item, upTo: contentView, minAlpha: 0.25) else { continue }
                        let itemCls = NSStringFromClass(type(of: item))
                        if itemCls.contains("Spacer") || itemCls.contains("FixedSpace") { continue }
                        addButton(item)
                    }
                    continue
                }
                if cls.contains("ButtonBarButton") || cls.contains("ModernBarButton") || cls.contains("BackButton") || cls.contains("BackIndicator") {
                    addButton(sub)
                    continue
                }
                if kind == .navigationBar && (cls.contains("TitleControl") || cls.contains("TitleView") || cls.contains("NavTitle")) {
                    addTitle(sub)
                    continue
                }
                if let ctrl = sub as? UIControl {
                    if !(ctrl is UISegmentedControl) && !(ctrl is UISlider) && !(ctrl is UISwitch) {
                        addButton(ctrl)
                    }
                    continue
                }
                if kind == .navigationBar, let lbl = sub as? UILabel {
                    let f = lbl.convert(lbl.bounds, to: hostSpace)
                    if abs(f.midX - hostW * 0.5) < hostW * 0.22 {
                        addTitle(lbl)
                        continue
                    }
                }
                if kind == .toolbar, let lbl = sub as? UILabel, labelHasVisibleText(lbl) {
                    // Toolbar center status labels (e.g. "42个备忘录" / "已选择1张照片")
                    addButton(lbl)
                    continue
                }
                scan(sub, depth: depth + 1)
            }
        }

        scan(contentView, depth: 0)

        // Generous iOS 27 pill heights (44pt for both NavigationBar & Toolbar so round buttons look full & crisp)
        let pillH: CGFloat = (kind == .toolbar)
            ? min(46.0, max(42.0, hostH - 2.0))
            : min(42.0, max(38.0, hostH - 2.0))
        let safeMarginX: CGFloat = 4.0
        let pillY = max(1.0, min(hostH - pillH - 1.0, (hostH - pillH) * 0.5))

        struct ItemInfo {
            var rect: CGRect          // un-shifted visual content rect in hostSpace
            var isBackIndicator: Bool
            var hasText: Bool
            var view: UIView
        }

        var items: [ItemInfo] = []
        for v in rawButtonViews {
            let cls = NSStringFromClass(type(of: v))
            let isIndicator = cls.contains("BackIndicator")
            let tx = appliedTx(for: v)
            let m = measureVisualContent(of: v, in: hostSpace, stopAt: contentView, allowFallback: true)
            guard !m.rect.isNull, m.rect.width >= 4, m.rect.height >= 4 else { continue }
            // Undo any previous clustering transform to read the true native layout position
            let nativeRect = m.rect.offsetBy(dx: -tx, dy: 0)
            suppressLegacyPillBackdrop(in: v)
            items.append(ItemInfo(rect: nativeRect, isBackIndicator: isIndicator, hasText: m.hasText, view: v))
        }

        items.sort { $0.rect.minX < $1.rect.minX }

        // MARK: Toolbar Layout (1:1 iOS 27 rules)
        if kind == .toolbar {
            guard !items.isEmpty else { return [] }

            // Case 1: Pure-icon 4~5 item toolbar with left & right anchor buttons (e.g. Photos single photo: Share | Heart, Info [, Edit] | Trash)
            // Compactly cluster the middle 2~3 pure-icon buttons around center (48pt spacing) so the middle capsule sizes cleanly to item count!
            if items.count >= 4 && items.count <= 5,
               items.allSatisfy({ !$0.hasText }),
               items.first!.rect.midX < hostW * 0.25,
               items.last!.rect.midX > hostW * 0.75 {
                let first = items.first!
                let last = items.last!
                setAppliedTx(0, for: first.view)
                setAppliedTx(0, for: last.view)

                let midCount = items.count - 2
                let step: CGFloat = 48.0
                let clusterCenter = hostW * 0.5
                let firstMidCenter = clusterCenter - CGFloat(midCount - 1) * step * 0.5
                for k in 0..<midCount {
                    let targetCenter = firstMidCenter + CGFloat(k) * step
                    let item = items[1 + k]
                    setAppliedTx(targetCenter - item.rect.midX, for: item.view)
                }

                let leftX = max(safeMarginX, min(hostW - safeMarginX - pillH, first.rect.midX - pillH * 0.5))
                let rightX = max(safeMarginX, min(hostW - safeMarginX - pillH, last.rect.midX - pillH * 0.5))
                let leftPill = CGRect(x: leftX, y: pillY, width: pillH, height: pillH)
                let rightPill = CGRect(x: rightX, y: pillY, width: pillH, height: pillH)

                let midW = CGFloat(midCount) * step + 14.0 // 2 items -> 110pt, 3 items -> 158pt
                let minAllowed = leftPill.maxX + 10.0
                let maxAllowed = rightPill.minX - 10.0
                let clampedMidW = min(midW, max(pillH, maxAllowed - minAllowed))
                let midPill = CGRect(
                    x: clusterCenter - clampedMidW * 0.5,
                    y: pillY,
                    width: clampedMidW,
                    height: pillH
                )
                return [leftPill, midPill, rightPill]
            }

            // Reset any clustering transforms for non-clustered toolbars
            for it in items { setAppliedTx(0, for: it.view) }

            // Build individual tight pills first: icon-only -> exact circle centered on icon; text -> fitted capsule
            struct ToolbarPill {
                var rect: CGRect
                var hasText: Bool
            }
            var tbPills: [ToolbarPill] = []
            for it in items {
                let w: CGFloat
                if !it.hasText {
                    w = pillH
                } else {
                    w = min(hostW - safeMarginX * 2.0, max(pillH + 16.0, it.rect.width + 32.0))
                }
                var x = it.rect.midX - w * 0.5
                if x < safeMarginX { x = safeMarginX }
                if x + w > hostW - safeMarginX { x = max(safeMarginX, hostW - safeMarginX - w) }
                tbPills.append(ToolbarPill(rect: CGRect(x: x, y: pillY, width: w, height: pillH), hasText: it.hasText))
            }

            // Merge ONLY adjacent pure-icon pills that are genuinely close (e.g. Photos select mode right-side [Trash + ...]);
            // NEVER merge a text pill (e.g. "已选择1张照片" / "42个备忘录") with an icon button!
            var grouped: [ToolbarPill] = []
            for p in tbPills {
                if let prev = grouped.last,
                   !prev.hasText && !p.hasText,
                   (p.rect.minX - prev.rect.maxX) <= 32.0 {
                    let u = prev.rect.union(p.rect)
                    grouped[grouped.count - 1] = ToolbarPill(
                        rect: CGRect(x: u.minX, y: pillY, width: min(u.width, hostW - safeMarginX * 2.0), height: pillH),
                        hasText: false
                    )
                } else {
                    grouped.append(p)
                }
            }
            return grouped.map { $0.rect }
        }

        // MARK: NavigationBar Layout (Left Button Pill + Optional Centered Title Pill + Right Button Pill)
        var mergedNavItems: [(rect: CGRect, hasText: Bool, isChevronOnly: Bool)] = []
        var idx = 0
        while idx < items.count {
            let cur = items[idx]
            if cur.isBackIndicator, idx + 1 < items.count {
                let next = items[idx + 1]
                if next.rect.minX - cur.rect.maxX <= 14.0 && next.rect.midX < hostW * 0.55 {
                    mergedNavItems.append((cur.rect.union(next.rect), cur.hasText || next.hasText, false))
                    idx += 2
                    continue
                }
            }
            mergedNavItems.append((cur.rect, cur.hasText, cur.isBackIndicator && !cur.hasText))
            idx += 1
        }

        var navPills: [CGRect] = []
        for it in mergedNavItems {
            let w: CGFloat
            let centerX: CGFloat
            if !it.hasText {
                // Pure icon button (Back chevron, +, ...) -> exact 42pt circle centered tightly on the glyph
                w = pillH
                // Back chevron optically leans left inside its bounding box; nudge +1pt to center optically
                centerX = it.rect.midX + (it.isChevronOnly ? 1.0 : 0.0)
            } else {
                // Generous iOS 27 horizontal padding for text buttons ("全选", "取消", "编辑", "< 文件夹")
                w = min(hostW * 0.52, max(pillH + 14.0, it.rect.width + 30.0))
                centerX = it.rect.midX
            }
            var x = centerX - w * 0.5
            if x < safeMarginX { x = safeMarginX }
            if x + w > hostW - safeMarginX { x = max(safeMarginX, hostW - safeMarginX - w) }
            navPills.append(CGRect(x: x, y: pillY, width: w, height: pillH))
        }

        // Merge tight same-side button neighbors (e.g. Photos right-side [编辑 + ...] or [选择 + ...])
        var navGrouped: [CGRect] = []
        for p in navPills {
            if let prev = navGrouped.last {
                let crossesCenter = (prev.midX < hostW * 0.42) && (p.midX > hostW * 0.58)
                if !crossesCenter && (p.minX - prev.maxX) <= 14.0 {
                    let u = prev.union(p)
                    navGrouped[navGrouped.count - 1] = CGRect(x: u.minX, y: pillY, width: min(u.width, hostW - safeMarginX * 2.0), height: pillH)
                    continue
                }
            }
            navGrouped.append(p)
        }

        // Centered floating title glass pill ONLY when large title is NOT expanded and real visible title text exists
        if !suppressInlineTitle {
            var titleRectUnion = CGRect.null
            for tv in titleViews {
                let m = measureVisualContent(of: tv, in: hostSpace, stopAt: contentView, allowFallback: false)
                if !m.rect.isNull && !m.rect.isEmpty && (m.hasText || m.hasImage) && m.rect.width >= 8 && m.rect.height >= 8 {
                    titleRectUnion = titleRectUnion.isNull ? m.rect : titleRectUnion.union(m.rect)
                }
            }
            if !titleRectUnion.isNull && titleRectUnion.width <= hostW * 0.66 {
                var leftLimit: CGFloat = safeMarginX
                var rightLimit: CGFloat = hostW - safeMarginX
                for b in navGrouped {
                    if b.midX < hostW * 0.45 {
                        leftLimit = max(leftLimit, b.maxX + 8.0)
                    } else if b.midX > hostW * 0.55 {
                        rightLimit = min(rightLimit, b.minX - 8.0)
                    }
                }
                let availW = rightLimit - leftLimit
                if availW >= 56.0 {
                    let titlePillH = min(max(pillH, titleRectUnion.height + 10.0), hostH - 1.0)
                    let titlePillY = max(0.5, min(hostH - titlePillH - 0.5, (hostH - titlePillH) * 0.5))
                    let desiredW = min(availW, max(72.0, titleRectUnion.width + 32.0))
                    var tx = titleRectUnion.midX - desiredW * 0.5
                    if tx < leftLimit { tx = leftLimit }
                    if tx + desiredW > rightLimit { tx = max(leftLimit, rightLimit - desiredW) }
                    let titlePill = CGRect(x: tx, y: titlePillY, width: min(desiredW, availW), height: titlePillH)
                    navGrouped.append(titlePill)
                    navGrouped.sort { $0.minX < $1.minX }
                }
            }
        }

        return navGrouped
    }
}
