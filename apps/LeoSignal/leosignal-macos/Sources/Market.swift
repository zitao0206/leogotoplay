import Foundation
import GRDB

enum Period: String, CaseIterable { case today = "当日", day = "日线" }

enum BreadthMarket: String, CaseIterable {
    case all = "全A", growth = "创业板", star = "科创板"

    var predicate: String {
        switch self {
        case .all: return "1"
        case .growth: return "code BETWEEN 300000 AND 301999"
        case .star: return "code BETWEEN 688000 AND 689999"
        }
    }
}

struct Intensity {
    let count: Int
    var up3 = 0, down3 = 0, up5 = 0, down5 = 0
    var sum = 0.0
    var median = 0.0
    var mean: Double { sum / Double(count) }
    var spread: Double { Double(up5 - down5) * 100 / Double(count) }

}

struct IntensitySample {
    private var changes = [Double]()
    private var up = 0, down = 0
    private var up3 = 0, down3 = 0, up5 = 0, down5 = 0
    private var sum = 0.0

    mutating func add(price: Int, previous: Int) {
        let delta = (price - previous) * 100
        let change = Double(delta) / Double(previous)
        if delta > 0 { up += 1 }
        if delta < 0 { down += 1 }
        changes.append(change)
        sum += change
        if delta > 3 * previous { up3 += 1 }
        if delta > 5 * previous { up5 += 1 }
        if delta < -3 * previous { down3 += 1 }
        if delta < -5 * previous { down5 += 1 }
    }

    mutating func point(_ stamp: Int) -> Breadth {
        changes.sort()
        let n = changes.count
        let median = (changes[(n-1)/2] + changes[n/2]) / 2
        let stats = Intensity(count: n, up3: up3, down3: down3, up5: up5, down5: down5, sum: sum, median: median)
        return Breadth(id: stamp, up: up, down: down, total: n, intensity: stats)
    }
}

struct Breadth: Identifiable {
    let id: Int
    let up, down, total: Int
    var intensity: Intensity? = nil
    var score: Double { 100 * Double(up) / Double(total) }
    static let sentimentBands: [(lower: Int, upper: Int, label: String)] = [
        (0, 10, "极度恐慌"), (10, 20, "极致冰点"), (20, 30, "冰点"),
        (30, 45, "情绪偏弱"), (45, 55, "多空平衡"), (55, 70, "情绪回暖"),
        (70, 80, "情绪强势"), (80, 90, "市场普涨"), (90, 100, "极致普涨")
    ]
    var sentiment: String {
        Self.sentimentBands.last { score >= Double($0.lower) }?.label ?? "—"
    }
    // Live samples update the current slot, retaining their actual timestamp.
    func tradingSlot(_ interval: Int) -> Int {
        let time = id % 10000
        let minutes = time / 100 * 60 + time % 100
        let elapsed = minutes - 570 - (time >= 1300 ? 90 : 0)
        return elapsed / interval * interval
    }

    var timestamp: String { String(format: "%08d · %02d:%02d", id/10000,id/100%100,id%100) }
    var label: String {
        let s = String(id)
        return id % 10000 == 1500 ? String(s.dropFirst(4).prefix(2)) + "/" + s.dropFirst(6).prefix(2) : String(s.suffix(4).prefix(2)) + ":" + s.suffix(2)
    }
}

enum Shanghai {
    static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }
    static func stamp(_ date: Date) -> Int {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyyMMddHHmm"
        return Int(f.string(from: date))!
    }
    static func trading(_ date: Date) -> Bool {
        let t = stamp(date) % 10000
        return !calendar.isDateInWeekend(date) && (930...1130 ~= t || 1300...1500 ~= t)
    }
}

protocol MarketDataProvider: Sendable {
    func snapshot() throws -> [[Int]]
}

struct AKShare: MarketDataProvider {
    let python: String
    func snapshot() throws -> [[Int]] {
        let data = try run("feed")
        return try JSONDecoder().decode([[Int]].self, from: Data(data.split(separator: 10).last ?? data[...]))
    }

    func recover(automatic: Bool) throws -> String {
        let data = try run("backfill", arguments: automatic ? ["--auto"] : [])
        return String(decoding: data, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
    }

    private func run(_ name: String, arguments: [String] = []) throws -> Data {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: python)
        guard let script = Bundle.main.url(forResource: name, withExtension: "py") else {
            throw CocoaError(.fileNoSuchFile)
        }
        p.arguments = [script.path] + arguments
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let last = String(decoding: data, as: UTF8.self).split(separator: "\n").last.map(String.init)
            let message = last?.replacingOccurrences(of: "RuntimeError: ", with: "") ?? "行情采集失败"
            throw NSError(domain: "AKShare", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data
    }
}

actor MarketStore {
    static let url = URL.applicationSupportDirectory.appending(path: "LeoSignal/market.sqlite")
    private var pool: DatabasePool?
    private let file: URL
    init(file: URL = MarketStore.url) { self.file = file }
    private func database() throws -> DatabasePool {
        if let pool { return pool }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let db = try DatabasePool(path: file.path)
        var migrations = DatabaseMigrator()
        migrations.registerMigration("quotes-v1") { db in
            try db.execute(sql: """
            CREATE TABLE quotes(stamp INTEGER, code INTEGER, price INTEGER, previous INTEGER,
              shares INTEGER, cents INTEGER, source TEXT NOT NULL DEFAULT 'akshare',
              PRIMARY KEY(stamp,code)) WITHOUT ROWID
            """)
        }
        try migrations.migrate(db)
        pool = db
        return db
    }

    func sync(_ provider: any MarketDataProvider) async throws {
        // Keep cached charts readable while the network process is running.
        let rows = try await Task.detached(priority: .utility) { try provider.snapshot() }.value
        let time = Shanghai.stamp(Date())
        let hhmm = time % 10000
        let stamp = time / 10000 * 10000 + (hhmm >= 1500 ? 1500 : (1131...1259 ~= hhmm ? 1130 : hhmm))
        guard stamp >= 202612010000, rows.count >= 4000, rows.allSatisfy({$0.count == 6}) else { throw CocoaError(.fileReadCorruptFile) }
        try await database().write { db in
            // Opening breadth uses opening prices only. Intraday turnover is unknown at open.
            let opening = time / 10000 * 10000 + 930
            let exists = try Bool.fetchOne(db, sql:"SELECT EXISTS(SELECT 1 FROM quotes WHERE stamp=?)", arguments:[opening])
            if exists != true {
                let add = try db.makeStatement(sql:"INSERT INTO quotes(stamp,code,price,previous,source) VALUES(?,?,?,?,'sina-open')")
                for r in rows where r[5] > 0 {
                    try add.execute(arguments:[opening,r[0],r[5],r[2]])
                }
            }
            guard stamp != opening else { return }
            try db.execute(sql:"DELETE FROM quotes WHERE stamp=?", arguments:[stamp])
            let insert = try db.makeStatement(sql:"INSERT INTO quotes(stamp,code,price,previous,shares,cents) VALUES(?,?,?,?,?,?)")
            for r in rows { try insert.execute(arguments:[stamp,r[0],r[1],r[2],r[3],r[4]]) }
        }
    }

    func provisionalStamps(day: Int) throws -> Set<Int> {
        try database().read { db in
            Set(try Int.fetchAll(db, sql: "SELECT DISTINCT stamp FROM quotes WHERE stamp BETWEEN ? AND ? AND source='sina-partial'", arguments: [day*10000+930, day*10000+1500]))
        }
    }

    func read(period: Period, step: Int, mock: Bool, market: BreadthMarket = .all, intensity: Bool = false, allowFallback: Bool = false) throws -> [Breadth] {
        let today = Shanghai.stamp(Date()) / 10000
        let raw: [Breadth]
        if mock {
            raw = (0..<(period == .today ? 242 : 90)).compactMap { i in
                let minutes = i <= 120 ? 570+i : 780+i-121
                let date = Shanghai.calendar.date(byAdding: .day, value: i-89, to: Date())!
                if period != .today && Shanghai.calendar.isDateInWeekend(date) { return nil }
                let t = period == .today ? today*10000+minutes/60*100+minutes%60 : Shanghai.stamp(date)/10000*10000+1500
                let x = Double(i) / (period == .today ? 19 : 4)
                let total = market == .all ? 5400 : market == .growth ? 1400 : 610
                let phase = x + (market == .all ? 0 : market == .growth ? 0.5 : -0.6)
                let n = Int(Double(total) * (0.48 + 0.29*sin(phase) + 0.08*cos(phase*3)))
                if intensity {
                    var sample = IntensitySample()
                    for j in 0..<total {
                        let sign = j < n ? 1 : j < n + total/50 ? 0 : -1
                        sample.add(price: 10000 + sign * ((j * 37 + i) % 650 + 1), previous: 10000)
                    }
                    return sample.point(t)
                }
                return Breadth(id:t, up:n, down:total-total/50-n, total:total)
            }
        } else {
            raw = try database().read { db in
                let filter: String
                if period == .today {
                    var day = today
                    if allowFallback {
                        // Ignore historical close-only imports when looking for a session.
                        day = try Int.fetchOne(db, sql: """
                            SELECT stamp / 10000 FROM quotes
                            WHERE stamp <= ? AND (stamp >= ? OR stamp % 10000 <> 1500)
                            ORDER BY stamp DESC LIMIT 1
                            """, arguments: [today * 10000 + 1500, today * 10000]) ?? today
                    }
                    filter = "stamp BETWEEN \(day * 10000 + 930) AND \(day * 10000 + 1500)"
                } else {
                    filter = "stamp%10000=1500"
                }
                if intensity {
                    let cursor = try Row.fetchCursor(db, sql: """
                        SELECT stamp,price,previous FROM quotes
                        WHERE \(filter) AND \(market.predicate) AND price > 0 AND previous > 0
                        ORDER BY stamp
                        """)
                    var points = [Breadth]()
                    var sample = IntensitySample()
                    var stamp: Int?
                    while let row = try cursor.next() {
                        let t: Int = row[0]
                        if let last = stamp, last != t {
                            points.append(sample.point(last))
                            sample = IntensitySample()
                            try Task.checkCancellation()
                        }
                        stamp = t
                        sample.add(price: row[1], previous: row[2])
                    }
                    if let stamp { points.append(sample.point(stamp)) }
                    return points
                }
                return try Row.fetchAll(db, sql: """
                SELECT stamp,sum(price>previous),sum(price<previous),count(*) FROM quotes
                WHERE \(filter) AND \(market.predicate) GROUP BY stamp ORDER BY stamp
                """).map { Breadth(id:$0[0],up:$0[1],down:$0[2],total:$0[3]) }
            }
        }
        var groups = [Int:Breadth]()
        for point in raw {
            let t = point.id
            let key: Int
            switch period {
            case .today:
                key = point.tradingSlot(step)
                if t % 10000 == 1300, groups[key]?.id == t / 10000 * 10000 + 1130 { continue }
            case .day: key = t
            }
            groups[key] = point
        }
        return groups.values.sorted { $0.id < $1.id }
    }
}
