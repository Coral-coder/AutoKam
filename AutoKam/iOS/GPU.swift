#if os(iOS)
import CoreImage
import Metal
import Vision
import CoreML
import VideoToolbox
import CoreVideo

/// One Core Image context for the whole app, drawing on the GPU through Metal. Apple's guide:
/// contexts are heavyweight, so make one early and reuse it. Low priority keeps these renders
/// (live view, the 8-bit copy for hand reading, the exposure look) from slowing the screen.
enum GPU {
    static let device = MTLCreateSystemDefaultDevice()

    static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .priorityRequestLow: true]
        if let device { return CIContext(mtlDevice: device, options: options) }
        return CIContext(options: options)
    }()

    /// Runs a Vision request's main work on the Neural Engine when Vision says it can, which
    /// takes the least power; otherwise leaves the choice to Vision.
    static func preferNeuralEngine(_ request: VNRequest) {
        guard let devices = try? request.supportedComputeStageDevices,
              let main = devices[.main] else { return }
        for device in main {
            if case .neuralEngine = device {
                request.setComputeDevice(device, for: .main)
                return
            }
        }
    }
}

/// Makes a smaller copy of a camera frame (same pixel format) for hand and face reading, so
/// Vision works on about 1280 px instead of 4K and the camera's own buffer goes back to the
/// camera at once. One VTPixelTransferSession and one buffer pool, reused. Use from one queue
/// (the capture queue).
final class FrameScaler {
    private let longest: Int
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0, poolHeight = 0
    private var poolFormat: OSType = 0

    init(longest: Int = 1280) {
        self.longest = longest
    }

    deinit {
        if let session { VTPixelTransferSessionInvalidate(session) }
    }

    /// The smaller copy, or the frame itself when it's already small or the copy can't be made.
    func scaled(_ source: CVPixelBuffer) -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        let side = max(width, height)
        guard side > longest else { return source }
        let scale = Double(longest) / Double(side)
        // Even sizes, for the half-size colour planes.
        let outW = max(2, Int(Double(width) * scale) & ~1)
        let outH = max(2, Int(Double(height) * scale) & ~1)
        let format = CVPixelBufferGetPixelFormatType(source)
        if session == nil {
            var created: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &created) == noErr,
                  created != nil else { return source }
            session = created
        }
        if pool == nil || poolWidth != outW || poolHeight != outH || poolFormat != format {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created) == kCVReturnSuccess,
                  created != nil else { return source }
            pool = created
            poolWidth = outW; poolHeight = outH; poolFormat = format
        }
        guard let session, let pool else { return source }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess, let out = made,
              VTPixelTransferSessionTransferImage(session, from: source, to: out) == noErr else { return source }
        return out
    }
}
#endif
