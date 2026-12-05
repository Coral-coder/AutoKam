#if os(iOS)
import CoreImage
import Metal
import Vision
import CoreML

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
#endif
