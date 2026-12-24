import UIKit
import QuartzCore

/// 1:1 @glass-hq/liquid-glass GlassSurface & GlassMenu panel (with panel.ts [0.32, 0.8] open spring)
@MainActor
final class LGGlassPanelView: UIView {
    private let glassView = LGGlassSurface(frame: .zero)
    private let openSpring = LGSpring(1.0, LGTiming(response: 0.32, damping: 0.8))
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    var cornerRadiusPt: CGFloat = 24.0 {
        didSet {
            glassView.cornerRadiusValue = cornerRadiusPt
            setNeedsLayout()
        }
    }

    weak var excludedHost: UIView? {
        didSet { glassView.excludedBar = excludedHost }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        glassView.cornerRadiusValue = cornerRadiusPt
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
            glassView.invalidateBackdrop()
        } else {
            displayLink?.isPaused = true
        }
    }

    func playOpenAnimation() {
        openSpring.jump(0.0)
        openSpring.to(1.0, LGTiming(response: 0.32, damping: 0.8))
        ensureAnimating()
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
        let moving = openSpring.step(dt, rest: 1e-3)
        let t = lgClamp(openSpring.value)
        let s = CGFloat(lgMix(0.86, 1.0, t))
        glassView.stretchScale = CGPoint(x: s, y: s)
        glassView.alpha = CGFloat(t)
        glassView.renderFrame(forceCapture: false)
        if !moving {
            displayLink?.isPaused = true
        }
    }
}

/// 1:1 @glass-hq/liquid-glass ProgressiveBlur (directional variable edge blur)
@MainActor
final class LGProgressiveBlurView: UIView {
    enum Edge {
        case top
        case bottom
    }

    var edge: Edge = .top {
        didSet { updateMask() }
    }

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let maskLayer = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        blurView.isUserInteractionEnabled = false
        addSubview(blurView)
        blurView.layer.mask = maskLayer
        updateMask()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateMask() {
        maskLayer.colors = [
            UIColor.black.cgColor,
            UIColor.black.withAlphaComponent(0.72).cgColor,
            UIColor.clear.cgColor
        ]
        maskLayer.locations = [0.0, 0.55, 1.0]
        if edge == .top {
            maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
            maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        } else {
            maskLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
            maskLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blurView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = blurView.bounds
        CATransaction.commit()
    }
}
