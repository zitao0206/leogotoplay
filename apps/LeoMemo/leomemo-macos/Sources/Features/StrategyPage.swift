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
    @State private var more = false
    @State private var add = false
    @State private var value = ""
    private var plan: StudyPlan { store.library.plan }

    var body: some View {
        MacSettingsPage(canvas: MemoTheme.canvas) {
            MacSettingsCard(T("算法说明"), surface: MemoTheme.surface) {
                HStack {
                    Text(T("艾宾浩斯记忆法")).font(.headline)
                    Spacer()
                    Button(more ? T("收起") : T("更多")) { more.toggle() }.buttonStyle(.link)
                }.padding(.bottom, 8)
                Text(T("遗忘先快后慢。及时复习，再逐步延长间隔，帮助记忆更持久。"))
                    .foregroundStyle(.secondary)
                if more {
                    Text(T("天数从首次学习计算。认识则前进一档，模糊则明天重试，不认识则回到首档。修改方案后，已排定的下次复习日不变。"))
                        .foregroundStyle(.secondary).padding(.top, 10)
                }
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
                        HStack {
                            Text(String(format: T("+%d 天"), d)).monospacedDigit()
                            Button { store.edit { $0.plan.setDays(plan.days.filter { $0 != d }) } } label: {
                                Image(systemName: "xmark.circle.fill")
                            }.buttonStyle(.plain).disabled(plan.days.count == 1).help(T("删除"))
                        }
                        .padding(.vertical, 8).frame(maxWidth: .infinity)
                        .background(MemoTheme.accent.opacity(0.13), in: Capsule()).foregroundStyle(MemoTheme.accent)
                    }
                }
            }
            MacSettingsCard(T("每日上限"), surface: MemoTheme.surface) {
                limit(T("每日新条目"), T("当天新学条目数量（5–50）"), \.newLimit, 5...50)
                Divider()
                limit(T("每日复习上限"), T("当天最多复习到期旧条目数"), \.reviewLimit, 1...500)
            }
        }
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
