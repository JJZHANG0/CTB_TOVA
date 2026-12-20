import ARKit
import Darwin

/// The model name is for display only. The rear AR session, not a marketing
/// name or the presence of a front TrueDepth camera, decides how to range.
struct RearRanging {
    let identifier: String
    let supportsDepth: Bool
    let supportsDoorMesh: Bool

    static let current: RearRanging = {
        #if targetEnvironment(simulator)
        let identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "iPhone"
        return RearRanging(identifier: identifier, supportsDepth: false, supportsDoorMesh: false)
        #else
        var system = utsname()
        let result = uname(&system)
        let identifier = withUnsafeBytes(of: &system.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        let supported = ARWorldTrackingConfiguration.isSupported &&
            ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
        return RearRanging(identifier: result == 0 ? identifier : "iPhone",
                           supportsDepth: supported,
                           supportsDoorMesh: supported && ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification))
        #endif
    }()

    var modelName: String {
        let name = Self.names[identifier] ?? identifier
        #if targetEnvironment(simulator)
        return name + "（模拟器）"
        #else
        return name
        #endif
    }

    func configure(_ configuration: ARWorldTrackingConfiguration) {
        configuration.planeDetection.formUnion([.horizontal, .vertical])
        guard supportsDepth else { return }
        configuration.frameSemantics.insert(.sceneDepth)
        if supportsDoorMesh { configuration.sceneReconstruction = .meshWithClassification }
    }

    func depth(in frame: ARFrame) -> ARDepthData? {
        guard supportsDepth, let data = frame.sceneDepth, data.confidenceMap != nil else { return nil }
        return data
    }

    func mode(running: Bool, receivingDepth: Bool) -> String {
        guard supportsDepth else { return "视觉估算" }
        guard running else { return "LiDAR 优先" }
        return receivingDepth ? "LiDAR + 视觉估算" : "视觉估算（等待深度）"
    }

    // iPhone product identifiers from Xcode device profiles. Unknown models
    // still use all supported features and display the raw hardware identifier.
    private static let names: [String: String] = [
        "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max", "iPhone11,6": "iPhone XS Max",
        "iPhone11,8": "iPhone XR", "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE（第 2 代）",
        "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max", "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,6": "iPhone SE（第 3 代）",
        "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e", "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air", "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro", "iPhone19,3": "iPhone 18 Pro Max", "iPhone19,4": "iPhone Duo"
    ]
}
