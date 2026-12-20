import Foundation

struct Entry: Codable, Identifiable, Equatable {
    let id: UUID
    let time: Date
    let scene: String
    let message: String
    // Older records have no source flag. Don't persist the search query separately.
    var isSearch: Bool? = nil

    // Preserve saved records, including the spatial part of an older mixed description.
    var displayMessage: String {
        let diagnostics = ["设备令牌", "后端", "视觉配置", "正在查看提问时的画面", "已启用视觉服务", "镜头中央表面", "镜头中央可能有近距离表面"]
        func isDiagnostic(_ text: String) -> Bool {
            text.hasSuffix("已回答") || diagnostics.contains(where: text.contains)
        }
        guard !isDiagnostic(scene) else { return "" }
        return message.components(separatedBy: "。")
            .filter { !$0.isEmpty && !isDiagnostic($0) }
            .joined(separator: "。")
    }
}

enum RecordKind: String, CaseIterable {
    case search = "寻物"
    case sign = "交通标识"
    case vehicle = "车辆"
    case person = "人物"
    case animal = "动物"
    case object = "物品"
    case environment = "环境"

    // This is a browsing aid for saved descriptions, never a new observation.
    init(text: String, searching: Bool) {
        // Match complete detector labels (e.g. 马 and 马桶 must not share a tag).
        let names: Set<Substring> = Set(text.split(separator: "。").compactMap { phrase in
            guard let marker = phrase.range(of: "可能有") else { return nil }
            return phrase[marker.upperBound...].split(separator: "，").first
        })
        if searching || text.contains("暂未找到") { self = .search }
        else if ["信号灯", "红绿灯", "站牌", "停车标志", "指示牌", "行人灯"].contains(where: text.contains) { self = .sign }
        else if !names.isDisjoint(with: ["自行车", "汽车", "摩托车", "公交车", "火车", "卡车", "电动车"]) { self = .vehicle }
        else if names.contains("人") || text.contains("行人") { self = .person }
        else if !names.isDisjoint(with: ["鸟", "猫", "狗", "马", "羊", "牛", "大象", "熊", "斑马", "长颈鹿"]) { self = .animal }
        else if !names.isEmpty { self = .object }
        else { self = .environment }
    }
}

struct RecordArchive {
    enum Scope: String, CaseIterable {
        case year = "按年", month = "按月", day = "按日"

        var component: Calendar.Component {
            switch self {
            case .year: return .year
            case .month: return .month
            case .day: return .day
            }
        }
    }

    struct Row: Identifiable {
        fileprivate let source: Entry
        var id: UUID { source.id }
        var time: Date { source.time }
        var scene: String { source.scene }
        let text: String
        let kind: RecordKind

        init?(_ entry: Entry) {
            let message = entry.displayMessage
            guard !message.isEmpty else { return nil }
            source = entry
            text = message
            kind = RecordKind(text: message, searching: entry.isSearch == true)
        }
    }

    struct Period: Identifiable {
        let id: Date
        let rows: [Row]

        // A month may have no entries on the first. Keep a real date when drilling down.
        var representative: Date { rows.first?.time ?? id }
    }

    private(set) var rows: [Row] = []

    init(_ entries: [Entry]) {
        update(entries)
    }

    mutating func update(_ entries: [Entry]) {
        // An active camera can append a new description several times per second.
        // Reuse parsed rows rather than repeatedly scanning all the old Chinese text.
        let previous = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows = entries.compactMap { entry -> Row? in
            if let row = previous[entry.id], row.source == entry { return row }
            return Row(entry)
        }.sorted { $0.time > $1.time }
    }

    static func periods(_ rows: [Row], by scope: Scope, calendar: Calendar) -> [Period] {
        let grouped = Dictionary(grouping: rows) { row in
            calendar.dateInterval(of: scope.component, for: row.time)?.start ?? row.time
        }
        return grouped.map { Period(id: $0.key, rows: $0.value) }.sorted { $0.id > $1.id }
    }
}
