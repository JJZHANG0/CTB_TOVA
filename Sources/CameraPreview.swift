import SwiftUI
import MetalKit
import CoreImage

/// Displays the latest captured buffer independently of detector completion.
final class CameraDisplay {
    weak var view: CameraSurface?
    func present(_ buffer: CVPixelBuffer) {
        view?.buffer = buffer
        view?.setNeedsDisplay()
    }
}

final class CameraSurface: MTKView {
    var buffer: CVPixelBuffer?
    lazy var renderer = CIContext(mtlDevice: device!)
    lazy var queue = device?.makeCommandQueue()
    override func draw(_ rect: CGRect) {
        guard device != nil, let buffer, let drawable = currentDrawable, let command = queue?.makeCommandBuffer() else { return }
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let scale = max(drawableSize.width / image.extent.width, drawableSize.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let cropped = scaled.transformed(by: CGAffineTransform(translationX: (drawableSize.width-scaled.extent.width)/2, y: (drawableSize.height-scaled.extent.height)/2))
        renderer.render(cropped, to: drawable.texture, commandBuffer: command, bounds: CGRect(origin: .zero, size: drawableSize), colorSpace: CGColorSpaceCreateDeviceRGB())
        command.present(drawable)
        command.commit()
    }
}
struct CameraPreview: UIViewRepresentable {
    let display: CameraDisplay
    func makeUIView(context: Context) -> CameraSurface {
        let view = CameraSurface(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        display.view = view
        return view
    }
    func updateUIView(_ view: CameraSurface, context: Context) {}
}
