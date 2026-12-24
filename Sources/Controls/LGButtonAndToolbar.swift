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

/// 1:1 @glass-hq/liquid-glass GlassToolbar / NavigationBar button-group glass host.
/// Always positioned strictly BELOW `_UINavigationBarContentView` / `_UIToolbarContentView`
/// so native titles, icons, and back arrows are NEVER obscured, and all capsules are clamped
/// inside safe horizontal margins so edges are NEVER clipped off-screen.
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

    let barKind: BarKind
    weak var excludedBar: UIView? {
        didSet { glassView.excludedBar = excludedBar }
    }

    init(kind: BarKind = .toolbar) {
        self.barKind = kind
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        isUserInteractionEnabled = false

        glassView.cornerRadiusValue = -1
        glassView.mergeSmoothing = 6.0
        addSubview(glassView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            scheduleRender(forceCapture: true)
            // Re-capture once push/present transition finishes so backdrop never shows previous screen ghost
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.scheduleRender(forceCapture: true)
            }
        } else {
            glassView.pauseRendering()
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

    /// Update all pill rectangles (in `self` coordinates) for the bar's visible buttons/groups.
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
        glassView.mergeSmoothing = (barKind == .toolbar) ? 6.0 : 5.0

        let now = CACurrentMediaTime()
        if changed || (now - lastRenderStamp) >= 0.25 {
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

    // MARK: - Accurate Button & Visual-Content Scanner for UINavigationBar / UIToolbar

    /// Finds the visual bounding box of actual rendered content (images, labels) inside a bar button,
    /// avoiding empty hit-test padding that would push glass pills off the screen edge.
    static func visualContentRect(of view: UIView, in targetSpace: UIView, depth: Int = 0) -> CGRect {
        if view.isHidden || view.alpha <= 0.05 { return .null }
        let cls = NSStringFromClass(type(of: view))
        if cls.contains("Background") || cls.contains("Backdrop") || cls.contains("Shadow") || cls.contains("VisualEffect") {
            return .null
        }
        if let imgView = view as? UIImageView, imgView.image != nil, !imgView.bounds.isEmpty {
            return imgView.convert(imgView.bounds, to: targetSpace)
        }
        if let lbl = view as? UILabel, let txt = lbl.text, !txt.isEmpty, !lbl.bounds.isEmpty {
            let textSize = lbl.sizeThatFits(lbl.bounds.size)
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
                let r = visualContentRect(of: sub, in: targetSpace, depth: depth + 1)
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

    /// Suppresses legacy opaque/gray pill UIVisualEffectView backgrounds inside custom bar buttons (e.g. Photos "Select" / "...")
    /// so our true Liquid Glass surface underneath shines cleanly without touching any icons or labels.
    static func suppressLegacyPillBackdrop(in button: UIView, depth: Int = 0) {
        if depth > 4 { return }
        for sub in button.subviews {
            if sub is UIImageView || sub is UILabel || sub is LGGlassSurface || sub is LGToolbarGlassView {
                continue
            }
            if sub is UIVisualEffectView {
                // Only suppress compact pill-sized visual effect views acting as button backgrounds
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

    /// Collects all visible interactive button items from a navigation bar or toolbar content view,
    /// computes tight pixel-aligned glass pill rects clamped within safe margins, and merges adjacent same-group items.
    static func computePillRects(
        in contentView: UIView,
        hostSpace: UIView,
        kind: BarKind
    ) -> [CGRect] {
        let hostW = hostSpace.bounds.width
        let hostH = hostSpace.bounds.height
        guard hostW >= 80, hostH >= 28 else { return [] }

        var rawButtonViews: [UIView] = []
        var seen = Set<ObjectIdentifier>()

        func addCandidate(_ v: UIView) {
            let id = ObjectIdentifier(v)
            guard !seen.contains(id) else { return }
            guard !v.isHidden, v.alpha > 0.05 else { return }
            if v is LGGlassSurface || v is LGToolbarGlassView || v is LGSegmentedControl || v is UISegmentedControl || v is UISearchBar || v is UITextField {
                return
            }
            let f = v.convert(v.bounds, to: hostSpace)
            guard f.width >= 8, f.height >= 8, f.width <= hostW * 0.65 else { return }
            // Must vertically overlap the active button row
            guard f.maxY > 0, f.minY < hostH else { return }
            seen.insert(id)
            rawButtonViews.append(v)
        }

        func scan(_ root: UIView, depth: Int) {
            if depth > 5 { return }
            for sub in root.subviews {
                if sub.isHidden || sub.alpha <= 0.05 { continue }
                if sub is LGGlassSurface || sub is LGToolbarGlassView || sub is LGProgressiveBlurView { continue }
                let cls = NSStringFromClass(type(of: sub))
                if cls.contains("BarBackground") || cls.contains("LargeTitle") || cls.contains("TitleControl") || cls.contains("SearchBar") {
                    continue
                }
                if cls.contains("ButtonBarStackView") {
                    for item in sub.subviews {
                        if item.isHidden || item.alpha <= 0.05 { continue }
                        let itemCls = NSStringFromClass(type(of: item))
                        if itemCls.contains("Spacer") || itemCls.contains("FixedSpace") { continue }
                        addCandidate(item)
                    }
                    continue
                }
                if cls.contains("ButtonBarButton") || cls.contains("ModernBarButton") || cls.contains("BackButton") || cls.contains("BackIndicator") {
                    addCandidate(sub)
                    continue
                }
                if let ctrl = sub as? UIControl {
                    if !(ctrl is UISegmentedControl) && !(ctrl is UISlider) && !(ctrl is UISwitch) {
                        addCandidate(ctrl)
                    }
                    continue
                }
                // Navigation bar static centered title labels should NOT get button capsules
                if kind == .navigationBar, (sub is UILabel || cls.contains("TitleView")) {
                    let f = sub.convert(sub.bounds, to: hostSpace)
                    if abs(f.midX - hostW * 0.5) < hostW * 0.18 && !(sub is UIControl) {
                        continue
                    }
                }
                scan(sub, depth: depth + 1)
            }
        }

        scan(contentView, depth: 0)
        guard !rawButtonViews.isEmpty else { return [] }

        // Separate out standalone back indicator chevron so it merges with the adjacent back button label
        let pillH: CGFloat = (kind == .toolbar) ? min(44.0, max(36.0, hostH - 6.0)) : min(38.0, max(34.0, hostH - 6.0))
        let safeMarginX: CGFloat = 8.0
        let pillY = max(2.0, min(hostH - pillH - 2.0, (hostH - pillH) * 0.5))

        struct ItemBox {
            var rect: CGRect
            var isBackIndicator: Bool
            var view: UIView
        }

        var boxes: [ItemBox] = []
        for v in rawButtonViews {
            let cls = NSStringFromClass(type(of: v))
            let isIndicator = cls.contains("BackIndicator")
            var vis = visualContentRect(of: v, in: hostSpace)
            if vis.isNull || vis.isEmpty {
                vis = v.convert(v.bounds, to: hostSpace)
            }
            guard !vis.isNull, vis.width >= 4, vis.height >= 4 else { continue }
            // Ignore static centered nav title accidentally caught
            if kind == .navigationBar && !isIndicator && !(v is UIControl) && !cls.contains("Button") {
                if abs(vis.midX - hostW * 0.5) < hostW * 0.16 { continue }
            }
            suppressLegacyPillBackdrop(in: v)
            boxes.append(ItemBox(rect: vis, isBackIndicator: isIndicator, view: v))
        }
        guard !boxes.isEmpty else { return [] }

        // Sort left-to-right
        boxes.sort { $0.rect.minX < $1.rect.minX }

        // Step 1: Merge a back-indicator chevron with its immediate neighbor back label if close (<= 14pt)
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

        // Step 2: Convert each visual content rect into a padded pill rect clamped safely inside screen bounds
        var pills: [CGRect] = []
        for c in mergedContentBoxes {
            let padX: CGFloat = (c.width <= 26.0) ? 0.0 : 12.0
            let rawW = max(pillH, c.width + padX * 2.0)
            let w = min(rawW, hostW - safeMarginX * 2.0)
            var x = c.midX - w * 0.5
            if x < safeMarginX { x = safeMarginX }
            if x + w > hostW - safeMarginX { x = max(safeMarginX, hostW - safeMarginX - w) }
            pills.append(CGRect(x: x, y: pillY, width: w, height: pillH))
        }

        // Step 3: 1:1 original GlassToolbar / GlassGroup grouping
        // - Toolbar with 3+ evenly spaced items (e.g. Photos Share/Heart/Info/Trash): ONE unified floating GlassToolbar capsule
        //   matching <GlassToolbar style={{ justifyContent: "space-around" }}> (no double circles, no awkward gaps).
        // - Toolbar with Spacer-separated groups (e.g. [Left] <---> [Right] or [A, B] <---> [C]): separate glass pieces per group.
        // - NavigationBar: merge tight same-side neighbors (gap <= 14pt, e.g. Select + ...), never merge across center.
        if kind == .toolbar && pills.count >= 3 {
            var gaps: [CGFloat] = []
            for i in 1..<pills.count {
                gaps.append(max(0, pills[i].minX - pills[i - 1].maxX))
            }
            if let minG = gaps.min(), let maxG = gaps.max(), maxG <= 115.0, maxG <= max(minG * 1.7, 28.0) {
                let leftX = max(safeMarginX, pills.first!.minX - 4.0)
                let rightX = min(hostW - safeMarginX, pills.last!.maxX + 4.0)
                let barH = min(48.0, max(pillH, hostH - 4.0))
                let barY = max(1.0, min(hostH - barH - 1.0, (hostH - barH) * 0.5))
                return [CGRect(x: leftX, y: barY, width: max(barH, rightX - leftX), height: barH)]
            }
        }

        let mergeGap: CGFloat = (kind == .toolbar) ? 44.0 : 14.0
        var grouped: [CGRect] = []
        for p in pills {
            if let last = grouped.last {
                // Never merge left-side nav buttons with right-side nav buttons across the center
                let crossesNavCenter = (kind == .navigationBar) && (last.midX < hostW * 0.42) && (p.midX > hostW * 0.58)
                if !crossesNavCenter && (p.minX - last.maxX) <= mergeGap {
                    let u = last.union(p)
                    grouped[grouped.count - 1] = CGRect(x: u.minX, y: pillY, width: min(u.width, hostW - safeMarginX * 2.0), height: pillH)
                    continue
                }
            }
            grouped.append(p)
        }

        return grouped
    }
}
