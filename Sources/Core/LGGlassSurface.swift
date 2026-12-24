import UIKit
import QuartzCore
import Metal

/// Pure 1:1 @glass-hq/liquid-glass surface & GlassGroup Metal view.
/// Supports true 1:1 renderer.ts surface.output chaining: a lens over a glass bar
/// refracts the rendered glass bar output texture directly (never raw page backdrop, never fake solid fill).
@MainActor
final class LGGlassSurface: UIView {
    private static let activeSurfaces = NSHashTable<LGGlassSurface>.weakObjects()

    static func refreshAllActive() {
        for s in activeSurfaces.allObjects {
            if s.window != nil && !s.isHidden {
                s.invalidateBackdrop()
            }
        }
    }

    private let metalLayer = CAMetalLayer()
    private let bridge = LGRendererBridge()
    private let backdropCapturer = LGTextureCapturer()
    private let contentCapturer = LGTextureCapturer()

    private var cachedBackdrop: MTLTexture?
    private var cachedContent: MTLTexture?
    private var lastCaptureTime: CFTimeInterval = 0
    private(set) var lastCapturedWinRect: CGRect = .zero
    private(set) var lastResolvedDark: Bool = false

    // 1:1 renderer.ts `surface.output`: rendered glass output kept for a lens lying over this surface
    var keepOutputTexture: Bool = false
    private(set) var outputTexture: MTLTexture?
    private(set) var lastOutputWinRect: CGRect = .zero

    /// Legacy shared raw backdrop (not used by TabBar lens)
    weak var sharedBackdropSurface: LGGlassSurface?
    /// True 1:1 compositor chain: lens samples this underlying glass surface's rendered `outputTexture`
    weak var compositeBackdropSurface: LGGlassSurface?

    weak var excludedBar: UIView?
    var extraExcludedViews: [UIView] = []
    weak var contentSourceView: UIView?
    var onPresent: (() -> Void)?
    var onToneChanged: ((Bool) -> Void)?
    private(set) var detectedDarkness: Float = 0.0
    private var lastReportedDark: Bool?

    // Surface optical parameters
    var isLens: Bool = false
    var liftedMaterial: LGMaterial = .lens
    var lensLift: Float = 0.0
    var cornerRadiusValue: CGFloat = -1.0 // -1 = capsule
    var stretchScale: CGPoint = CGPoint(x: 1, y: 1)
    var shapeOffset: CGPoint = .zero
    var fingerLight: LGFingerLight?
    var glassTint: UIColor?
    var mergeShapes: [(frame: CGRect, cornerRadius: CGFloat)] = []
    var mergeSmoothing: CGFloat = 6.0

    // Padding for drop shadow & hairline outset so edges are never clipped
    private let paddingPt: CGFloat = 24.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = false
        metalLayer.isOpaque = false
        metalLayer.presentsWithTransaction = false
        if let device = LGMetalContext.shared?.device {
            metalLayer.device = device
        }
        layer.addSublayer(metalLayer)
        Self.activeSurfaces.add(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let scale = window?.screen.scale {
            metalLayer.contentsScale = scale
            invalidateBackdrop()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            cachedBackdrop = nil
            lastCaptureTime = 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            renderFrame(forceCapture: true)
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.invalidateBackdrop()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                guard let self, self.window != nil, !self.isHidden else { return }
                self.invalidateBackdrop()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layerFrame = bounds.insetBy(dx: -paddingPt, dy: -paddingPt)
        let scale = window?.screen.scale ?? UIScreen.main.scale
        metalLayer.contentsScale = scale
        if metalLayer.frame != layerFrame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.frame = layerFrame
            metalLayer.drawableSize = CGSize(
                width: max(1, ceil(layerFrame.width * scale)),
                height: max(1, ceil(layerFrame.height * scale))
            )
            CATransaction.commit()
        }
    }

    var continuousUpdate: Bool = false

    func pauseRendering() {
        cachedBackdrop = nil
        cachedContent = nil
        outputTexture = nil
    }

    func invalidateBackdrop() {
        lastCaptureTime = 0
        renderFrame(forceCapture: true)
    }

    private func ensureOutputTexture(device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        guard width > 0, height > 0 else { return nil }
        if let existing = outputTexture, existing.width == width, existing.height == height {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        outputTexture = device.makeTexture(descriptor: desc)
        return outputTexture
    }

    func renderFrame(forceCapture: Bool = false) {
        guard let ctx = LGMetalContext.shared,
              let win = window,
              !isHidden, alpha > 0.005,
              !bounds.isEmpty else {
            return
        }

        let scale = win.screen.scale
        let layerFrame = bounds.insetBy(dx: -paddingPt, dy: -paddingPt)
        let drawW = max(1, ceil(layerFrame.width * scale))
        let drawH = max(1, ceil(layerFrame.height * scale))
        if metalLayer.frame != layerFrame || metalLayer.drawableSize.width != drawW || metalLayer.drawableSize.height != drawH {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.contentsScale = scale
            metalLayer.frame = layerFrame
            metalLayer.drawableSize = CGSize(width: drawW, height: drawH)
            CATransaction.commit()
        }

        let effectiveStyle = (traitCollection.userInterfaceStyle != .unspecified)
            ? traitCollection.userInterfaceStyle
            : win.traitCollection.userInterfaceStyle
        let systemDark = (effectiveStyle == .dark)
        let now = CACurrentMediaTime()
        let winRect = convert(layerFrame, to: win)

        var mapTransformOverride: SIMD4<Float>? = nil
        var densityOverride: Float? = nil
        let isDark: Bool

        if let comp = compositeBackdropSurface {
            // 1:1 original renderer.ts: lens samples the underlying glass surface's rendered outputTexture
            // (already blurred, tinted, and lit by the bar glass), never the raw page behind the bar.
            if comp.outputTexture == nil {
                comp.renderFrame(forceCapture: false)
            }
            guard let compTex = comp.outputTexture, !comp.lastOutputWinRect.isEmpty else { return }
            cachedBackdrop = compTex
            detectedDarkness = comp.detectedDarkness
            isDark = comp.lastResolvedDark
            lastResolvedDark = isDark

            let bgRect = comp.lastOutputWinRect
            let invW = Float(1.0 / bgRect.width)
            let invH = Float(1.0 / bgRect.height)
            mapTransformOverride = SIMD4<Float>(
                invW,
                invH,
                Float(winRect.minX - bgRect.minX) * invW,
                Float(winRect.minY - bgRect.minY) * invH
            )
            densityOverride = Float(compTex.width) * invW

            if isLens, let srcView = contentSourceView {
                let srcRect = comp.convert(comp.bounds.insetBy(dx: -comp.paddingPt, dy: -comp.paddingPt), to: srcView)
                cachedContent = contentCapturer.captureViewContent(
                    view: srcView,
                    regionInView: srcRect,
                    scale: min(scale, 2.0),
                    device: ctx.device
                )
            } else {
                cachedContent = nil
            }
        } else if let shared = sharedBackdropSurface,
           let sharedTex = shared.cachedBackdrop,
           !shared.lastCapturedWinRect.isEmpty {
            cachedBackdrop = sharedTex
            detectedDarkness = shared.detectedDarkness
            isDark = shared.lastResolvedDark

            let bgRect = shared.lastCapturedWinRect
            let invW = Float(1.0 / bgRect.width)
            let invH = Float(1.0 / bgRect.height)
            mapTransformOverride = SIMD4<Float>(
                invW,
                invH,
                Float(winRect.minX - bgRect.minX) * invW,
                Float(winRect.minY - bgRect.minY) * invH
            )
            densityOverride = Float(sharedTex.width) * invW

            if isLens, let srcView = contentSourceView {
                let sharedLayerFrame = shared.bounds.insetBy(dx: -shared.paddingPt, dy: -shared.paddingPt)
                let srcRect = shared.convert(sharedLayerFrame, to: srcView)
                cachedContent = contentCapturer.captureViewContent(
                    view: srcView,
                    regionInView: srcRect,
                    scale: min(scale, 2.0),
                    device: ctx.device
                )
            } else {
                cachedContent = nil
            }
        } else {
            let minInterval: CFTimeInterval = backdropCapturer.lastUsedGPUHierarchy ? (1.0 / 8.0) : (1.0 / 12.0)
            let needCapture = forceCapture || cachedBackdrop == nil || (now - lastCaptureTime) >= minInterval
            if needCapture {
                var excluded: [UIView] = [self]
                if !isLens, let sv = superview { excluded.append(sv) }
                if let bar = excludedBar { excluded.append(bar) }
                excluded.append(contentsOf: extraExcludedViews)

                let captureScale = isLens ? min(scale, 1.5) : 0.4
                var sampledDarkness: Float = detectedDarkness
                if let tex = backdropCapturer.captureWindowBackdrop(
                    window: win,
                    regionInWindow: winRect,
                    scale: captureScale,
                    excluding: excluded,
                    device: ctx.device,
                    darkHint: systemDark,
                    outDarkness: &sampledDarkness
                ) {
                    cachedBackdrop = tex
                    lastCapturedWinRect = winRect
                    detectedDarkness = sampledDarkness
                    lastCaptureTime = now
                }
            }

            let appMode = LUI27Config.shared.appearanceMode
            if appMode == LGAppearanceMode.light.rawValue {
                isDark = false
            } else if appMode == LGAppearanceMode.dark.rawValue {
                isDark = true
            } else {
                isDark = systemDark
            }
            lastResolvedDark = isDark
            if !isLens && lastReportedDark != isDark {
                lastReportedDark = isDark
                onToneChanged?(isDark)
            }

            if isLens, let srcView = contentSourceView {
                let srcRect = convert(layerFrame, to: srcView)
                cachedContent = contentCapturer.captureViewContent(
                    view: srcView,
                    regionInView: srcRect,
                    scale: scale,
                    device: ctx.device
                )
            } else {
                cachedContent = nil
            }
        }

        guard let backdrop = cachedBackdrop,
              let drawable = metalLayer.nextDrawable(),
              let cmd = ctx.commandQueue.makeCommandBuffer() else {
            return
        }

        var tintR: CGFloat = 0, tintG: CGFloat = 0, tintB: CGFloat = 0, tintA: CGFloat = 0
        if let tint = glassTint {
            tint.getRed(&tintR, green: &tintG, blue: &tintB, alpha: &tintA)
        }

        let rad: CGFloat = cornerRadiusValue < 0
            ? min(bounds.width, bounds.height) * 0.5
            : cornerRadiusValue

        let effectiveOpacity: CGFloat = isLens ? (alpha * CGFloat(max(0.0, min(1.0, lensLift)))) : alpha

        let renderTarget: MTLTexture
        let blitToDrawable: Bool
        if keepOutputTexture,
           let outTex = ensureOutputTexture(device: ctx.device, width: drawable.texture.width, height: drawable.texture.height) {
            renderTarget = outTex
            blitToDrawable = true
        } else {
            renderTarget = drawable.texture
            blitToDrawable = false
        }

        let ok = bridge.encodeLiquidGlass(
            commandBuffer: cmd,
            device: ctx.device,
            blurPipeline: ctx.blurPipelineState,
            glassPipeline: ctx.glassPipelineState,
            originalSourceTexture: backdrop,
            itemTexture: cachedContent,
            clearItemTexture: ctx.clearEmptyTexture,
            destinationTexture: renderTarget,
            viewSizePx: SIMD2<Float>(Float(drawW), Float(drawH)),
            paddingPt: CGPoint(x: paddingPt, y: paddingPt),
            cornerRadiusPt: rad,
            stretchScale: stretchScale,
            shapeOffsetPt: shapeOffset,
            scale: scale,
            opacity: effectiveOpacity,
            isDark: isDark,
            isLens: isLens,
            liftedMaterial: liftedMaterial,
            lensLift: lensLift,
            tintRed: tintR,
            tintGreen: tintG,
            tintBlue: tintB,
            tintAlpha: tintA,
            glowAmount: fingerLight?.amount ?? 0,
            glowFill: fingerLight?.fill ?? 0,
            glowCenterPt: CGPoint(x: CGFloat(fingerLight?.x ?? 0), y: CGFloat(fingerLight?.y ?? 0)),
            glowRadiusPt: fingerLight?.radius ?? 40,
            mergeShapes: mergeShapes,
            mergeSmoothingPt: mergeSmoothing,
            viewportRect: nil,
            backdropMapTransform: mapTransformOverride,
            backdropDensityPt: densityOverride
        )

        if ok {
            if blitToDrawable {
                if let blit = cmd.makeBlitCommandEncoder() {
                    let size = MTLSize(width: renderTarget.width, height: renderTarget.height, depth: 1)
                    blit.copy(
                        from: renderTarget,
                        sourceSlice: 0,
                        sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: size,
                        to: drawable.texture,
                        destinationSlice: 0,
                        destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                    blit.endEncoding()
                }
                lastOutputWinRect = winRect
            }
            cmd.present(drawable)
            cmd.commit()
            if let cb = onPresent {
                DispatchQueue.main.async { cb() }
            }
        }
    }
}
