import Foundation
import Vision

enum AttentionEvent: String {
    case signal, transit

    var localPrompt: String {
        switch self {
        case .signal: return "画面里有交通信号提示。"
        case .transit: return "画面里有公共交通标识。"
        }
    }
}

struct AttentionLine {
    let text: String
    let box: CGRect
    let confidence: Float
}

// Local OCR only. Direction words in the text describe the sign itself,
// independently of where the board appeared in the camera image.
struct BoardReading {
    let text: String
    let x: Double
    let shop: Bool
    var y: Double = 0.5
    var key: String {
        let value = spoken.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        return ["lawson", "罗森便利店"].contains(value) ? "罗森" : value
    }
    var spoken: String {
        var value = text
        for (arrows, word) in [("←⬅", "向左"), ("→➜➔➞➡", "向右"), ("↑⬆", "向前"), ("↓⬇", "向下"),
                               ("↗", "右前方"), ("↖", "左前方"), ("↘", "右下方"), ("↙", "左下方")] {
            for arrow in arrows { value = value.replacingOccurrences(of: String(arrow), with: "，" + word) }
        }
        return value
    }

    static func extract(_ input: [AttentionLine]) -> [Self] {
        let arrows = "←⬅→➜➔➞➡↑⬆↓⬇↗↖↘↙"
        let lines = input.prefix(64).filter {
            $0.confidence >= 0.65 && $0.box.height >= 0.016 && (1...68).contains($0.text.count)
                && $0.text.range(of: #"会议纪要|设计方案|测试用例|需求文档|扫码|优惠|促销|[?？]|https?://"#,
                                 options: [.regularExpression, .caseInsensitive]) == nil
        }
            .sorted { $0.box.midY > $1.box.midY }
        func beside(_ box: CGRect, _ arrow: CGRect) -> Bool {
            let gap = max(box.minX - arrow.maxX, arrow.minX - box.maxX)
            return abs(arrow.midY - box.midY) < box.height * 0.7 && (-0.01..<0.09).contains(gap)
        }
        var result = [Self]()
        for line in lines {
            var text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2 else { continue }
            let name = text.lowercased().replacingOccurrences(of: " ", with: "")
            let landmark = name.range(of: #"^(罗森|lawson|全家|familymart|7-eleven|711便利店|星巴克|starbucks|麦当劳|肯德基|kfc|瑞幸咖啡|luckincoffee|[\p{Han}a-z0-9·]{1,18}(便利店|药房|药店|超市|书店|餐厅|咖啡店|商场|酒店|商厦|广场|银行|医院|图书馆|博物馆|公园|大厦|商店|分店|面包店|购物中心|大学|饭店|茶饮|店))$"#, options: .regularExpression) != nil
            let sign = name.range(of: #"出口|入口|出入口|安全通道|紧急|疏散|停用|维修|关闭|闭馆|禁止|严禁|请勿|注意|小心|警告|告示|通知|公告|提示|施工|绕行|通行|当心|危险|开放时间|营业时间|卫生间|洗手间|厕所|售票|服务台|咨询处|电梯|楼梯|站台|地铁|公交|停车|无障碍|检票|候车|换乘|售票处|站牌|通道|前台|咨询台|售货处|候机|安检|到达|出发|游客中心|服务中心|行李提取|往.{1,12}方向|下一站|号线|^[\p{Han}]{2,10}(路|街|站|大道|巷)$|exit|entrance|restroom|toilet|warning|caution|closed|noentry|busstop|busstation|metrostation|ticketoffice|platform|[←⬅→➜➔➞➡↑⬆↓⬇↗↖↘↙]"#, options: .regularExpression) != nil
            guard landmark || sign else { continue }
            let box = line.box
            // A standalone arrow between two destinations does not identify
            // either one. Only append it when the association is unambiguous.
            if !text.contains(where: arrows.contains) {
                let nearby = lines.filter { $0.text.count == 1 && arrows.contains($0.text) && beside(box, $0.box) }
                if nearby.count == 1, let arrow = nearby.first,
                   !lines.contains(where: { $0.box != box && $0.text.count > 1 && beside($0.box, arrow.box) }) {
                    text += " " + arrow.text
                }
            }
            if ["公告", "告示", "通知", "温馨提示", "注意事项", "营业时间", "开放时间", "公交站牌", "公交站", "busstop"].contains(name) {
                let details = lines.filter { other in
                    let gap = box.minY - other.box.maxY
                    return !(other.text.count == 1 && arrows.contains(other.text)) &&
                        gap >= -0.005 && gap < max(0.13, box.height * 3) &&
                        abs(other.box.midX - box.midX) < 0.19
                }.sorted { $0.box.midY > $1.box.midY }
                for detail in details.prefix(4) { text += "，" + detail.text }
            }
            let item = Self(text: String(text.prefix(180)), x: Double(box.midX), shop: landmark, y: Double(box.midY))
            if !result.contains(where: { $0.key == item.key || $0.text.contains(item.text) }) { result.append(item) }
            if result.count == 8 { break }
        }
        return result
    }
}

struct AttentionReading {
    var boards = [BoardReading]()
    var signal = false
    // Semantic key stays on the phone, used only to compare successive scans.
    var transit: String?
    var place: AttentionPlace = .general
}

enum AttentionPlace {
    case general, bus, metro, tickets
    var prompt: String {
        switch self {
        case .general: return AttentionEvent.transit.localPrompt
        case .bus: return "画面里有公交站牌。"
        case .metro: return "画面里有地铁导向牌。"
        case .tickets: return "画面里有售票处标识。"
        }
    }
}

enum AttentionSigns {
    private struct Line {
        let text: String
        let box: CGRect
        let direction: String
        var arrow: Bool { !direction.isEmpty }
        let confidence: Float

        init?(_ result: AttentionLine) {
            guard result.box.height >= 0.012,
                  result.box.width >= 0.015, !result.box.isEmpty else { return nil }
            let folded = result.text.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !folded.isEmpty, folded.count <= 68 else { return nil }
            let arrows: [(String, String)] = [("←⬅","←"), ("→➜➔➞➡","→"), ("↑⬆","↑"), ("↓⬇","↓"),
                                               ("↗","↗"), ("↘","↘"), ("↙","↙"), ("↖","↖")]
            direction = arrows.compactMap { chars, symbol in folded.contains(where: chars.contains) ? symbol : nil }.joined()
            text = folded.replacingOccurrences(of: #"[\s:：,，。.!！·・|｜→←↑↓↗↘↙↖➜➔➞⬅➡⬆⬇]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            box = result.box
            confidence = result.confidence
            // A weak but exact header or arrow may label a separate, confirmed
            // stop/route. Neither is sufficient on its own to trigger an event.
            guard confidence >= 0.50 || (confidence >= 0.30 && (metroHeader || (text.isEmpty && arrow))) else { return nil }
        }

        func matches(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

        func near(_ other: Line) -> Bool {
            let dx = max(0, max(box.minX, other.box.minX) - min(box.maxX, other.box.maxX))
            let dy = max(0, max(box.minY, other.box.minY) - min(box.maxY, other.box.maxY))
            if abs(box.midY - other.box.midY) < max(box.height, other.box.height) {
                return dx <= 0.21
            }
            return dy <= min(0.16, max(0.08, 2.5 * max(box.height, other.box.height)))
                && (dx == 0 || abs(box.midX - other.box.midX) <= 0.24)
        }

        func sharesStationColumn(with other: Line) -> Bool {
            guard other.station || other.metroHeader else { return false }
            let overlap = min(box.maxX, other.box.maxX) - max(box.minX, other.box.minX)
            let gap = max(box.minY, other.box.minY) - min(box.maxY, other.box.maxY)
            return overlap >= 0.55 * min(box.width, other.box.width) && gap <= 0.27
        }

        var office: Bool {
            matches(#"会议|纪要|需求|项目|测试|开发|产品设计|示例|演示|方案|请讨论|培训|文档|截图|议程|office hours|meeting|example|test plan|design review|requirements|presentation|simulation"#)
        }
        var station: Bool {
            matches(#"^(?:.{0,12}(?:公交(?:车)?站(?:牌)?|公共汽车站|地铁站|火车站|巴士站)(?: [\p{Han}a-z0-9 -]{1,16})?|(?:bus stop|bus station|railway station|train station|metro station|subway station)(?: [a-z0-9 -]{1,22})?|[a-z -]{2,20} (?:bus|metro|subway|railway|train) station)(?: [a-z0-9]{1,5})?$"#)
        }
        var namedStation: Bool { matches(#"^[\p{Han}]{2,12}站$"#) && !["网站", "工作站", "中转站", "服务站", "下一站", "上一站", "终点站", "始发站"].contains(text) }
        var bus: Bool { matches(#"公交|巴士|公共汽车|\bbus (?:station|stop)\b"#) }
        var metro: Bool { matches(#"地铁|\b(?:subway|metro)\b"#) }
        var metroHeader: Bool { matches(#"^(?:地铁|metro|subway)\s*(?:站台方向|站台|站内导向|platforms?|wayfinding)$"#) }
        var next: Bool { matches(#"^(?:下[一1]站|next stop|next station)(?:[ -]?.{1,22})?$"#) }
        var route: Bool {
            matches(#"^(?:(?:地铁\s*)?(?:[0-9]{1,2}|[一二三四五六七八九十]{1,3})\s*号线|[a-z]?[0-9]{1,3}\s*路|(?:metro line|line|route|bus)\s*[a-z]?[0-9]{1,3}[a-z]?)(?:\s*(?:开往|往|方向|toward|towards)\s*.{1,18}| [a-z0-9]{1,4})?$"#)
        }
        var platform: Bool {
            matches(#"^(?:(?:[0-9]{1,2}\s*号?\s*)?(?:站台|月台)|(?:站台|月台|platform)\s*[a-z0-9]{0,3})$"#)
        }
        var tickets: Bool { matches(#"^(?:地铁)?(?:售票处|售票厅|售票机|ticket office|ticket hall|ticket machines?|tickets)$"#) }
        var standaloneTickets: Bool {
            ["售票处", "售票厅", "售票机"].contains(text) && confidence >= 0.80 && box.height >= 0.04
        }
        var advertising: Bool { matches(#"广告|促销|限时|抢购|特惠|优惠|折扣|团购|扫码领|秒杀|扫码购|招商|sponsored|promotion|discount|on sale"#) }
        var exit: Bool { matches(#"^(?:[a-z0-9]{0,2}\s*出口|[a-z0-9]{1,2}\s*(?:号口|口)|出口\s*[a-z0-9]{0,2}|exit\s*[a-z0-9]{1,3}|换乘|transfer|interchange)$"#) }
        var explicitPedestrianSignal: Bool {
            matches(#"^(?:行人(?:过街|过路)?(?:信号灯|信号|倒计时灯?|倒计时提示)|人行横道信号灯|pedestrian (?:crossing )?(?:countdown|signal|signals)|wait for (?:the )?walk signal)(?:\s*[0-9]{1,2}\s*秒?)?$"#)
        }
        var pedestrian: Bool {
            matches(#"^(?:行人(?:过街|通行|过马路)?|人行横道|pedestrian crossing|crosswalk|pedestrians?)$"#)
        }
        var lightInstruction: Bool {
            matches(#"^(?:倒计时(?:\s*[0-9]{1,2}\s*秒?)?|过街按钮|按(?:钮|键)过街|请等绿灯|countdown(?:\s*[0-9]{1,2})?|push button (?:to cross|for walk signal)|wait for (?:the )?walk signal)$"#)
        }
    }

    static func read(_ observations: [AttentionLine]) -> AttentionReading {
        let lines = observations.prefix(64).compactMap(Line.init)
        let office = lines.filter(\.office)
        var reading = AttentionReading()
        var bestScore = 0.0
        for line in lines where !line.office {
            guard !office.contains(where: line.near) else { continue }
            let next = line.next
            let group = lines.filter { line.near($0) || (next && line.sharesStationColumn(with: $0)) }
            if line.explicitPedestrianSignal || (line.pedestrian && group.contains(where: \.lightInstruction)) {
                reading.signal = true
            }

            let others = group.filter { $0.box != line.box && $0.text != line.text }
            let named = line.namedStation && others.contains { $0.route || $0.station || $0.platform }
            let station = line.station || named, route = line.route, platform = line.platform, tickets = line.tickets
            guard station || next || route || platform || tickets else { continue }
            let partner = others.contains { other in
                other.station || other.namedStation || other.next || other.platform || other.tickets || other.route || other.exit
            }
            let directed = group.contains(where: \.arrow)
            let transitContext = station || route || platform || next || others.contains {
                $0.station || $0.route || $0.platform || $0.next
            }
            let numberedPlatform = platform && line.matches(#"[0-9]"#)
            let strong = (station || (tickets && line.metro)) && line.box.height >= 0.022 && line.confidence >= 0.68
            let directionalRoute = route && !line.text.hasPrefix("line")
            let ticketSign = line.standaloneTickets && !group.contains(where: \.advertising)
            let qualifies = strong || ticketSign || (transitContext && partner)
                || (directed && (directionalRoute || numberedPlatform || (next && line.text.count >= 5)))
            guard qualifies else { continue }
            // A stop name is a stronger identity than a route number, and a
            // route number is more useful than a generic "bus stop" header.
            let genericStation = ["bus stop", "bus station", "metro station", "subway station", "train station", "railway station", "公交站", "公交车站", "公交站牌", "公共汽车站", "地铁站", "火车站", "巴士站"].contains(line.text)
            let rank: Double
            if next && !["下一站", "下1站", "next stop", "next station"].contains(line.text) { rank = 6 }
            else if station && !genericStation { rank = 5 }
            else if route { rank = 4 }
            else if numberedPlatform { rank = 3 }
            else if station { rank = 2 }
            else { rank = 1 }
            let score = rank + min(0.9, Double(line.box.height))
            if score > bestScore {
                bestScore = score
                // Two boards in one station can share a heading or a route
                // number. Keep destinations and arrows independent of OCR order.
                let access = group.filter {
                    $0.text != line.text && ($0.exit || $0.platform || $0.tickets || ($0.route && $0.matches(#"开往|towards?"#)))
                }.map(\.text)
                let arrows = group.map(\.direction).filter { !$0.isEmpty }
                reading.transit = ([line.text] + Set(access + arrows).sorted()).joined(separator: "|")
                if group.contains(where: \.tickets) { reading.place = .tickets }
                else if group.contains(where: \.metro) { reading.place = .metro }
                else if group.contains(where: \.bus) { reading.place = .bus }
                else { reading.place = .general }
            }
        }
        return reading
    }
}

struct AttentionHistory {
    private var lastObject: TimeInterval?
    private var lastSignalText: TimeInterval?
    private var lastSignalSeen = -Double.infinity
    private var lastSignalEvent = -Double.infinity
    private var lastSign: (key: String, time: TimeInterval)?
    private var delivered = [String: TimeInterval]()
    private var visibleSign: String?
    private(set) var transitID: UUID?
    private var visibleAt = -Double.infinity
    private(set) var place: AttentionPlace = .general

    func isVisible(_ event: AttentionEvent, now: TimeInterval) -> Bool {
        let last = event == .signal ? lastSignalSeen : visibleAt
        return (0...3.9).contains(now - last)
    }

    mutating func object(_ positive: Bool, time: TimeInterval) -> Bool? {
        guard positive else { return nil }
        let previous = lastObject
        if let previous, time - previous < 0.16 { return nil }
        lastObject = time
        guard let previous, (0.16...2.1).contains(time - previous) else { return nil }
        return signal(at: time)
    }

    // Returns false for first sight, true for a recheck, nil for no event.
    private mutating func signal(at time: TimeInterval) -> Bool? {
        guard time >= lastSignalSeen else { return nil }
        let first = time - lastSignalSeen > 8
        lastSignalSeen = time
        guard first || time - lastSignalEvent >= 6 else { return nil }
        lastSignalEvent = time
        return !first
    }

    mutating func text(_ reading: AttentionReading, time: TimeInterval) -> (signal: Bool?, transit: Bool) {
        var signalEvent: Bool?
        if reading.signal {
            if let previous = lastSignalText, (0.45...3.9).contains(time - previous) {
                signalEvent = signal(at: time)
            }
            lastSignalText = time
        } else {
            lastSignalText = nil
        }
        guard let key = reading.transit else { lastSign = nil; return (signalEvent, false) }
        let previous = lastSign
        lastSign = (key, time)
        guard let previous, previous.key == key, (0.45...3.9).contains(time - previous.time) else { return (signalEvent, false) }
        let sameVisible = key == visibleSign && time - visibleAt <= 8
        if key != visibleSign { transitID = UUID() }
        visibleSign = key
        visibleAt = time
        place = reading.place
        delivered = delivered.filter { time - $0.value <= 90 }
        guard !sameVisible, delivered[key] == nil else { return (signalEvent, false) }
        delivered[key] = time
        return (signalEvent, true)
    }
}

/// Call observe and reset on the main thread; the callback also runs there.
/// The caller consumes local board readings only for the active session.
final class AttentionDetector {
    var onEvent: ((AttentionEvent, Bool) -> Void)?
    private let worker = DispatchQueue(label: "tova.attention.ocr", qos: .utility)
    private var history = AttentionHistory()
    private var generation = UUID()
    private var inFlight = false
    private var lastScan = -Double.infinity

    var transitPrompt: String { history.place.prompt }
    var transitID: UUID? { history.transitID }
    func isVisible(_ event: AttentionEvent, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        history.isVisible(event, now: now)
    }

    func reset() {
        generation = UUID()
        lastScan = -.infinity
        history = AttentionHistory()
    }

    func observe(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, seesSignal: Bool,
                 time: TimeInterval = ProcessInfo.processInfo.systemUptime,
                 boards: @escaping ([BoardReading]) -> Void = { _ in }) {
        let id = generation
        if let recheck = history.object(seesSignal, time: time) { onEvent?(.signal, recheck) }
        guard id == generation, !inFlight, time - lastScan >= 1.0 else { return }
        inFlight = true
        lastScan = time
        worker.async { [weak self] in
            let result = autoreleasepool { try? Self.recognize(buffer, orientation: orientation, lookForLamp: !seesSignal) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlight = false
                guard id == self.generation, let result, ProcessInfo.processInfo.systemUptime - time <= 3.8 else { return }
                let events = self.history.text(result, time: time)
                if let recheck = events.signal { self.onEvent?(.signal, recheck) }
                if events.transit && self.generation == id { self.onEvent?(.transit, false) }
                // Allow the caller to reserve a pending signal before a lower
                // priority board from this same scan starts speaking.
                if self.generation == id { boards(result.boards) }
            }
        }
    }

    static func recognize(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, lookForLamp: Bool = true) throws -> AttentionReading {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.014
        let lamp = lookForLamp && PedestrianHousing(buffer, orientation: orientation)?.detects() == true
        do { try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation).perform([request]) }
        catch {
            if lamp { return AttentionReading(signal: true) }
            throw error
        }
        let lines: [AttentionLine] = (request.results ?? []).prefix(64).compactMap { observation in
            guard let first = observation.topCandidates(1).first else { return nil }
            return AttentionLine(text: first.string, box: observation.boundingBox, confidence: first.confidence)
        }
        var result = AttentionSigns.read(lines)
        result.boards = BoardReading.extract(lines)
        result.signal = result.signal || lamp
        return result
    }
}

// A compact supplementary check for pedestrian countdown housings missed by
// the object model. Its result carries no color, number, or crossing advice.
private struct PedestrianHousing {
    let width: Int
    let height: Int
    let shades: [UInt8]
    let mark: [UInt8]   // 1 dark neutral housing, 2 or 3 saturated lamp pixels

    init?(_ buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        let rawW = CVPixelBufferGetWidth(buffer), rawH = CVPixelBufferGetHeight(buffer)
        guard rawW > 0, rawH > 0, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bgra = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA
        let yuv = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange].contains(CVPixelBufferGetPixelFormatType(buffer))
        guard bgra || (yuv && CVPixelBufferGetPlaneCount(buffer) == 2), [.up, .down, .left, .right].contains(orientation) else { return nil }
        let color = bgra ? CVPixelBufferGetBaseAddress(buffer) : CVPixelBufferGetBaseAddressOfPlane(buffer, 0)
        guard let base = color?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let chroma = yuv ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self) : nil
        guard !yuv || chroma != nil else { return nil }
        let row = bgra ? CVPixelBufferGetBytesPerRow(buffer) : CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let chromaRow = yuv ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) : 0
        let rotated = orientation == .left || orientation == .right
        let displayW = rotated ? rawH : rawW, displayH = rotated ? rawW : rawH
        let scale = min(1, 288.0 / Double(max(displayW, displayH)))
        width = Int(Double(displayW) * scale)
        height = Int(Double(displayH) * scale)
        guard width > 24, height > 24 else { return nil }
        var shades = [UInt8](repeating: 0, count: width * height), marks = shades
        for y in 0..<height {
            let v = (2*y+1) * displayH / (2*height)
            for x in 0..<width {
                let u = (2*x+1) * displayW / (2*width)
                let sx: Int, sy: Int
                switch orientation {
                case .down: sx = rawW-1-u; sy = rawH-1-v
                case .right: sx = v; sy = rawH-1-u
                case .left: sx = rawW-1-v; sy = u
                default: sx = u; sy = v
                }
                var r: Int, g: Int, b: Int
                if let chroma {
                    let luma = Int(base[sy*row+sx]), uv = (sy/2)*chromaRow + (sx/2)*2
                    let cb = Int(chroma[uv])-128, cr = Int(chroma[uv+1])-128
                    r = luma + ((359*cr) >> 8)
                    g = luma - ((88*cb+183*cr) >> 8)
                    b = luma + ((454*cb) >> 8)
                } else {
                    let i = sy*row+sx*4
                    b = Int(base[i]); g = Int(base[i+1]); r = Int(base[i+2])
                }
                let i = y*width+x
                shades[i] = UInt8(clamping: (54*r+183*g+19*b) >> 8)
                if max(r,g,b) <= 77 && max(r,g,b)-min(r,g,b) <= 40 { marks[i] = 1 }
                else if r > 118 && r - g > 55 && r - b > 45 { marks[i] = 2 }
                else if g > 104 && g - r > 38 && g - b > 35 { marks[i] = 3 }
            }
        }
        self.shades = shades
        mark = marks
    }

    func detects() -> Bool {
        var visited = mark
        for start in visited.indices where visited[start] == 1 {
            var stack = [start], count = 0
            visited[start] = 0
            var x0 = start % width, x1 = x0, y0 = start / width, y1 = y0
            while let i = stack.popLast() {
                count += 1
                let x = i % width, y = i / width
                x0 = min(x0,x); x1 = max(x1,x); y0 = min(y0,y); y1 = max(y1,y)
                if x > 0 && visited[i-1] == 1 { stack.append(i-1); visited[i-1] = 0 }
                if x+1 < width && visited[i+1] == 1 { stack.append(i+1); visited[i+1] = 0 }
                if y > 0 && visited[i-width] == 1 { stack.append(i-width); visited[i-width] = 0 }
                if y+1 < height && visited[i+width] == 1 { stack.append(i+width); visited[i+width] = 0 }
            }
            let w = x1-x0+1, h = y1-y0+1
            guard w >= 13, h >= 23, w < width/2, h < height*3/4, y1 < height-8,
                  (0.48...1.65).contains(Double(w)/Double(h)), count * 100 >= w*h*45,
                  hasPost(x: (x0+x1)/2, bottom: y1, w: w, h: h) else { continue }
            for tint: UInt8 in [2,3] where hasFigureAndDigits(x: x0, y: y0, w: w, h: h, tint: tint) { return true }
        }
        return false
    }

    private func hasPost(x: Int, bottom: Int, w: Int, h: Int) -> Bool {
        let side = max(4, w/4)
        guard x >= side, x+side < width else { return false }
        var matches = 0
        for step in 1...6 {
            let y = bottom + max(1, step*h/14)
            guard y < height else { return false }
            let i = y*width+x, mid = Int(shades[i]), l = Int(shades[i-side]), r = Int(shades[i+side])
            // A narrow upright support differs consistently from both flanks.
            if (mid+21 < min(l,r) || mid-21 > max(l,r)) && abs(l-r) < 42 { matches += 1 }
        }
        return matches >= 5
    }

    private func hasFigureAndDigits(x: Int, y: Int, w: Int, h: Int, tint: UInt8) -> Bool {
        var rows = [(min: Int, max: Int, runs: Int)]()
        for iy in y..<y+h {
            var lo = w, hi = -1, runs = 0, active = false
            for ix in 0..<w {
                let on = mark[iy*width+x+ix] == tint
                if on { lo = min(lo,ix); hi = ix; if !active { runs += 1 } }
                active = on
            }
            rows.append((lo,hi,runs))
        }
        guard let first = rows.firstIndex(where: { $0.runs > 0 }), first < h/4 else { return false }
        var end = first, lo = w, hi = -1
        while end < h/3, rows[end].runs == 1 {
            lo = min(lo,rows[end].min); hi = max(hi,rows[end].max); end += 1
        }
        let headW = hi-lo+1, headH = end-first
        guard headH >= 2, headH <= h/4, end < h/3, rows[end].runs == 0,
              (0.55...1.7).contains(Double(headW)/Double(headH)),
              abs((hi+lo)-w) < w/3 else { return false }
        let torso = rows[(h*25/100)..<(h*69/100)]
        let digits = rows[(h*70/100)..<h]
        let split = torso.filter { $0.runs >= 2 && $0.max - $0.min >= max(headW, w/7) }
        let stem = torso.filter { $0.runs == 1 && $0.min <= (lo+hi)/2+1 && $0.max >= (lo+hi)/2-1 }
        return split.count >= max(2,h/17) && stem.count >= 2
            && digits.filter { $0.runs >= 2 && $0.max - $0.min >= w/5 }.count >= max(2,h/12)
    }
}
