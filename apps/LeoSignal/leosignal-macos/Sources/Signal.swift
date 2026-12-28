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
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100,height: 680)
    }
}

let localPython = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: ".venv/bin/python").path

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
    @State var settings = false
    @State var busy = false
    @State var status = ""
    @State var rows = [Breadth]()
    @State var selected: Int?
    var canvas: Color { scheme == .dark ? MacPalette.canvas : Color(nsColor:.windowBackgroundColor) }
    var focus: Breadth? {
        if let selected, rows.indices.contains(selected) { return rows[selected] }
        return rows.last
    }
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
            .ignoresSafeArea(.container, edges: .top)
        }
        .toolbar(removing: .sidebarToggle)
        .background(MacMainWindowChrome(backgroundColor: NSColor(canvas)))
        .onAppear { if ![5,10,30].contains(step) { step = 5 } }
        .task(id:"\(mock)-\(period)-\(step)") { rows = []; selected = nil; status = ""; await reload() }
        .task(id:"\(auto)-\(mock)") {
            guard auto > 0 && !mock else { return }
            let now = Date()
            let stamp = Shanghai.stamp(now)
            let close = stamp / 10000 * 10000 + 1500
            if !Shanghai.calendar.isDateInWeekend(now), stamp >= close {
                do {
                    let samples = try await store.read(period:.today,step:1,mock:false)
                    if (samples.last?.id != close || samples.first?.id != close - 570) && !Task.isCancelled { await sync() }
                } catch { status = error.localizedDescription }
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
    private var dayNavigation: some View {
        let index = min(selected ?? rows.count - 1, rows.count - 1)
        return HStack(spacing: 8) {
            Button { selected = index - 1 } label: { Image(systemName: "chevron.left") }
                .disabled(index <= 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("上一交易日")
                .accessibilityLabel("上一交易日")
            Button { selected = index + 1 } label: { Image(systemName: "chevron.right") }
                .disabled(index >= rows.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("下一交易日")
                .accessibilityLabel("下一交易日")
        }
        .buttonStyle(.bordered)
    }

    private var marketPanel: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:16) {
                Text("宽基情绪").font(.headline).foregroundStyle(.secondary)
                Label("大盘 · 全部 A 股",systemImage:"chart.xyaxis.line")
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor),in:RoundedRectangle(cornerRadius:8, style: .continuous))
                Spacer()
            }.padding(.horizontal, 10).padding(.top, 16)
            .frame(width: sideWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            ResizableSplitBar(width: $sideWidth, minWidth: 160, maxWidth: 320)
            VStack(alignment:.leading,spacing:18) {
                HStack {
                    Text("大盘情绪").font(.title.bold())
                    if mock { Text("模拟数据").foregroundStyle(.orange) }
                    Spacer()
                    Picker("",selection:$period) {
                        ForEach(Period.allCases,id:\.self){ Text($0.rawValue) }
                    }.pickerStyle(.segmented).frame(width:200)
                }
                if let p = focus {
                    HStack(alignment:.firstTextBaseline) {
                        Text(p.score.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US")))).font(.system(size:40,weight:.semibold))
                        Text(p.score < cold ? "冰点" : p.score > hot ? "热点" : "常态")
                            .foregroundStyle(p.score < cold ? Color.green : p.score > hot ? .red : .secondary)
                        Text("上涨 \(p.up)   下跌 \(p.down)   有效 \(p.total)")
                            .padding(.leading, 16)
                        Spacer()
                        if period == .day { dayNavigation }
                    }.monospacedDigit()
                }
                HStack {
                    Text(focus?.timestamp ?? "上涨家数 / 有效股票数 × 100")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if period == .today {
                        Picker("",selection:$step) {
                            ForEach([5,10,30],id:\.self) { Text("\($0) 分") }
                        }.pickerStyle(.segmented).frame(width:190)
                    }
                }
                if rows.isEmpty {
                    ContentUnavailableView("暂无\(period.rawValue)记录",systemImage:"chart.xyaxis.line",description:Text("同步行情，或在设置中切换到模拟数据"))
                } else {
                    if rows.count == 1 {
                        Text("仅有 1 个采样点，后续采样后显示趋势。未采集的历史分钟无法从当前快照还原。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Graph(rows:rows, cold:cold, hot:hot, interval:period == .today ? step : 0, selected:$selected, keepSelection:period == .day)
                }
                Divider()
                HStack {
                    Text(mock ? "模拟" : "AKShare · 新浪")
                    Text(busy ? "正在获取全市场行情，通常需要约 1 分钟…" : status).lineLimit(2).help(status).textSelection(.enabled)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button("同步",systemImage:"arrow.clockwise") { Task { await sync() } }
                        .disabled(mock || busy).keyboardShortcut("r")
                }.font(.callout)
            }.padding(24)
        }
    }

    func reload() async {
        do {
            let data = try await store.read(period:period,step:step,mock:mock)
            if !Task.isCancelled { rows = data }
        } catch { status = error.localizedDescription }
    }
    func sync() async {
        guard !busy && !mock else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.sync(AKShare(python:python))
            status = "采样完成 " + Date().formatted(date:.omitted,time:.standard)
            await reload()
        } catch { status = error.localizedDescription }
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
    let cold, hot: Double
    let interval: Int
    @Binding var selected: Int?
    let keepSelection: Bool
    // 11:30 and 13:00 share trading minute 120.
    private func position(_ index: Int) -> Int {
        guard interval > 0 else { return index }
        let time = rows[index].id % 10000
        let minutes = time / 100 * 60 + time % 100
        return time >= 1300 ? 120 + minutes - 780 : minutes - 570
    }

    var body: some View {
        let positions = rows.indices.map(position)
        let last = max(0, rows.count - 1)
        let ticks = (0...min(5,last)).map { $0 * last / max(1,min(5,last)) }
        let domain = interval > 0 ? 0...240 : (rows.count == 1 ? -1 : 0)...max(1, rows.count-1)
        Chart {
            ForEach([cold,hot],id:\.self) { v in
                RuleMark(y:.value("阈值",v)).lineStyle(StrokeStyle(dash:[5,4]))
                    .foregroundStyle(v == cold ? Color.green : .red)
            }
            ForEach(rows.indices,id:\.self) { i in
                if rows.count == 1 {
                    PointMark(x:.value("时间",positions[i]), y:.value("情绪",rows[i].score))
                        .symbolSize(110).foregroundStyle(Color.leoAccent)
                        .annotation(position:rows[i].score > 80 ? .bottom : .top) {
                            Text(rows[i].score.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US"))))
                                .font(.headline).foregroundStyle(Color.leoAccent)
                        }
                }
                LineMark(x:.value("时间",positions[i]),y:.value("情绪",rows[i].score))
                    .foregroundStyle(Color.leoAccent).symbol(.circle).symbolSize(rows.count < 40 ? 24 : 6)
            }
            if let selected, positions.indices.contains(selected) {
                RuleMark(x:.value("选中",positions[selected])).foregroundStyle(.secondary)
            }
        }
        .chartXScale(domain:domain)
        .chartYScale(domain:0...100)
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
            ],startPoint:.top,endPoint:.bottom))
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
