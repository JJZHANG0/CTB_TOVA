import CoreML
import Vision
import ARKit

struct SeenObject {
    let name: String
    let rect: CGRect
    let distance: Float?
    let time: TimeInterval

    func describe(previous: [SeenObject], detailed: Bool) -> String {
        let direction = rect.midX < 0.33 ? "镜头左侧" : rect.midX > 0.67 ? "镜头右侧" : "镜头前方"
        var text = direction + "可能有" + name
        guard let distance else { return text }
        text += String(format: "，约 %.1f 米", (distance * 5).rounded()/5)
        let matches = previous.filter { candidate in
            guard candidate.name == name else { return false }
            let overlap = rect.intersection(candidate.rect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            let combined = rect.width * rect.height + candidate.rect.width * candidate.rect.height - area
            return combined > 0 && area / combined > 0.65
        }
        if detailed, matches.count == 1, let old = matches.first, let before = old.distance {
            let elapsed = time - old.time
            if elapsed > 0.35 && elapsed < 1.6 {
                let closing = Double(before-distance) / elapsed
                if closing > 0.5 && closing < 4 { text += "，与镜头的距离正在缩短" }
            }
        }
        return text
    }
}

final class ObjectDetector {
    private var model: VNCoreMLModel?
    private let names = ["person":"人","chair":"椅子","dining table":"桌子","bicycle":"自行车","car":"汽车","motorcycle":"摩托车","bus":"公交车","truck":"卡车","couch":"沙发","cup":"杯子","bottle":"瓶子","backpack":"背包","cell phone":"手机","cat":"猫","dog":"狗","bench":"长椅","bed":"床","laptop":"笔记本电脑","tv":"电视","traffic light":"信号灯","toilet":"马桶","umbrella":"雨伞","book":"书"]
    func detect(_ handler: VNImageRequestHandler, depth: ARDepthData?, time: TimeInterval) throws -> [SeenObject] {
        if model == nil {
            guard let url = Bundle.main.url(forResource:"yolov8n",withExtension:"mlmodelc") else { throw CocoaError(.fileNoSuchFile) }
            model = try VNCoreMLModel(for: MLModel(contentsOf:url, configuration: MLModelConfiguration()))
        }
        guard let model else { return [] }
        let request = VNCoreMLRequest(model:model)
        request.imageCropAndScaleOption = .scaleFit
        try handler.perform([request])
        return (request.results as? [VNRecognizedObjectObservation] ?? []).compactMap { object in
            guard let label = object.labels.first, object.confidence >= 0.52, label.confidence >= 0.52 else { return nil }
            let box = object.boundingBox
            let range = depth?.centralDistance(x: 1-box.midY, y: 1-box.midX, radius: min(0.025, min(box.width,box.height)/5))
            return SeenObject(name:names[label.identifier] ?? label.identifier, rect:box, distance:range,time:time)
        }
    }
}
