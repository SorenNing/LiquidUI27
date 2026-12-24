import UIKit
import QuartzCore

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
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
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

/// 1:1 iOS 26/27 & @glass-hq/liquid-glass NavigationBar / Toolbar glass pill host.
/// - Always positioned strictly BELOW `_UINavigationBarContentView` / `_UIToolbarContentView`
///   so native titles, icons, and back arrows are NEVER covered.
/// - NavigationBar: left button capsule + centered floating title capsule (when visible, e.g. scrolled/inline title) + right button capsule(s).
/// - Toolbar: iOS 27 signature layout — left standalone circular button (e.g. Share) + centered merged pill (e.g. Heart/Info/Edit or status label) + right standalone circular button (e.g. Trash).
@MainActor
final class LGToolbarGlassView: UIView {
    enum BarKind {
        case navigationBar
        case toolbar
    }

    private let glassView = LGGlassSurface(frame: .zero)
    private var lastRenderedShapes: [CGRect] = []
    private var lastRenderStamp: CFTimeInterval = 0
    private var renderScheduled = false
    private var navWatchTimer: Timer?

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
        navWatchTimer?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            scheduleRender(forceCapture: true)
            startWatchTimerIfNeeded()
            // Re-capture once push/present transition settles
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                guard let self, self.window != nil else { return }
                self.onPeriodicResync?()
                if !self.isHidden {
                    self.scheduleRender(forceCapture: true)
                }
            }
        } else {
            navWatchTimer?.invalidate()
            navWatchTimer = nil
            glassView.pauseRendering()
        }
    }

    private func startWatchTimerIfNeeded() {
        guard barKind == .navigationBar, navWatchTimer == nil else { return }
        // Lightweight poll (0.2s) only checks if inline title alpha appeared/disappeared during scroll;
        // does zero capture/rendering when pill rects haven't changed.
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                self.onPeriodicResync?()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        navWatchTimer = t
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

        let now = CACurrentMediaTime()
        if changed || (now - lastRenderStamp) >= 0.45 {
            scheduleRender(forceCapture: changed)
        }
    }

    private func scheduleRender(forceCapture: Bool) {
        if renderScheduled && !forceCapture { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            guard self.window != nil, !self.isHidden, !self.bounds.isEmpty, !self.glassView.mergeShapes.isEmpty else { return }
            self.lastRenderStamp = CACurrentMediaTime()
            self.glassView.renderFrame(forceCapture: forceCapture)
        }
    }

    func refresh() {
        scheduleRender(forceCapture: true)
    }

    // MARK: - Accurate Visual Content Measurement

    /// Checks effective visibility along the ancestor chain up to `stopAt`.
    private static func isEffectivelyVisible(_ view: UIView, upTo stopAt: UIView) -> Bool {
        var cur: UIView? = view
        while let v = cur {
            if v.isHidden || v.alpha <= 0.15 || v.layer.opacity <= 0.15 { return false }
            if v === stopAt { break }
            cur = v.superview
        }
        return true
    }

    /// Measures tight rendered content (images + fitted label text) inside a button or title view.
    static func visualContentRect(of view: UIView, in targetSpace: UIView, stopAt: UIView, depth: Int = 0) -> CGRect {
        if view.isHidden || view.alpha <= 0.15 || view.layer.opacity <= 0.15 { return .null }
        let cls = NSStringFromClass(type(of: view))
        if cls.contains("Background") || cls.contains("Backdrop") || cls.contains("Shadow") || cls.contains("VisualEffect") {
            return .null
        }
        if let imgView = view as? UIImageView, imgView.image != nil, !imgView.bounds.isEmpty {
            return imgView.convert(imgView.bounds, to: targetSpace)
        }
        if let lbl = view as? UILabel, let txt = lbl.text, !txt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !lbl.bounds.isEmpty {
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
            return lbl.convert(r, to: targetSpace)
        }
        var acc = CGRect.null
        if depth < 7 {
            for sub in view.subviews {
                let r = visualContentRect(of: sub, in: targetSpace, stopAt: stopAt, depth: depth + 1)
                if !r.isNull && !r.isEmpty {
                    acc = acc.isNull ? r : acc.union(r)
                }
            }
        }
        if acc.isNull && (view is UIControl || cls.contains("Button") || cls.contains("Hosting") || cls.contains("SwiftUI")) {
            let f = view.convert(view.bounds, to: targetSpace)
            if f.width >= 8 && f.height >= 8 && f.width <= 180 {
                return f
            }
        }
        return acc
    }

    /// Suppresses legacy opaque/gray pill UIVisualEffectView backgrounds inside custom bar buttons
    /// (e.g. Photos "Select" / "...") without ever touching icons or labels.
    static func suppressLegacyPillBackdrop(in button: UIView, depth: Int = 0) {
        if depth > 4 { return }
        for sub in button.subviews {
            if sub is UIImageView || sub is UILabel || sub is LGGlassSurface || sub is LGToolbarGlassView {
                continue
            }
            if sub is UIVisualEffectView {
                if sub.bounds.height <= 46 && sub.bounds.width <= 180 && sub.subviews.allSatisfy({ !($0 is UILabel) && !($0 is UIImageView) }) {
                    sub.alpha = 0.0
                }
                continue
            }
            let cls = NSStringFromClass(type(of: sub))
            if cls.contains("Platter") || cls.contains("Pill") || cls.contains("BackgroundView") {
                if sub.bounds.height <= 46 && sub.bounds.width <= 180 {
                    sub.backgroundColor = .clear
                }
            }
            suppressLegacyPillBackdrop(in: sub, depth: depth + 1)
        }
    }

    // MARK: - iOS 27 NavigationBar & Toolbar Pill Layout

    static func computePillRects(
        in contentView: UIView,
        hostSpace: UIView,
        kind: BarKind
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
            guard isEffectivelyVisible(v, upTo: contentView) else { return }
            if v is LGGlassSurface || v is LGToolbarGlassView || v is LGSegmentedControl || v is UISegmentedControl || v is UISearchBar || v is UITextField {
                return
            }
            let f = v.convert(v.bounds, to: hostSpace)
            guard f.width >= 6, f.height >= 6, f.width <= hostW * 0.68 else { return }
            guard f.maxY > 0, f.minY < hostH else { return }
            seenButtons.insert(id)
            rawButtonViews.append(v)
        }

        func addTitle(_ v: UIView) {
            let id = ObjectIdentifier(v)
            guard !seenTitles.contains(id) else { return }
            guard isEffectivelyVisible(v, upTo: contentView) else { return }
            if v is UISegmentedControl || v is LGSegmentedControl || v is UISearchBar || v is UITextField { return }
            let f = v.convert(v.bounds, to: hostSpace)
            guard f.width >= 10, f.height >= 10, f.maxY > 0, f.minY < hostH else { return }
            seenTitles.insert(id)
            titleViews.append(v)
        }

        func scan(_ root: UIView, depth: Int) {
            if depth > 5 { return }
            for sub in root.subviews {
                if sub.isHidden || sub.alpha <= 0.15 || sub.layer.opacity <= 0.15 { continue }
                if sub is LGGlassSurface || sub is LGToolbarGlassView || sub is LGProgressiveBlurView { continue }
                let cls = NSStringFromClass(type(of: sub))
                if cls.contains("BarBackground") || cls.contains("LargeTitle") || cls.contains("SearchBar") {
                    continue
                }
                if cls.contains("ButtonBarStackView") {
                    for item in sub.subviews {
                        if !isEffectivelyVisible(item, upTo: contentView) { continue }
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
                scan(sub, depth: depth + 1)
            }
        }

        scan(contentView, depth: 0)

        let pillH: CGFloat = (kind == .toolbar) ? min(44.0, max(38.0, hostH - 4.0)) : min(38.0, max(34.0, hostH - 6.0))
        let safeMarginX: CGFloat = (kind == .toolbar) ? 14.0 : 8.0
        let pillY = max(2.0, min(hostH - pillH - 2.0, (hostH - pillH) * 0.5))

        struct ItemBox {
            var rect: CGRect
            var isBackIndicator: Bool
        }

        var boxes: [ItemBox] = []
        for v in rawButtonViews {
            let cls = NSStringFromClass(type(of: v))
            let isIndicator = cls.contains("BackIndicator")
            var vis = visualContentRect(of: v, in: hostSpace, stopAt: contentView)
            if vis.isNull || vis.isEmpty {
                vis = v.convert(v.bounds, to: hostSpace)
            }
            guard !vis.isNull, vis.width >= 4, vis.height >= 4 else { continue }
            suppressLegacyPillBackdrop(in: v)
            boxes.append(ItemBox(rect: vis, isBackIndicator: isIndicator))
        }

        boxes.sort { $0.rect.minX < $1.rect.minX }

        // Merge back-indicator chevron with its adjacent back label (if close)
        var mergedContentBoxes: [CGRect] = []
        var idx = 0
        while idx < boxes.count {
            var cur = boxes[idx].rect
            if boxes[idx].isBackIndicator, idx + 1 < boxes.count {
                let next = boxes[idx + 1].rect
                if next.minX - cur.maxX <= 14.0 && next.midX < hostW * 0.55 {
                    cur = cur.union(next)
                    idx += 2
                    mergedContentBoxes.append(cur)
                    continue
                }
            }
            mergedContentBoxes.append(cur)
            idx += 1
        }

        // Convert each button's tight content box into a pill clamped within safe horizontal margins
        var pills: [CGRect] = []
        for c in mergedContentBoxes {
            let isIconOnly = (c.width <= 26.0)
            let padX: CGFloat = isIconOnly ? 0.0 : ((kind == .toolbar) ? 16.0 : 12.0)
            let rawW = max(pillH, c.width + padX * 2.0)
            let w = min(rawW, hostW - safeMarginX * 2.0)
            var x = c.midX - w * 0.5
            if x < safeMarginX { x = safeMarginX }
            if x + w > hostW - safeMarginX { x = max(safeMarginX, hostW - safeMarginX - w) }
            pills.append(CGRect(x: x, y: pillY, width: w, height: pillH))
        }

        // MARK: Toolbar Layout (1:1 iOS 27: [Left Circle] [Center Merged Pill] [Right Circle])
        if kind == .toolbar {
            guard !pills.isEmpty else { return [] }
            if pills.count >= 3,
               let first = pills.first,
               let last = pills.last,
               first.minX < hostW * 0.28,
               last.maxX > hostW * 0.72 {
                // iOS 27 signature split: Share (left standalone) + Center items (merged pill) + Trash (right standalone)
                var midUnion = pills[1]
                for i in 2..<(pills.count - 1) {
                    midUnion = midUnion.union(pills[i])
                }
                let midPad: CGFloat = (pills.count == 3) ? 4.0 : 10.0
                let minAllowedX = first.maxX + 10.0
                let maxAllowedX = last.minX - 10.0
                if maxAllowedX - minAllowedX >= pillH {
                    let desiredMinX = max(minAllowedX, midUnion.minX - midPad)
                    let desiredMaxX = min(maxAllowedX, midUnion.maxX + midPad)
                    let midW = max(pillH, desiredMaxX - desiredMinX)
                    var midX = (desiredMinX + desiredMaxX) * 0.5 - midW * 0.5
                    if midX < minAllowedX { midX = minAllowedX }
                    if midX + midW > maxAllowedX { midX = max(minAllowedX, maxAllowedX - midW) }
                    let midPill = CGRect(x: midX, y: pillY, width: min(midW, maxAllowedX - minAllowedX), height: pillH)
                    return [first, midPill, last]
                }
            }

            // 1-2 items or clustered items: merge only genuinely tight neighbors (gap <= 18pt)
            var grouped: [CGRect] = []
            for p in pills {
                if let prev = grouped.last, (p.minX - prev.maxX) <= 18.0 {
                    let u = prev.union(p)
                    grouped[grouped.count - 1] = CGRect(x: u.minX, y: pillY, width: min(u.width, hostW - safeMarginX * 2.0), height: pillH)
                } else {
                    grouped.append(p)
                }
            }
            return grouped
        }

        // MARK: NavigationBar Layout (Left Button Pill + Optional Centered Title Pill + Right Button Pill)
        var navGrouped: [CGRect] = []
        for p in pills {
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

        // Add iOS 27 centered floating glass pill behind visible inline/scrolled navigation bar title
        var titleRectUnion = CGRect.null
        for tv in titleViews {
            let r = visualContentRect(of: tv, in: hostSpace, stopAt: contentView)
            if !r.isNull && !r.isEmpty && r.width >= 8 && r.height >= 8 {
                titleRectUnion = titleRectUnion.isNull ? r : titleRectUnion.union(r)
            }
        }
        if !titleRectUnion.isNull && titleRectUnion.width <= hostW * 0.68 {
            // Compute available horizontal corridor between left and right button pills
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
                let titlePillH = min(max(pillH, titleRectUnion.height + 10.0), hostH - 2.0)
                let titlePillY = max(1.0, min(hostH - titlePillH - 1.0, (hostH - titlePillH) * 0.5))
                let desiredW = min(availW, max(68.0, titleRectUnion.width + 32.0))
                var tx = titleRectUnion.midX - desiredW * 0.5
                if tx < leftLimit { tx = leftLimit }
                if tx + desiredW > rightLimit { tx = max(leftLimit, rightLimit - desiredW) }
                let titlePill = CGRect(x: tx, y: titlePillY, width: min(desiredW, availW), height: titlePillH)
                navGrouped.append(titlePill)
                navGrouped.sort { $0.minX < $1.minX }
            }
        }

        return navGrouped
    }
}
