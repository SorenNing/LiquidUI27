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

/// 1:1 @glass-hq/liquid-glass GlassToolbar (capsule glass bar with LGFlex)
@MainActor
final class LGToolbarGlassView: UIView {
    private let glassView = LGGlassSurface(frame: .zero)

    weak var excludedBar: UIView? {
        didSet { glassView.excludedBar = excludedBar }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        glassView.cornerRadiusValue = -1
        addSubview(glassView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { glassView.invalidateBackdrop() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        DispatchQueue.main.async { [weak self] in
            self?.glassView.renderFrame(forceCapture: false)
        }
    }

    func refresh() {
        glassView.renderFrame(forceCapture: false)
    }
}
