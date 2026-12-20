import UIKit
import Vision

@main enum Checks {
    static func line(_ text: String, x: CGFloat = 0.12, y: CGFloat = 0.66, h: CGFloat = 0.065, score: Float = 0.96) -> AttentionLine {
        AttentionLine(text: text, box: CGRect(x: x, y: y, width: 0.34, height: h), confidence: score)
    }

    static func main() throws {
        let trailBoards = BoardReading.extract([line("罗森"), line("卫生间 →", x: 0.58), line("罗森")])
        precondition(trailBoards.count == 2 && trailBoards[0].shop && !trailBoards[1].shop)
        precondition(trailBoards[1].spoken.contains("向右") && trailBoards[1].x > 0.64)
        let poster = BoardReading.extract([line("通知"), line("周一闭馆", y: 0.55)])
        precondition(poster.first?.text.contains("周一闭馆") == true)
        precondition(BoardReading.extract([line("1234"), line("超市", score: 0.3), line("出口设计方案")]).isEmpty)
        let exitA = line("A 出口", x: 0.06), exitB = line("B 出口", x: 0.49)
        let right = AttentionLine(text: "→", box: CGRect(x: 0.42, y: 0.66, width: 0.05, height: 0.065), confidence: 0.95)
        let clear = BoardReading.extract([exitA, right])
        precondition(clear.count == 1 && clear[0].x < 0.36 && clear[0].spoken.contains("向右"))
        for ambiguous in [[exitA, right, exitB], [exitB, right, exitA]] {
            let readings = BoardReading.extract(ambiguous)
            precondition(readings.count == 2 && !readings.contains(where: { $0.spoken.contains("向右") }))
        }
        let inline = BoardReading.extract([line("A 出口 ←", x: 0.06), right])
        precondition(inline.first?.spoken.contains("向左") == true && inline.first?.spoken.contains("向右") == false)
        let notice = BoardReading.extract([line("公告"), line("扫码领优惠", y: 0.56), line("周一闭馆", y: 0.47)])
        precondition(notice.first?.text == "公告，周一闭馆")
        let bus = AttentionSigns.read([line("公交站牌"), line("52 路", y: 0.53)])
        precondition(bus.transit == "52 路" && bus.place == .bus && !bus.signal)
        let metro = AttentionSigns.read([line("地铁站：静安寺"), line("2号线 →", y: 0.54)])
        precondition(metro.transit != nil && metro.place == .metro)
        let tickets = AttentionSigns.read([line("售票处 →"), line("地铁站", y: 0.54)])
        precondition(tickets.transit != nil && tickets.place == .tickets)
        let other = AttentionSigns.read([line("PLATFORM 3"), line("EXIT B →", y: 0.54)])
        precondition(other.transit != nil && other.place == .general)
        let next = AttentionSigns.read([line("下一站：人民广场"), line("1 号线", y: 0.53)])
        precondition(next.transit == "下一站 人民广场")
        let changed = AttentionSigns.read([line("下一站：新闸路"), line("1 号线", y: 0.53)])
        let named = AttentionSigns.read([line("静安寺站"), line("2号线", y: 0.53)])
        precondition(named.transit == "静安寺站")

        for input in [[line("23")], [line("绿灯"), line("18", y: 0.54)], [line("行人过街"), line("16", y: 0.54)],
                      [line("Line 2 →")], [line("售票处", h: 0.025), line("出口", y: 0.55)],
                      [line("下一站是什么？")], [line("地铁站设计讨论"), line("产品设计会议", y: 0.53)],
                      [line("21路"), line("售票处", x: 0.65, y: 0.08, h: 0.025)], [line("BUS STOP", score: 0.4)],
                      [line("下一站 人民广场"), line("开发需求", y: 0.54), line("测试 1 号线", y: 0.47)]] {
            let read = AttentionSigns.read(input)
            precondition(read.transit == nil && !read.signal, "Office/digits must not trigger: " + input[0].text)
        }
        for caption in ["售票处", "售票厅", "售票机"] {
            let solo = AttentionSigns.read([line(caption)])
            var ticketHistory = AttentionHistory()
            precondition(solo.place == .tickets && solo.transit == caption)
            precondition(!ticketHistory.text(solo, time: 0).transit && ticketHistory.text(solo, time: 1.5).transit)
            for bad in [[line(caption, h: 0.02)], [line(caption, score: 0.5)],
                        [line(caption), line("扫码领优惠券", y: 0.55)], [line(caption), line("需求会议", y: 0.55)],
                        [line("网购" + caption + "推荐")]] {
                precondition(AttentionSigns.read(bad).transit == nil)
            }
        }
        let boardA = AttentionSigns.read([line("地铁站"), line("A 出口 ←", y: 0.54)])
        let boardB = AttentionSigns.read([line("地铁站"), line("B 出口 →", y: 0.54)])
        let reverse = AttentionSigns.read([line("A 出口 →", y: 0.54), line("地铁站")])
        let reorderedA = AttentionSigns.read([line("A 出口 ⬅", y: 0.54), line("地铁站")])
        precondition(boardA.transit != boardB.transit && boardA.transit != reverse.transit && boardA.transit == reorderedA.transit)
        var boards = AttentionHistory()
        precondition(!boards.text(boardA, time: 0).transit && boards.text(reorderedA, time: 1.4).transit)
        let idA = boards.transitID
        precondition(!boards.text(boardA, time: 2.8).transit && boards.transitID == idA)
        precondition(!boards.text(boardB, time: 4.2).transit && boards.text(boardB, time: 5.6).transit && idA != boards.transitID)
        let light = AttentionSigns.read([line("人行横道"), line("倒计时 18", y: 0.56)])
        precondition(light.signal && !AttentionSigns.read([line("人行横道"), line("倒计时 18", x: 0.6, y: 0.12)]).signal)
        precondition(AttentionSigns.read([line("行人倒计时")]).signal)
        precondition(AttentionSigns.read([line("WAIT FOR WALK SIGNAL")]).signal)
        precondition(!AttentionSigns.read([line("倒计时 18")]).signal)

        var history = AttentionHistory()
        precondition(history.object(true, time: 0) == nil && !history.isVisible(.signal, now: 0))
        precondition(history.object(true, time: 0.45) == false && history.isVisible(.signal, now: 0.46))
        for i in 1...6 { precondition(history.object(true, time: Double(i)) == nil) }
        precondition(history.object(true, time: 6.6) == true)
        precondition(!history.isVisible(.signal, now: 11) && history.object(true, time: 16) == nil)
        precondition(history.object(true, time: 16.4) == false)
        history = AttentionHistory()
        precondition(history.text(light, time: 0).signal == nil && history.text(light, time: 1.4).signal == false)
        precondition(!history.text(bus, time: 3).transit && history.text(bus, time: 4.5).transit)
        precondition(history.place == .bus && history.isVisible(.transit, now: 4.5))
        for i in 1...65 { precondition(!history.text(bus, time: 4.5 + 1.5 * Double(i)).transit) }
        precondition(!history.text(next, time: 104).transit && history.text(next, time: 105.5).transit)
        precondition(!history.text(changed, time: 107).transit && history.text(changed, time: 108.5).transit)
        precondition(!history.text(next, time: 110).transit && !history.text(next, time: 111.5).transit)
        precondition(!history.isVisible(.transit, now: 116))
        print("Local layout, confidence, office negatives, deduplication, visibility and signal rechecks passed.")

        let buffer = printedSign()
        // A real RGB image containing a red numeric display alone is insufficient.
        let clock = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 250)).image { renderer in
            UIColor.lightGray.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 300, height: 250))
            UIColor.black.setFill()
            renderer.fill(CGRect(x: 90, y: 12, width: 120, height: 135))
            UIColor.darkGray.setFill()
            renderer.fill(CGRect(x: 146, y: 147, width: 9, height: 65))
            ("17" as NSString).draw(at: CGPoint(x: 110, y: 56), withAttributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 56, weight: .bold), .foregroundColor: UIColor.red])
        }.cgImage!
        let clockReading = try AttentionDetector.recognize(pixelBuffer(clock), orientation: .up)
        precondition(!clockReading.signal && clockReading.transit == nil)

        if let directory = CommandLine.arguments.dropFirst().first {
            try checkScenes(directory)
        }
        for caption in ["售票处", "售票厅", "售票机"] {
            let label = printedSign(heading: caption, detail: "", fontSize: caption == "售票处" ? 72 : 54)
            let read = try AttentionDetector.recognize(label, orientation: .up)
            precondition(read.place == .tickets && read.transit == caption)
        }
        let optical = try AttentionDetector.recognize(buffer, orientation: .up)
        precondition(optical.transit != nil && optical.place == .bus, "On-device Vision did not recover the printed bus sign")
        let detector = AttentionDetector()
        var events = [AttentionEvent]()
        detector.onEvent = { event, repeatEvent in
            precondition(Thread.isMainThread && !repeatEvent)
            events.append(event)
        }
        detector.observe(buffer, orientation: .up, seesSignal: false)
        detector.reset()
        let cutoff = Date().addingTimeInterval(10)
        var nextScan = Date().addingTimeInterval(1.45)
        while Date() < cutoff && events.isEmpty {
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            if Date() >= nextScan {
                detector.observe(buffer, orientation: .up, seesSignal: false)
                nextScan = Date().addingTimeInterval(1.45)
            }
        }
        precondition(events == [.transit] && detector.transitPrompt == "画面里有公交站牌。" && detector.isVisible(.transit))
        detector.reset()
        precondition(!detector.isVisible(.transit) && detector.transitPrompt == AttentionEvent.transit.localPrompt)
        print("Real Vision OCR and asynchronous camera-buffer event delivery passed.")
    }

    // Optional shared synthetic signage fixtures. The run never uses personal camera images.
    static func checkScenes(_ folder: String) throws {
        var names = ["red17", "red14", "green17", "bus", "metro", "ticket"]
        if FileManager.default.fileExists(atPath: URL(fileURLWithPath: folder).appendingPathComponent("metro-two.png").path) {
            names.append("metro-two")
        }
        for name in names {
            let file = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            let image = UIImage(contentsOfFile: file.path)!.cgImage!
            let buffer = pixelBuffer(image)
            let result = try AttentionDetector.recognize(buffer, orientation: .up)
            switch name {
            case "bus": precondition(result.transit != nil && result.place == .bus && !result.signal)
            case "metro", "metro-two": precondition(result.transit != nil && result.place == .metro && !result.signal, name)
            case "ticket": precondition(result.transit != nil && result.place == .tickets && !result.signal)
            default:
                precondition(result.signal && result.transit == nil)
                let rotated = try AttentionDetector.recognize(rotatedSensorFrame(buffer), orientation: .down)
                precondition(rotated.signal && rotated.transit == nil)
                let withoutPost = UIGraphicsImageRenderer(size: CGSize(width: image.width, height: image.height)).image { render in
                    UIImage(cgImage: image).draw(in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    UIColor.lightGray.setFill()
                    render.fill(CGRect(x: 0, y: 141, width: image.width, height: image.height - 141))
                }
                let cropped = try AttentionDetector.recognize(pixelBuffer(withoutPost.cgImage!), orientation: .up)
                precondition(!cropped.signal)
            }
        }
        print("External signal and transit fixtures passed, including rotated bi-planar sensor input and unsupported illuminated signs.")
    }

    static func rotatedSensorFrame(_ source: CVPixelBuffer) -> CVPixelBuffer {
        let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source)
        var result: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &result) == kCVReturnSuccess)
        let target = result!
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        let rgb = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self)
        let plane = CVPixelBufferGetBaseAddressOfPlane(target, 0)!.assumingMemoryBound(to: UInt8.self)
        let uv = CVPixelBufferGetBaseAddressOfPlane(target, 1)!.assumingMemoryBound(to: UInt8.self)
        let srcRow = CVPixelBufferGetBytesPerRow(source), yRow = CVPixelBufferGetBytesPerRowOfPlane(target, 0), uvRow = CVPixelBufferGetBytesPerRowOfPlane(target, 1)
        for y in 0..<h {
            for x in 0..<w {
                let i = (h-1-y)*srcRow + (w-1-x)*4
                let r = Int(rgb[i+2]), g = Int(rgb[i+1]), b = Int(rgb[i])
                plane[y*yRow+x] = UInt8(clamping: (77*r+150*g+29*b) >> 8)
                if x.isMultiple(of: 2) && y.isMultiple(of: 2) {
                    let j = (y/2)*uvRow+x
                    uv[j] = UInt8(clamping: 128 + ((-43*r-85*g+128*b) >> 8))
                    uv[j+1] = UInt8(clamping: 128 + ((128*r-107*g-21*b) >> 8))
                }
            }
        }
        return target
    }

    static func printedSign(heading: String = "BUS STOP", detail: String = "ROUTE 73", fontSize: CGFloat = 54) -> CVPixelBuffer {
        let size = CGSize(width: 800, height: 460)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: fontSize), .foregroundColor: UIColor.black]
            (heading as NSString).draw(at: CGPoint(x: 64, y: 115), withAttributes: attributes)
            (detail as NSString).draw(at: CGPoint(x: 64, y: 188), withAttributes: attributes)
        }.cgImage!
        return pixelBuffer(image)
    }

    static func pixelBuffer(_ image: CGImage) -> CVPixelBuffer {
        let size = CGSize(width: image.width, height: image.height)
        var result: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, nil, &result) == kCVReturnSuccess)
        let buffer = result!
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)!
        context.draw(image, in: CGRect(origin: .zero, size: size))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}
