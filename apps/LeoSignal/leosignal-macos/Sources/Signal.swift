import SwiftUI
import Charts
import LeoUI

@main
struct LeoSignalApp: App {
    @AppStorage("theme") var theme = 0
    var body: some Scene {
        Window("LeoSignal", id: "main") {
            Dashboard().frame(minWidth: 900,minHeight: 520)
                .preferredColorScheme(theme == 0 ? nil : theme == 1 ? .light : .dark)
                .tint(Color.leoAccent)
        }
        .defaultSize(width: 1100,height: 680)
    }
}

private let projectPython = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: ".venv/bin/python").path

let localPython: String = {
    let installed = URL.applicationSupportDirectory.appending(path: "LeoSignal/runtime-315/bin/python").path
    return FileManager.default.isExecutableFile(atPath: installed) ? installed : projectPython
}()

enum StrengthMetric: String, CaseIterable {
    case median = "涨跌幅中位数", mean = "平均涨跌幅", spread = "涨跌强度差"
    case up3 = "涨超3%家数", up5 = "涨超5%家数", down3 = "跌超3%家数", down5 = "跌超5%家数"

    var isCount: Bool { ![.median, .mean, .spread].contains(self) }

    func value(_ s: Intensity) -> Double {
        switch self {
        case .median: return s.median
        case .mean: return s.mean
        case .spread: return s.spread
        case .up3: return Double(s.up3)
        case .up5: return Double(s.up5)
        case .down3: return Double(s.down3)
        case .down5: return Double(s.down5)
        }
    }

    private var thresholds: [Double] {
        self == .spread ? [1, 5, 10, 20] : [0.3, 1.5, 2.5, 4]
    }

    func sentiment(_ value: Double) -> (number: Int, label: String, color: Color)? {
        guard !isCount else { return nil }
        // Use the displayed precision and assign exact boundaries away from zero.
        let magnitude = (abs(value) * 100).rounded() / 100
        let distance = thresholds.prefix { magnitude >= $0 }.count
        let index = 4 + (value < 0 ? -distance : distance)
        return level(at: index)
    }

    func levelRange(at index: Int) -> String {
        let t = thresholds.map { $0.formatted() + "%" }
        switch index {
        case 0: return "x ≤ −" + t[3]
        case 1...3: return "−" + t[4-index] + " < x ≤ −" + t[3-index]
        case 4: return "−" + t[0] + " < x < " + t[0]
        case 5...7: return t[index-5] + " ≤ x < " + t[index-4]
        default: return "x ≥ " + t[3]
        }
    }

    func level(at index: Int) -> (number: Int, label: String, color: Color) {
        let distance = abs(index - 4)
        let labels = self == .spread
            ? ["极度恐慌", "恐慌抛售", "亏钱效应强烈", "空头占优", "多空平衡", "多头占优", "赚钱效应强烈", "情绪亢奋", "极度狂热"]
            : ["极度恐慌", "恐慌抛售", "普遍大跌", "普遍承压", "多空平衡", "普遍回暖", "普遍大涨", "情绪亢奋", "极度狂热"]
        let color: Color = index == 4 ? .secondary : (index < 4 ? .green : .red)
        return (index + 1, labels[index], distance == 0 ? color : color.opacity(0.68 + Double(distance) * 0.08))
    }

    func format(_ v: Double) -> String {
        isCount ? String(Int(v)) + " 家" : String(format: "%.2f%%", v)
    }
}

private struct StrengthLevelHelp: View {
    let metric: StrengthMetric
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "questionmark.circle").font(.body)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看\(metric.rawValue)情绪等级")
        .help("查看\(metric.rawValue)情绪等级")
        .popover(isPresented: $presented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(metric.rawValue) · 情绪等级").font(.headline)
                Text("x 为当前市场的\(metric.rawValue)，按两位小数分档。")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        Text("等级")
                        Text("数值区间")
                        Text("市场情绪")
                    }.foregroundStyle(.secondary)
                    ForEach(0..<9, id: \.self) { index in
                        let level = metric.level(at: index)
                        GridRow {
                            Text("L\(level.number)").foregroundStyle(level.color)
                            Text(metric.levelRange(at: index))
                            Text(level.label).foregroundStyle(level.color)
                        }
                    }
                }.monospacedDigit()
            }.padding(16).fixedSize()
        }
    }
}

struct Dashboard: View {
    @Environment(\.colorScheme) var scheme
    @AppStorage("mock") var mock = false
    @AppStorage("auto") var auto = 0
    @AppStorage("python") var python = localPython
    @AppStorage("step") var step = 5
    @AppStorage("period") var period = Period.today
    @AppStorage("cold") var cold = 30.0
    @AppStorage("hot") var hot = 70.0
    @AppStorage("sideWidth") var sideWidth: Double = 210
    @State var store = MarketStore()
    @State private var strength = false
    @State private var metric = StrengthMetric.median
    @State var settings = false
    @State var busy = false
    @State private var recovering = false
    @State private var recoveryStatus = ""
    @State private var nextRecoveryCheck = Date.distantPast
    @State var status = ""
    @State var series = [BreadthMarket: [Breadth]]()
    @State private var provisional = Set<Int>()
    @State var selected: Int?
    var canvas: Color { scheme == .dark ? MacPalette.canvas : Color(nsColor:.windowBackgroundColor) }
    var body: some View {
        MacMainSplitView("LeoSignal",canvas:canvas) {
            MacSidebarButton("情绪指标",systemImage:"waveform.path.ecg",selected:!settings,accent:Color.leoAccent) { settings = false }
            Spacer()
            MacSidebarButton("设置",systemImage:"gearshape",selected:settings,accent:Color.leoAccent) { settings = true }
                .keyboardShortcut(",",modifiers:.command)
        } detail: {
            Group {
                if settings {
                    Preferences()
                } else {
                    marketPanel
                }
            }
        }
        .toolbar(removing: .sidebarToggle)
        .toolbar(.visible, for: .windowToolbar)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background(canvas.ignoresSafeArea())
        .background(MacMainWindowChrome(backgroundColor: NSColor(canvas)))
        .onAppear { if ![5,10,30].contains(step) { step = 5 } }
        .onAppear {
            if python == projectPython && python != localPython { python = localPython }
        }
        .task(id:"\(strength)-\(mock)-\(period)-\(step)") { series = [:]; selected = nil; status = ""; await reload() }
        .task(id:"\(auto)-\(mock)") {
            guard auto > 0 && !mock else { return }
            let now = Date()
            let stamp = Shanghai.stamp(now)
            let close = stamp / 10000 * 10000 + 1500
            if !Shanghai.calendar.isDateInWeekend(now), stamp >= close {
                do {
                    let samples = try await store.read(period:.today,step:1,mock:false)
                    try Task.checkCancellation()
                    if samples.last?.id != close || samples.first?.id != close - 570 {
                        await sync()
                    } else if auto <= 5 {
                        Task { await recover(automatic: true) }
                    }
                } catch is CancellationError { return } catch { status = error.localizedDescription }
                if !Task.isCancelled { await reload() }
            } else if Shanghai.trading(now) {
                await sync()
            }
            while !Task.isCancelled {
                let wait = 60 - Int(Date().timeIntervalSince1970) % 60
                do { try await Task.sleep(for:.seconds(wait)) } catch { return }
                if Shanghai.trading(Date()), Shanghai.stamp(Date()) % 100 % auto == 0 { await sync() }
            }
        }
    }
    private func dayNavigation(_ rows: [Breadth], index selected: Int?) -> some View {
        let index = min(selected ?? rows.count - 1, rows.count - 1)
        return HStack(spacing: 8) {
            Button { self.selected = rows[index - 1].id } label: { Image(systemName: "chevron.left") }
                .disabled(index <= 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("上一交易日")
                .accessibilityLabel("上一交易日")
            Button { self.selected = rows[index + 1].id } label: { Image(systemName: "chevron.right") }
                .disabled(index >= rows.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("下一交易日")
                .accessibilityLabel("下一交易日")
        }
        .buttonStyle(.bordered)
    }

    @State private var showingScoreHelp = false

    private var comparisonControls: some View {
        let rows = series[.all] ?? []
        let index = rows.firstIndex { $0.id == selected }
        let focus = index.map { rows[$0] } ?? rows.last
        return HStack(spacing: 8) {
            if period == .today, let day = rows.last?.id, day / 10000 < Shanghai.stamp(Date()) / 10000 {
                Text("历史分时").font(.caption).foregroundStyle(.secondary)
            }
            Text(focus?.timestamp ?? "市场宽度")
                .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if period == .today, let stamp = focus?.id, provisional.contains(stamp) {
                Text("暂估").foregroundStyle(.orange).help("该时点全市场样本覆盖率为 98% 至不足 99%，收盘后复核")
            }
            Button { showingScoreHelp = true } label: {
                Image(systemName: "questionmark.circle").font(.body)
            }
            .buttonStyle(.plain)
            .help("查看指标说明")
            .accessibilityLabel("查看指标说明")
            .popover(isPresented: $showingScoreHelp, arrowEdge: .top) {
                if strength {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("市场强度").font(.headline)
                        Text("逐股比较现价与昨收。中位数反映典型股票表现，平均值为等权平均。")
                        Text("涨跌幅严格超过 3% 或 5% 才计入相应家数。超过 5% 的股票也计入超过 3% 的家数。")
                        Text("强度差 =（涨超 5% 家数 − 跌超 5% 家数）÷ 有效股票总数 × 100%")
                        Text("负值表示大跌股票更多。")
                    }.padding().frame(width: 300).fixedSize(horizontal: false, vertical: true)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("市场情绪得分说明").font(.headline)
                    Text("得分 = 上涨家数 ÷ 有效股票总数 × 100")
                        .foregroundStyle(.secondary)
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 48, verticalSpacing: 7) {
                        GridRow {
                            Text("得分")
                            Text("情绪文案")
                        }.fontWeight(.semibold).foregroundStyle(.secondary)
                        ForEach(Breadth.sentimentBands, id: \.lower) { band in
                            GridRow {
                                Text("\(band.lower)～\(band.upper)").monospacedDigit()
                                Text(band.label)
                            }
                        }
                    }
                    Text("达到分界值时归入较高一档，100 分计入极致普涨。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16).frame(width: 290)
                }
            }
            if strength {
                Picker("走势指标", selection: $metric) {
                    ForEach(StrengthMetric.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().pickerStyle(.menu).fixedSize()
                if !metric.isCount { StrengthLevelHelp(metric: metric) }
            }
            if mock { Text("模拟数据").foregroundStyle(.orange) }
            Spacer(minLength: 0)
            if period == .today {
                Picker("分时", selection: $step) {
                    ForEach([5, 10, 30], id: \.self) { Text("\($0) 分") }
                }
                .fixedSize()
            } else if period == .day && !rows.isEmpty {
                dayNavigation(rows, index: index)
            }
            Picker("周期", selection: $period) {
                ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
            }.fixedSize()
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.small)
        .font(.callout)
    }

    private func section(_ market: BreadthMarket) -> some View {
        let rows = series[market] ?? []
        let index = rows.firstIndex { $0.id == selected }
        let focus = index.map { rows[$0] } ?? rows.last
        let cursor = Binding<Int?>(get: { index }, set: { i in
            selected = i.flatMap { rows.indices.contains($0) ? rows[$0].id : nil }
        })
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(market.rawValue).font(.headline)
                if strength, let stats = focus?.intensity {
                    let value = metric.value(stats)
                    Text(metric.format(value)).font(.system(size: 22, weight: .semibold))
                    if let level = metric.sentiment(value) {
                        Text("L\(level.number) · \(level.label)")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(level.color)
                    }
                } else if !strength, let p = focus {
                    Text(p.score.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US")))).font(.system(size:22,weight:.semibold))
                    Text(p.sentiment)
                        .foregroundStyle(p.score < cold ? Color.green : p.score > hot ? .red : .secondary)
                    Text("上涨 \(p.up)   下跌 \(p.down)   有效 \(p.total)")
                        .font(.callout)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75).monospacedDigit()
            if rows.isEmpty {
                Text("暂无\(period.rawValue)记录，请同步行情")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Graph(rows:rows, metric: strength ? metric : nil, cold:cold, hot:hot, interval:period == .today ? step : 0, selected:cursor, keepSelection:period == .day)
                    .frame(minHeight: 54, maxHeight: .infinity)
            }
        }
    }

    private var marketPanel: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:16) {
                ForEach([false, true], id: \.self) { mode in
                    Button { strength = mode } label: {
                        Label(mode ? "市场强度" : "市场宽度", systemImage: mode ? "chart.bar" : "chart.xyaxis.line")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10).contentShape(Rectangle())
                            .background(strength == mode ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(.horizontal, 10).padding(.top, 16)
            .frame(width: sideWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            ResizableSplitBar(width: $sideWidth, minWidth: 160, maxWidth: 320)
            VStack(alignment: .leading, spacing: 6) {
                comparisonControls
                ForEach(BreadthMarket.allCases, id: \.self) { market in
                    Divider()
                    section(market).frame(maxHeight: .infinity)
                }
                Divider()
                HStack {
                    Text(mock ? "模拟" : "AKShare · 新浪")
                    if busy {
                        Text("正在同步…").foregroundStyle(.secondary)
                    }
                    Text(status).lineLimit(1).help(status).textSelection(.enabled)
                    Spacer()
                    if period == .today && !mock {
                        if !recoveryStatus.isEmpty {
                            Text(recoveryStatus).lineLimit(1).help(recoveryStatus)
                        }
                        Button(recovering ? "补采中…" : "补采分时") {
                            Task { await recover(automatic: false) }
                        }.disabled(recovering)
                        .help("补采今日缺失的五分钟行情，已有数据不会覆盖")
                    }
                    if busy { ProgressView().controlSize(.small) }
                    Button("同步",systemImage:"arrow.clockwise") { Task { await sync(manual: true) } }
                        .disabled(mock || busy).keyboardShortcut("r")
                }.font(.callout)
            }.padding(12)
        }
    }

    func reload() async {
        do {
            let (range, minutes, demo, mode) = (period, step, mock, strength)
            var data = [BreadthMarket: [Breadth]]()
            for market in BreadthMarket.allCases {
                guard !Task.isCancelled else { return }
                data[market] = try await store.read(period: range, step: minutes, mock: demo, market: market, intensity: mode, allowFallback: true)
            }
            var partial = Set<Int>()
            if !demo, range == .today, let stamp = data[.all]?.last?.id {
                partial = try await store.provisionalStamps(day: stamp / 10000)
            }
            if !Task.isCancelled && range == period && minutes == step && demo == mock && mode == strength { series = data; provisional = partial }
        } catch is CancellationError { return } catch { status = error.localizedDescription }
    }
    private func recover(automatic: Bool) async {
        guard !recovering && !mock else { return }
        recovering = true
        if !automatic { recoveryStatus = "" }
        defer { recovering = false }
        let provider = AKShare(python: python)
        do {
            let result = try await Task.detached(priority: .utility) {
                try provider.recover(automatic: automatic)
            }.value
            if !result.isEmpty {
                recoveryStatus = result
                await reload()
            }
        } catch is CancellationError { return } catch { recoveryStatus = error.localizedDescription }
    }

    func sync(manual: Bool = false) async {
        guard !busy && !mock else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.sync(AKShare(python:python))
            status = "采样完成 " + Date().formatted(date:.omitted,time:.standard)
            if manual || period == .today { selected = nil }
            if (manual || Date() >= nextRecoveryCheck || Shanghai.stamp(Date()) % 10000 >= 1500) && !recovering && (manual || auto <= 5) {
                nextRecoveryCheck = Date().addingTimeInterval(15 * 60)
                Task { await recover(automatic: true) }
            }
            await reload()
        } catch is CancellationError { return } catch { status = error.localizedDescription }
    }
}

/// 可拖动的二级栏宽度分隔条：拖拽调整左侧竖栏宽度，范围受限并持久化到绑定值。
struct ResizableSplitBar: View {
    @Binding var width: Double
    let minWidth: Double
    let maxWidth: Double
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    let origin = startWidth ?? width
                    startWidth = origin
                    width = min(maxWidth, max(minWidth, origin + value.translation.width))
                }
                .onEnded { _ in startWidth = nil }
            )
            .help("拖动调整宽度")
            .overlay(alignment: .trailing) {
                Divider().frame(width: 1).allowsHitTesting(false)
            }
    }
}

struct Graph: View {
    let rows: [Breadth]
    let metric: StrengthMetric?
    let cold, hot: Double
    let interval: Int
    @Binding var selected: Int?
    let keepSelection: Bool
    // 11:30 and 13:00 share trading minute 120.
    private func position(_ index: Int) -> Int {
        guard interval > 0 else { return index }
        return rows[index].tradingSlot(interval)
    }

    // A missing intraday slot interrupts the line. Daily rows skip non-trading days.
    static func lineSegments(_ positions: [Int], interval: Int) -> [Int] {
        var segment = 0
        return positions.indices.map { i in
            if interval > 0 && i > 0 && positions[i] - positions[i-1] > interval {
                segment += 1
            }
            return segment
        }
    }

    var body: some View {
        let values = rows.map { row in
            if let metric { return row.intensity.map(metric.value) ?? 0 }
            return row.score
        }
        let limit = max(1, ceil((values.map { abs($0) }.max() ?? 0) * 1.05))
        let lower = metric?.isCount == false ? -limit : 0.0
        let upper = metric == nil ? 100.0 : limit
        let positions = rows.indices.map(position)
        let segments = Self.lineSegments(positions, interval: interval)
        let last = max(0, rows.count - 1)
        let ticks = (0...min(5,last)).map { $0 * last / max(1,min(5,last)) }
        let domain = interval > 0 ? 0...240 : (rows.count == 1 ? -1 : 0)...max(1, rows.count-1)
        Chart {
            if metric != nil {
                RuleMark(y: .value("零线", 0.0)).foregroundStyle(.secondary)
            }
            ForEach(metric == nil ? [cold,hot] : [Double](),id:\.self) { v in
                RuleMark(y:.value("阈值",v)).lineStyle(StrokeStyle(dash:[5,4]))
                    .foregroundStyle(v == cold ? Color.green : .red)
            }
            ForEach(rows.indices,id:\.self) { i in
                if rows.count == 1 {
                    PointMark(x:.value("时间",positions[i]), y:.value("情绪",values[i]))
                        .symbolSize(110).foregroundStyle(Color.leoAccent)
                        .annotation(position:values[i] > upper * 0.8 ? .bottom : .top) {
                            Text(metric?.format(values[i]) ?? values[i].formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US"))))
                                .font(.headline).foregroundStyle(Color.leoAccent)
                        }
                }
                LineMark(x: .value("时间", positions[i]), y: .value("情绪", values[i]),
                         series: .value("连续时段", segments[i]))
                    .foregroundStyle(Color.leoAccent).symbol(.circle).symbolSize(rows.count < 40 ? 24 : 6)
            }
            if let selected, positions.indices.contains(selected) {
                RuleMark(x:.value("选中",positions[selected])).foregroundStyle(.secondary)
            }
        }
        .chartXScale(domain:domain)
        .chartYScale(domain: lower...upper)
        .chartYAxis {
            if let metric {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { tick in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = tick.as(Double.self) {
                            Text(v.formatted() + (metric.isCount ? "" : "%"))
                        }
                    }
                }
            } else {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100])
            }
        }
        .chartXAxis {
            if interval > 0 {
                AxisMarks(values:[0,60,120,180,240]) { value in
                    if let x = value.as(Int.self) {
                        let minute = x + (x > 120 ? 660 : 570)
                        AxisValueLabel(anchor: x == 0 ? .topLeading : x == 240 ? .topTrailing : .top,
                                       collisionResolution: .disabled) {
                            Text(String(format:"%02d:%02d",minute/60,minute%60)).monospacedDigit()
                        }
                    }
                }
            } else {
                AxisMarks(values:ticks) { value in
                    if let i = value.as(Int.self), rows.indices.contains(i) {
                        AxisValueLabel(anchor: i == 0 ? .topLeading : i == last ? .topTrailing : .top) {
                            Text(rows[i].label).monospacedDigit()
                        }
                    }
                }
            }
        }
        .chartPlotStyle { plot in
            plot.background(LinearGradient(stops:[
                .init(color:.red.opacity(0.30),location:0),
                .init(color:.clear,location:1-hot/100),
                .init(color:.clear,location:1-cold/100),
                .init(color:.green.opacity(0.32),location:1)
            ],startPoint:.top,endPoint:.bottom).opacity(metric == nil ? 1 : 0))
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    if case let .active(pos) = phase, let frame = proxy.plotFrame {
                        let x = proxy.value(atX:pos.x-geo[frame].minX,as:Int.self)
                        if let target = x {
                            selected = positions.indices.min { abs(positions[$0]-target) < abs(positions[$1]-target) }
                        }
                    } else if !keepSelection { selected = nil }
                }
            }
        }
    }
}
