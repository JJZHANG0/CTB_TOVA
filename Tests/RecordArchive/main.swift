import Foundation

// Dates cross midnight in China before they do in UTC.
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func timestamp(_ string: String) -> Date {
    ISO8601DateFormatter().date(from: string)!
}
func sample(_ time: String, _ text: String, search: Bool? = nil) -> Entry {
    Entry(id: UUID(), time: timestamp(time), scene: "室内", message: text, isSearch: search)
}
let legacy = sample("2025-12-31T15:59:59Z", "可能位于室内。镜头前方可能有杯子，约 1.2 米。视觉配置已回答")
let find = sample("2025-12-31T16:00:01Z", "镜头右侧可能有手机", search: true)
let sign = sample("2025-12-31T16:01:00Z", "镜头前方可能有信号灯")
let vehicle = sample("2026-01-01T16:00:00Z", "镜头左侧可能有汽车。镜头前方可能有人")
let hidden = sample("2026-01-02T17:00:00Z", "正在查看提问时的画面。后端已回答")
let person = sample("2026-02-01T12:00:00Z", "镜头右侧可能有人，约 2.0 米")
let oldData = try JSONEncoder().encode([legacy])
precondition(!String(decoding: oldData, as: UTF8.self).contains("isSearch"))
let previous = try JSONDecoder().decode([Entry].self, from: oldData)
precondition(previous.first?.isSearch == nil)
precondition(previous.first?.displayMessage == "可能位于室内。镜头前方可能有杯子，约 1.2 米")

let source = [find, legacy, person, sign, vehicle, hidden]
let json = try JSONEncoder().encode(source)
let restored = try JSONDecoder().decode([Entry].self, from: json)
precondition(restored == source)
let archive = RecordArchive(restored)
precondition(archive.rows.map(\.kind) == [.person, .vehicle, .sign, .search, .object])
precondition(RecordArchive.periods(archive.rows, by: .year, calendar: calendar).map { $0.rows.count } == [4, 1])
precondition(RecordArchive.periods(archive.rows, by: .month, calendar: calendar).map { $0.rows.count } == [1, 3, 1])
let january = RecordArchive.periods(archive.rows, by: .month, calendar: calendar)[1]
precondition(january.representative == vehicle.time)
var changing = archive
let revision = Entry(id: find.id, time: find.time, scene: "室内", message: "设备令牌")
changing.update([revision, person])
precondition(changing.rows.map(\.id) == [person.id])
changing.update(source)
precondition(changing.rows.map(\.id) == archive.rows.map(\.id))
let days = RecordArchive.periods(archive.rows, by: .day, calendar: calendar)
precondition(days.map { $0.rows.count } == [1, 1, 2, 1])
precondition(days[2].rows.map(\.id) == [sign.id, find.id])
var utc = calendar
utc.timeZone = TimeZone(secondsFromGMT: 0)!
precondition(RecordArchive.periods(archive.rows, by: .day, calendar: utc).map { $0.rows.count } == [1, 1, 3])
let remove = Set(days[2].rows.filter { $0.kind == .search }.map(\.id))
let kept = source.filter { !remove.contains($0.id) }
precondition(kept.contains(hidden) && kept.contains(sign) && !kept.contains(find))
precondition(RecordArchive([hidden]).rows.isEmpty)
precondition(RecordKind(text: "镜头前方可能有马桶", searching: false) == .object)
precondition(RecordKind(text: "镜头前方可能有马，约 3.2 米", searching: false) == .animal)
precondition(RecordKind(text: "当前画面暂未找到手机", searching: false) == .search)
precondition(RecordKind(text: "暂未确认主要物体", searching: false) == .environment)
print("Record archive checks passed: compatibility, diagnostics, tags, local dates, grouping, ordering and filtered deletion.")
