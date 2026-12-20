import SwiftUI

struct RecordsView: View {
    let entries: [Entry]
    let recording: Bool
    let remove: (Set<UUID>) -> Void

    @Environment(\.timeZone) private var timeZone
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var archive = RecordArchive([])
    @State private var scope = RecordArchive.Scope.day
    @State private var anchor: Date?
    @State private var filter: RecordKind?
    @State private var editing = EditMode.inactive

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = timeZone
        return calendar
    }

    var body: some View {
        let periods = RecordArchive.periods(archive.rows, by: scope, calendar: calendar)
        let selected = anchor.flatMap { date in
            periods.firstIndex { calendar.isDate($0.id, equalTo: date, toGranularity: scope.component) }
        } ?? 0

        List {
            if periods.isEmpty {
                heading(canEdit: false).archiveCell()
                emptyState.archiveCell()
            } else {
                let period = periods[selected]
                let rows = period.rows.filter { filter == nil || $0.kind == filter }
                heading(canEdit: scope == .day && !rows.isEmpty).archiveCell()
                dateControls(periods, selected).archiveCell()
                resultHeading(period, count: rows.count).archiveCell()
                if rows.isEmpty {
                    VStack(spacing: 12) {
                        Text("所选日期没有这类记录").foregroundStyle(TovaStyle.muted)
                        Button("显示全部类型") { filter = nil }
                            .frame(minHeight: 44).foregroundStyle(TovaStyle.accent)
                    }.tovaPanel().archiveCell()
                } else if scope == .day {
                    ForEach(rows) { row in
                        detail(row).tovaPanel().archiveCell()
                    }.onDelete { offsets in
                        remove(Set(offsets.map { rows[$0].id }))
                    }
                } else {
                    let next: RecordArchive.Scope = scope == .year ? .month : .day
                    ForEach(RecordArchive.periods(rows, by: next, calendar: calendar)) { group in
                        Button { select(next, date: group.representative) } label: {
                            summary(group, scope: next)
                        }.buttonStyle(.plain).archiveCell()
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.bottom, 28, for: .scrollContent)
        .environment(\.editMode, $editing)
        .foregroundStyle(navy)
        .frame(maxWidth: 800)
        .frame(maxWidth: .infinity)
        .background(TovaStyle.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: entries, initial: true) { _, items in
            archive.update(items)
            if archive.rows.isEmpty {
                filter = nil
                anchor = nil
                editing = .inactive
            }
        }
    }

    private func heading(canEdit: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("感知记录").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(recording ? "本机保存 · 共 \(archive.rows.count) 条" : "已暂停记录 · 保留 \(archive.rows.count) 条")
                    .font(.subheadline).foregroundStyle(TovaStyle.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if canEdit || editing.isEditing {
                Button {
                    editing = editing.isEditing ? .inactive : .active
                } label: {
                    Label(editing.isEditing ? "完成" : "编辑", systemImage: editing.isEditing ? "checkmark" : "pencil")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(TovaStyle.accent)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain).layoutPriority(1)
                .accessibilityHint(editing.isEditing ? "结束编辑。" : "编辑当天的记录，可逐条删除。")
            }
        }.padding(.bottom, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: recording ? "calendar.badge.clock" : "pause.circle")
                .font(.largeTitle).foregroundStyle(TovaStyle.teal)
                .frame(width: 76, height: 76)
                .background(TovaStyle.teal.opacity(0.09), in: Circle()).accessibilityHidden(true)
            Text("还没有感知记录").font(.title3.bold())
            Text(recording ? "开启空间感知后，可以在这里按日期回顾识别结果。" : "在设置中打开「保存本地描述记录」后，新的观测会保存在这里。")
                .font(.body).foregroundStyle(TovaStyle.muted)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        .padding(.vertical, 36).tovaPanel()
    }

    private func select(_ newScope: RecordArchive.Scope, date: Date?) {
        editing = .inactive
        scope = newScope
        anchor = date
    }

    private func dateControls(_ periods: [RecordArchive.Period], _ selected: Int) -> some View {
        let current = periods[selected]
        let stacked = typeSize >= .xxLarge
        return VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(RecordArchive.Scope.allCases, id: \.self) { unit in
                    Button {
                        select(unit, date: current.rows.first(where: { $0.time == anchor })?.time ?? current.representative)
                    } label: {
                        Text(unit.rawValue).font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(unit == scope ? Color.white : TovaStyle.muted)
                            .background(unit == scope ? navy : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(unit == scope ? .isSelected : [])
                }
            }
            .padding(4).background(TovaStyle.canvas, in: RoundedRectangle(cornerRadius: 16))
            let layout = stacked ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                if !stacked && periods.count > 1 { arrow(previous: true, periods, selected) }
                let title = dateTitle(current.id, scope: scope)
                if periods.count > 1 {
                    Menu {
                        Picker("选择日期", selection: Binding(get: { current.representative }, set: { select(scope, date: $0) })) {
                            ForEach(periods) { period in
                                Text(dateTitle(period.id, scope: scope)).tag(period.representative)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Label(title, systemImage: "calendar").font(.headline)
                            Image(systemName: "chevron.down").font(.footnote.bold()).accessibilityHidden(true)
                        }.foregroundStyle(navy).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderless).accessibilityHint("选择有记录的日期")
                } else {
                    Label(title, systemImage: "calendar").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                if !stacked && periods.count > 1 { arrow(previous: false, periods, selected) }
            }
            if stacked && periods.count > 1 {
                HStack {
                    arrow(previous: true, periods, selected)
                    Spacer()
                    arrow(previous: false, periods, selected)
                }
            }
        }.tovaPanel(padding: 12)
    }

    private func arrow(previous: Bool, _ periods: [RecordArchive.Period], _ selected: Int) -> some View {
        let next = selected + (previous ? 1 : -1)
        let available = periods.indices.contains(next)
        return Button {
            if available { select(scope, date: periods[next].representative) }
        } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.headline).frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(available ? navy : TovaStyle.muted.opacity(0.42))
        }
        .buttonStyle(.borderless).disabled(!available)
        .accessibilityLabel(previous ? "更早的记录" : "更新的记录")
        .accessibilityValue(available ? dateTitle(periods[next].id, scope: scope) : "没有更多记录")
    }

    private func resultHeading(_ period: RecordArchive.Period, count: Int) -> some View {
        let title = scope == .year ? "按月查看" : scope == .month ? "按日查看" : dayLabel(period.id)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text("\(title) · \(count) 条").font(.headline).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Picker("识别类型", selection: Binding(get: { filter }, set: { editing = .inactive; filter = $0 })) {
                    Text("全部类型").tag(nil as RecordKind?)
                    ForEach(RecordKind.allCases, id: \.self) { kind in
                        if period.rows.contains(where: { $0.kind == kind }) || kind == filter {
                            Label(kind.rawValue, systemImage: kind.symbol).tag(Optional(kind))
                        }
                    }
                }
            } label: {
                Label(filter?.rawValue ?? "全部类型", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(TovaStyle.accent)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless).accessibilityLabel("筛选识别类型")
            .accessibilityValue(filter?.rawValue ?? "全部类型")
        }
    }

    private func dateTitle(_ date: Date, scope: RecordArchive.Scope) -> String {
        let calendar = calendar
        var text = "\(calendar.component(.year, from: date))年"
        if scope != .year { text += "\(calendar.component(.month, from: date))月" }
        if scope == .day { text += "\(calendar.component(.day, from: date))日" }
        return text
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = calendar
        let weekday = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]
        if calendar.isDateInToday(date) { return "今天 · " + weekday }
        if calendar.isDateInYesterday(date) { return "昨天 · " + weekday }
        return weekday
    }

    private func summary(_ period: RecordArchive.Period, scope: RecordArchive.Scope) -> some View {
        let calendar = calendar
        let title = scope == .month ? "\(calendar.component(.month, from: period.id)) 月" :
            "\(calendar.component(.day, from: period.id)) 日 · " + dayLabel(period.id)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text("\(period.rows.count) 条记录").foregroundStyle(TovaStyle.muted).font(.subheadline)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.subheadline.bold())
                .foregroundStyle(TovaStyle.muted).accessibilityHidden(true)
        }.tovaPanel().contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ row: RecordArchive.Row) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
        let time = row.time.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: Locale(identifier: "zh_CN"), timeZone: timeZone))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Label(row.kind.rawValue, systemImage: row.kind.symbol)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(row.kind.ink)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(row.kind.ink.opacity(0.09), in: Capsule())
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(row.scene == "室内" || row.scene == "室外" ? row.scene + " · " + time : time)
                    .font(.subheadline.monospacedDigit()).foregroundStyle(TovaStyle.muted)
            }
            Text(row.text).font(.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

private extension View {
    func archiveCell() -> some View {
        listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

private extension RecordKind {
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .sign: return "signpost.right.fill"
        case .vehicle: return "car.fill"
        case .person: return "person.fill"
        case .animal: return "pawprint.fill"
        case .object: return "shippingbox.fill"
        case .environment: return "viewfinder"
        }
    }

    var ink: Color {
        switch self {
        case .search: return Color(red: 0.42, green: 0.22, blue: 0.69)
        case .sign: return Color(red: 0.54, green: 0.31, blue: 0.02)
        case .vehicle: return TovaStyle.coral
        case .person: return TovaStyle.accent
        case .animal: return Color(red: 0.52, green: 0.17, blue: 0.39)
        case .object: return TovaStyle.teal
        case .environment: return TovaStyle.muted
        }
    }
}
