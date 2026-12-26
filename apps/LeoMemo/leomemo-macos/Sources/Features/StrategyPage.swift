import SwiftUI
import LeoUI
import LeogotoMemoKit

private extension StudyPlan.Preset {
    var title: String {
        switch self {
        case .standard: return T("艾宾浩斯")
        case .sprint: return T("紧凑冲刺")
        case .weekly: return T("7 日循环")
        case .custom: return T("自定义")
        }
    }
    var detail: String {
        switch self {
        case .standard: return T("长期备考 · 标准遗忘曲线")
        case .sprint: return T("短期突击 · 高频重复")
        case .weekly: return T("隔日 · 4 日 · 7 日回顾")
        case .custom: return T("手动编排间隔链")
        }
    }
}

struct StrategyPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var showMethod = false
    @State private var add = false
    @State private var value = ""
    private var plan: StudyPlan { store.library.plan }

    var body: some View {
        MacSettingsPage(canvas: MemoTheme.canvas) {
            MacSettingsCard(T("算法说明"), surface: MemoTheme.surface) {
                HStack {
                    Text(T("艾宾浩斯记忆法")).font(.headline)
                    Spacer()
                    Button(T("更多")) { showMethod = true }.buttonStyle(.link)
                }.padding(.bottom, 8)
                Text(T("遗忘先快后慢，及时复习，再逐步延长间隔，帮助记忆更持久。"))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(T("预设方案")).font(.headline).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 10)], spacing: 10) {
                    ForEach(StudyPlan.Preset.allCases, id: \.self) { preset in
                        presetButton(preset)
                    }
                }
            }
            MacSettingsCard(T("间隔链"), surface: MemoTheme.surface) {
                HStack {
                    Text(T("走完即毕业")).foregroundStyle(.secondary)
                    Spacer()
                    Button { value = ""; add = true } label: {
                        Label(T("添加间隔"), systemImage: "plus")
                    }.buttonStyle(.link).popover(isPresented: $add) { intervalEditor }
                }.padding(.bottom, 12)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(plan.days, id: \.self) { d in
                        IntervalPill(day: d, canRemove: plan.days.count > 1) {
                            store.edit { $0.plan.setDays(plan.days.filter { $0 != d }) }
                        }
                    }
                }
            }
            MacSettingsCard(T("每日上限"), surface: MemoTheme.surface) {
                limit(T("每日新条目"), T("当天新学条目数量（5–50）"), \.newLimit, 5...50)
                Divider()
                limit(T("每日复习上限"), T("优先复习逾期最久的条目。自由复习不限量。"), \.reviewLimit, 1...500)
            }
        }
        .sheet(isPresented: $showMethod) { MethodExplainView(days: plan.days).allowsAppTermination() }
    }

    private func presetButton(_ preset: StudyPlan.Preset) -> some View {
        let selected = preset == plan.preset
        let days = preset == .custom ? plan.customDays : preset.days
        return Button { store.edit { $0.plan.preset = preset } } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(preset.title).font(.headline)
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(MemoTheme.accent) }
                }
                Text(preset.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Text(days.map(String.init).joined(separator: " · ") + " " + T("天")).font(.caption)
                    .lineLimit(1).foregroundStyle(selected ? MemoTheme.accent : .secondary)
            }.padding(14).frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
                .memoPanel().overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? MemoTheme.accent : .clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var intervalEditor: some View {
        let days = Int(value) ?? 0
        return HStack {
            TextField(T("天"), text: $value).frame(width: 80)
            Button(T("添加")) {
                store.edit { $0.plan.setDays(plan.days + [days]) }
                add = false
            }.keyboardShortcut(.defaultAction).disabled(!(1...3650).contains(days) || plan.days.contains(days))
        }.padding()
    }

    private func limit(_ title: String, _ note: String, _ key: WritableKeyPath<StudyPlan, Int>,
                       _ range: ClosedRange<Int>) -> some View {
        let n = plan[keyPath: key]
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("−") { store.edit { $0.plan[keyPath: key] -= 1 } }.disabled(n <= range.lowerBound)
            Text("\(n)").monospacedDigit().frame(width: 36)
            Button("＋") { store.edit { $0.plan[keyPath: key] += 1 } }.disabled(n >= range.upperBound)
        }.padding(.vertical, 10)
    }
}

private struct MethodTableRow: Identifiable {
    let id = UUID()
    let fresh: Int
    let review: Int
    var total: Int { fresh + review }
    var yearly: Int { fresh * 365 }
}

private struct MethodExplainView: View {
    @Environment(\.dismiss) private var dismiss
    let days: [Int]
    private let reviews = [0, 10, 20, 20, 30, 30, 30, 40, 40, 40, 40, 40, 40, 40, 40,
                           50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 50, 60, 60]
    private let rows: [MethodTableRow] = [
        MethodTableRow(fresh: 5, review: 30), MethodTableRow(fresh: 10, review: 60),
        MethodTableRow(fresh: 15, review: 90), MethodTableRow(fresh: 20, review: 120),
        MethodTableRow(fresh: 30, review: 180), MethodTableRow(fresh: 50, review: 300)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(T("艾宾浩斯记忆法")).font(.title2.bold())
                Text(T("艾宾浩斯记忆法是一种基于人类遗忘规律的科学复习方法。研究发现，人们对新知识的遗忘速度先快后慢，因此通过及时复习、逐渐延长复习间隔，可以有效巩固记忆，将短期记忆转化为长期记忆。"))
                    .lineSpacing(5)

                VStack(alignment: .leading, spacing: 8) {
                    Text(T("复习周期和公式：")).font(.headline)
                    Text(String(format: T("学习后的第 %@ 天。"), days.map(String.init).joined(separator: "、")))
                    Text(T("假设每日新学数量为 N，复习轮数为 R。"))
                    Text(T("稳定期每日复习量 = N × R"))
                    Text(T("稳定期每日学习总量 = N × (R + 1)"))
                }

                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        Text(T("每日新学")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(T("每日复习")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(T("每日总量")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(T("一年累计新学")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ForEach(rows) { row in
                        GridRow {
                            Text("\(row.fresh)").monospacedDigit()
                            Text("\(row.review)").monospacedDigit()
                            Text("\(row.total)").monospacedDigit()
                            Text(grouped(row.yearly)).monospacedDigit()
                        }
                    }
                }
                .padding(14).memoPanel(12)

                VStack(alignment: .leading, spacing: 10) {
                    Text(T("举个例子：")).font(.headline)
                    Text(T("如果每天新学 10 个单词，并在学习后的第 1、2、4、7、15、30 天进行复习，共 6 轮。"))
                        .lineSpacing(5)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(Array(reviews.enumerated()), id: \.offset) { index, review in
                            Text(String(format: T("第 %d 天：新学 10 个，复习 %d 个，共 %d 个"),
                                        index + 1, review, 10 + review))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Text(T("从第 31 天起，学习量进入稳定期，每天预计学习 70 个单词，其中新学 10 个，复习 60 个（以上为理论学习计划，实际复习量将根据单词掌握程度动态调整）。"))
                    .lineSpacing(5).foregroundStyle(.secondary)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 620, height: 700)
        .background(MemoTheme.canvas)
        .dismissOnOutsideClick()
        .safeAreaInset(edge: .bottom) {
            HStack { Spacer(); Button(T("确认")) { dismiss() }.primaryAction(); Spacer() }
                .padding(.bottom, 20)
        }
    }

    private func grouped(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }
}

struct IntervalPill: View {
    let day: Int
    var canRemove = true
    var completed = false
    var current = false
    var select: (() -> Void)? = nil
    let remove: () -> Void

    var body: some View {
        let color = completed ? Color.green : MemoTheme.accent
        let title = Text(String(format: T("+%d 天"), day)).monospacedDigit()
        HStack {
            if let select {
                Button(action: select) { title }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(current ? .isSelected : [])
            } else {
                title
            }
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain).disabled(!canRemove).help(T("删除"))
        }
        .padding(.vertical, 8).frame(maxWidth: .infinity)
        .background(color.opacity(0.13), in: Capsule()).foregroundStyle(color)
        .overlay(Capsule().strokeBorder(current ? color : .clear))
    }
}
