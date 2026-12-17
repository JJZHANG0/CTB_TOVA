import SwiftUI
import CoreImage
import AVFoundation

enum RearCameraProjection {
    struct Rotations {
        let capture: CGImagePropertyOrientation
        let preview: CGImagePropertyOrientation
    }

    private static func screenOrientation(_ interface: UIInterfaceOrientation) -> CGImagePropertyOrientation? {
        switch interface {
        case .landscapeRight: return .up
        case .landscapeLeft: return .down
        case .portrait: return .right
        case .portraitUpsideDown: return .left
        default: return nil
        }
    }

    private static let clockwise: [CGImagePropertyOrientation] = [.up, .right, .down, .left]

    private static func quarterTurn(_ degrees: CGFloat?, previous: CGImagePropertyOrientation?) -> CGImagePropertyOrientation? {
        guard let degrees, degrees.isFinite else { return nil }
        let angle = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if let previous, let index = clockwise.firstIndex(of: previous) {
            let delta = abs(angle - CGFloat(index * 90))
            if min(delta, 360 - delta) < 55 { return previous }
        }
        return clockwise[Int((angle / 90).rounded()) % 4]
    }

    static func orientation(interface: UIInterfaceOrientation, cameraUp: SIMD2<Float>?,
                            previous: CGImagePropertyOrientation?) -> CGImagePropertyOrientation {
        // In ARKit's gravity-aligned world the native sensor's +y points up
        // when landscapeRight is level. A firmly mounted phone can be turned
        // over while interface rotation is locked or mid-transition.
        if let up = cameraUp, simd_length(up) >= 0.35 {
            // Project gravity into the camera image. A pitched chest mount still
            // gives a strong roll measurement even though neither component is 0.8.
            let degrees = CGFloat(atan2(-up.x, up.y)) * 180 / .pi
            if let rotation = quarterTurn(degrees, previous: previous) { return rotation }
        }
        return previous ?? screenOrientation(interface) ?? .up
    }

    static func rotations(interface: UIInterfaceOrientation, cameraUp: SIMD2<Float>?, previous: CGImagePropertyOrientation?,
                          captureDegrees: CGFloat?, previewDegrees: CGFloat?, previousInterface: UIInterfaceOrientation? = nil) -> Rotations {
        let screenTurned = previousInterface.flatMap(screenOrientation) != nil && screenOrientation(interface) != nil && previousInterface != interface
        let priorCapture = screenTurned ? nil : previous
        let capture = quarterTurn(captureDegrees, previous: priorCapture)
            ?? orientation(interface: interface, cameraUp: cameraUp, previous: priorCapture)
        // ARKit delivers landscape-native pixels. Orient the UIImage for the
        // window it is actually drawn into. A preview-layer compensation angle
        // can differ while the phone is turned against interface rotation lock.
        let preview = screenOrientation(interface) ?? quarterTurn(previewDegrees, previous: nil) ?? capture
        return Rotations(capture: capture, preview: preview)
    }

    /// Vision returns lower-left-origin coordinates in the upright image.
    /// AR scene depth is indexed from the top left of the unrotated sensor.
    static func depthPoint(for vision: CGPoint, orientation: CGImagePropertyOrientation) -> CGPoint? {
        switch orientation {
        case .up: return CGPoint(x: vision.x, y: 1 - vision.y)
        case .down: return CGPoint(x: 1 - vision.x, y: vision.y)
        case .right: return CGPoint(x: 1 - vision.y, y: 1 - vision.x)
        case .left: return CGPoint(x: vision.y, y: vision.x)
        default: return nil
        }
    }
}

/// Displays the latest captured buffer independently of detector completion.
final class CameraDisplay: ObservableObject {
    @Published private(set) var aspectRatio: CGFloat?
    weak var view: CameraSurface?
    private var previousInterface: UIInterfaceOrientation?
    private var camera: AVCaptureDevice?
    private var coordinator: AVCaptureDevice.RotationCoordinator?

    func start(camera: AVCaptureDevice?) {
        previousInterface = nil
        coordinator = nil
        self.camera = camera
    }

    func stop() {
        previousInterface = nil
        coordinator = nil
        camera = nil
        MainActor.assumeIsolated {
            aspectRatio = nil
            view?.clear()
        }
    }

    func rotations(cameraUp: SIMD2<Float>?, previous: CGImagePropertyOrientation?) -> RearCameraProjection.Rotations {
        MainActor.assumeIsolated {
            let scene = view?.window?.windowScene ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            let layer = view?.window == nil ? nil : view?.layer
            if let camera, coordinator == nil || coordinator?.previewLayer !== layer {
                coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: layer)
            }
            let interface = scene?.effectiveGeometry.interfaceOrientation ?? .unknown
            defer { if interface != .unknown { previousInterface = interface } }
            return RearCameraProjection.rotations(interface: interface,
                                                  cameraUp: cameraUp, previous: previous,
                                                  captureDegrees: coordinator?.videoRotationAngleForHorizonLevelCapture,
                                                  previewDegrees: layer == nil ? nil : coordinator?.videoRotationAngleForHorizonLevelPreview,
                                                  previousInterface: previousInterface)
        }
    }

    func present(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        MainActor.assumeIsolated {
            let width = CGFloat(CVPixelBufferGetWidth(buffer)), height = CGFloat(CVPixelBufferGetHeight(buffer))
            guard width > 0, height > 0 else { return }
            let upright = orientation == .left || orientation == .right
            let ratio = upright ? height / width : width / height
            if aspectRatio != ratio { aspectRatio = ratio }
            view?.present(buffer, orientation: orientation)
        }
    }
}

enum CameraPreviewCorrection: String, CaseIterable {
    case automatic, rotate180, flipVertical

    var title: String {
        switch self {
        case .automatic: return "自动"
        case .rotate180: return "旋转 180°"
        case .flipVertical: return "上下翻转"
        }
    }

    fileprivate var imageOrientation: UIImage.Orientation {
        switch self {
        case .automatic: return .up
        case .rotate180: return .down
        case .flipVertical: return .downMirrored
        }
    }
}

final class CameraSurface: UIImageView {
    weak var display: CameraDisplay?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            display?.view = self
        } else if display?.view === self {
            display?.view = nil
        }
    }

    var correction: CameraPreviewCorrection = .automatic {
        didSet { if correction != oldValue { displayImage() } }
    }
    private let queue = DispatchQueue(label: "tova.camera.preview", qos: .userInteractive)
    private let renderer = CIContext(options: [.cacheIntermediates: false])
    private var currentImage: CGImage?
    private var revision: UInt = 0
    private var orientation: CGImagePropertyOrientation?
    private var rendering = false
    private var nextFrame: TimeInterval = 0

    // SwiftUI must size the view from the card, never from the raw number
    // of pixels in the most recently rendered camera image.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFit
        backgroundColor = .black
        isOpaque = true
    }

    required init?(coder: NSCoder) { fatalError("CameraSurface is created programmatically") }

    func clear() {
        revision &+= 1
        orientation = nil
        currentImage = nil
        image = nil
        nextFrame = 0
    }

    func present(_ buffer: CVPixelBuffer, orientation newOrientation: CGImagePropertyOrientation) {
        if orientation != newOrientation { clear(); orientation = newOrientation }
        let now = CACurrentMediaTime()
        guard !rendering, now >= nextFrame, bounds.width > 0, bounds.height > 0 else { return }
        let scale = max(1, traitCollection.displayScale)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let token = revision
        rendering = true
        nextFrame = now + 1.0 / 20
        queue.async { [weak self, renderer] in
            let output = Self.thumbnail(buffer, orientation: newOrientation, fitting: size, renderer: renderer)
            DispatchQueue.main.async {
                guard let self else { return }
                self.rendering = false
                if self.revision == token, let output { self.show(output) }
            }
        }
    }

    nonisolated static func thumbnail(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                                      fitting size: CGSize, renderer: CIContext) -> CGImage? {
        let upright = CIImage(cvPixelBuffer: buffer).oriented(orientation)
        let factor = min(1, size.width / upright.extent.width, size.height / upright.extent.height)
        let scaled = upright.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        return renderer.createCGImage(scaled, from: scaled.extent)
    }

    func show(_ source: CGImage) {
        currentImage = source
        displayImage()
    }

    private func displayImage() {
        image = currentImage.map { UIImage(cgImage: $0, scale: 1, orientation: correction.imageOrientation) }
    }
}
struct CameraPreview: UIViewRepresentable {
    let display: CameraDisplay
    var correction: CameraPreviewCorrection = .automatic
    func makeUIView(context: Context) -> CameraSurface {
        let view = CameraSurface(frame: .zero)
        view.correction = correction
        view.display = display
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CameraSurface, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }
    func updateUIView(_ view: CameraSurface, context: Context) { view.correction = correction }
}
