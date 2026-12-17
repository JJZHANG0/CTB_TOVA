import CoreML
import Vision
import ARKit

struct SeenObject {
    let name: String
    let rect: CGRect
    let distance: Float?

    func describe() -> String {
        let direction = rect.midX < 0.33 ? "镜头左侧" : rect.midX > 0.67 ? "镜头右侧" : "镜头前方"
        var text = direction + "可能有" + name
        guard let distance else { return text }
        text += String(format: "，约 %.1f 米", (distance * 5).rounded()/5)
        return text
    }
}

final class ObjectDetector {
    private var model: VNCoreMLModel?

    // First use may compile a device-specific model. Warm it on the same
    // serial queue as real detection, with no camera access or saved images.
    func prepare() {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        _ = try? detect(VNImageRequestHandler(ciImage: image), depth: nil, orientation: .up)
    }

    private let names = [
        "person": "人", "bicycle": "自行车", "car": "汽车", "motorcycle": "摩托车",
        "airplane": "飞机", "bus": "公交车", "train": "火车", "truck": "卡车", "boat": "船",
        "traffic light": "信号灯", "fire hydrant": "消防栓", "stop sign": "停车标志",
        "parking meter": "停车计时器", "bench": "长椅", "bird": "鸟", "cat": "猫",
        "dog": "狗", "horse": "马", "sheep": "羊", "cow": "牛", "elephant": "大象",
        "bear": "熊", "zebra": "斑马", "giraffe": "长颈鹿", "backpack": "背包",
        "umbrella": "雨伞", "handbag": "手提包", "tie": "领带", "suitcase": "行李箱",
        "frisbee": "飞盘", "skis": "滑雪板", "snowboard": "单板滑雪板", "sports ball": "球",
        "kite": "风筝", "baseball bat": "棒球棒", "baseball glove": "棒球手套",
        "skateboard": "滑板", "surfboard": "冲浪板", "tennis racket": "网球拍",
        "bottle": "瓶子", "wine glass": "高脚杯", "cup": "杯子", "fork": "叉子",
        "knife": "刀", "spoon": "勺子", "bowl": "碗", "banana": "香蕉", "apple": "苹果",
        "sandwich": "三明治", "orange": "橙子", "broccoli": "西兰花", "carrot": "胡萝卜",
        "hot dog": "热狗", "pizza": "披萨", "donut": "甜甜圈", "cake": "蛋糕",
        "chair": "椅子", "couch": "沙发", "potted plant": "盆栽", "bed": "床",
        "dining table": "桌子", "toilet": "马桶", "tv": "电视", "laptop": "笔记本电脑",
        "mouse": "鼠标", "remote": "遥控器", "keyboard": "键盘", "cell phone": "手机",
        "microwave": "微波炉", "oven": "烤箱", "toaster": "烤面包机", "sink": "水槽",
        "refrigerator": "冰箱", "book": "书", "clock": "钟", "vase": "花瓶",
        "scissors": "剪刀", "teddy bear": "玩具熊", "hair drier": "吹风机", "toothbrush": "牙刷"
    ]

    func detect(_ handler: VNImageRequestHandler, depth: ARDepthData?, orientation: CGImagePropertyOrientation) throws -> [SeenObject] {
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
            let center = RearCameraProjection.depthPoint(for: CGPoint(x: box.midX, y: box.midY), orientation: orientation)
            let range = center.flatMap { depth?.centralDistance(x: $0.x, y: $0.y, radius: min(0.025, min(box.width, box.height)/5)) }
            return SeenObject(name:names[label.identifier] ?? "物体", rect:box, distance:range)
        }
    }
}
