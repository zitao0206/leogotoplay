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
        }.defaultSize(width: 1100,height: 680)
    }
}

let localPython = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: ".venv/bin/python").path

struct Dashboard: View {
    @Environment(\.colorScheme) var scheme
    @AppStorage("mock") var mock = false
    @AppStorage("auto") var auto = 0
    @AppStorage("python") var python = localPython
    @AppStorage("step") var step = 1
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
            MacSidebarButton("情绪指标",systemImage:"waveform.path.ecg",selected:true,accent:Color.leoAccent) {}
            Spacer()
            MacSidebarButton("设置",systemImage:"gearshape",selected:false,accent:Color.leoAccent) { settings = true }
                .keyboardShortcut(",",modifiers:.command)
        } detail: {
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:16) {
                    Text("宽基情绪").font(.headline).foregroundStyle(.secondary)
                    Label("大盘 · 全部 A 股",systemImage:"chart.xyaxis.line")
                        .padding(10).background(Color.leoAccent.opacity(0.12),in:RoundedRectangle(cornerRadius:8))
                    Spacer()
                }.padding()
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
                            Text(p.score.formatted(.number.precision(.fractionLength(2)))).font(.system(size:40,weight:.semibold))
                            Text(p.score < cold ? "冰点" : p.score > hot ? "热点" : "常态")
                                .foregroundStyle(p.score < cold ? Color.green : p.score > hot ? .red : .secondary)
                            Spacer()
                            Text("上涨 \(p.up)   下跌 \(p.down)   有效 \(p.total)")
                        }.monospacedDigit()
                    }
                    HStack {
                        Text(focus?.timestamp ?? "上涨家数 / 有效股票数 × 100")
                            .foregroundStyle(.secondary)
                        Spacer()
                        if period == .today {
                            Picker("",selection:$step) {
                                ForEach([1,5,10,30],id:\.self) { Text("\($0) 分") }
                            }.pickerStyle(.segmented).frame(width:240)
                        }
                    }
                    if rows.isEmpty {
                        ContentUnavailableView("暂无\(period.rawValue)记录",systemImage:"chart.xyaxis.line",description:Text("同步行情，或在设置中切换到模拟数据"))
                    } else {
                        if rows.count == 1 {
                            Text("仅有 1 个采样点，后续采样后显示趋势。未采集的历史分钟无法从当前快照还原。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Graph(rows:rows, cold:cold, hot:hot, interval:period == .today ? step : 0, selected:$selected)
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
        .sheet(isPresented:$settings) { Preferences() }
        .task(id:"\(mock)-\(period)-\(step)") { rows = []; selected = nil; status = ""; await reload() }
        .task(id:"\(auto)-\(mock)") {
            guard auto > 0 && !mock else { return }
            let now = Date()
            let stamp = Shanghai.stamp(now)
            let close = stamp / 10000 * 10000 + 1500
            if !Shanghai.calendar.isDateInWeekend(now), stamp >= close {
                do {
                    let latest = try await store.read(period:.today,step:1,mock:false).last
                    if latest?.id != close && !Task.isCancelled { await sync() }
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
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering ? Color.leoAccent.opacity(0.35) : Color.clear)
            .frame(width: 6)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    width = min(maxWidth, max(minWidth, width + value.translation.width))
                }
            )
            .help("拖动调整宽度")
            .overlay(alignment: .trailing) {
                Divider().frame(width: 1)
            }
    }
}

struct Graph: View {
    let rows: [Breadth]
    let cold, hot: Double
    let interval: Int
    @Binding var selected: Int?
    var segments: [Int] {
        var current = 0
        return rows.indices.map { i in
            func minute(_ t:Int) -> Int { t/100%100*60+t%100 }
            if interval > 0 && i > 0 && minute(rows[i].id)/interval - minute(rows[i-1].id)/interval > 1 { current += 1 }
            return current
        }
    }
    var body: some View {
        let groups = segments
        Chart {
            ForEach([cold,hot],id:\.self) { v in
                RuleMark(y:.value("阈值",v)).lineStyle(StrokeStyle(dash:[5,4]))
                    .foregroundStyle(v == cold ? Color.green : .red)
            }
            ForEach(rows.indices,id:\.self) { i in
                if rows.count == 1 {
                    PointMark(x:.value("时间",i), y:.value("情绪",rows[i].score))
                        .symbolSize(110).foregroundStyle(Color.leoAccent)
                        .annotation(position:rows[i].score > 80 ? .bottom : .top) {
                            Text(rows[i].score.formatted(.number.precision(.fractionLength(2))))
                                .font(.headline).foregroundStyle(Color.leoAccent)
                        }
                }
                LineMark(x:.value("时间",i),y:.value("情绪",rows[i].score),series:.value("区段",groups[i]))
                    .foregroundStyle(Color.leoAccent).symbol(.circle).symbolSize(rows.count < 40 ? 24 : 6)
            }
            if let selected {
                RuleMark(x:.value("选中",selected)).foregroundStyle(.secondary)
            }
        }
        .chartXScale(domain: (rows.count == 1 ? -1 : 0)...max(1, rows.count-1))
        .chartYScale(domain:0...100)
        .chartXAxis {
            AxisMarks(values:Array(stride(from:0,to:rows.count,by:max(1,(rows.count+5)/6)))) { value in
                if let i = value.as(Int.self), rows.indices.contains(i) { AxisValueLabel(rows[i].label) }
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
                        selected = proxy.value(atX:pos.x-geo[frame].minX,as:Int.self)
                    } else { selected = nil }
                }
            }
        }
    }
}
