import Foundation
import GRDB

enum Period: String, CaseIterable { case today = "当日", day = "日线", week = "周线" }

struct Breadth: Identifiable {
    let id: Int
    let up, down, total: Int
    var score: Double { 100 * Double(up) / Double(total) }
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

protocol MarketDataProvider {
    func snapshot() throws -> [[Int]]
}

struct AKShare: MarketDataProvider {
    let python: String
    func snapshot() throws -> [[Int]] {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = [Bundle.main.url(forResource: "feed", withExtension: "py")!.path]
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "AKShare", code: 1, userInfo: [NSLocalizedDescriptionKey: String(decoding: data.suffix(240), as: UTF8.self)])
        }
        return try JSONDecoder().decode([[Int]].self, from: Data(data.split(separator: 10).last ?? data[...]))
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

    func sync(_ provider: any MarketDataProvider) throws {
        let rows = try provider.snapshot()
        let time = Shanghai.stamp(Date())
        let hhmm = time % 10000
        let stamp = time / 10000 * 10000 + (hhmm >= 1500 ? 1500 : (1131...1259 ~= hhmm ? 1130 : hhmm))
        guard stamp >= 202612010000, rows.count >= 4000, rows.allSatisfy({$0.count == 6}) else { throw CocoaError(.fileReadCorruptFile) }
        try database().write { db in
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

    func read(period: Period, step: Int, mock: Bool) throws -> [Breadth] {
        let today = Shanghai.stamp(Date()) / 10000
        let raw: [Breadth]
        if mock {
            raw = (0..<(period == .today ? 242 : 90)).compactMap { i in
                let minutes = i <= 120 ? 570+i : 780+i-121
                let date = Shanghai.calendar.date(byAdding: .day, value: i-89, to: Date())!
                if period != .today && Shanghai.calendar.isDateInWeekend(date) { return nil }
                let t = period == .today ? today*10000+minutes/60*100+minutes%60 : Shanghai.stamp(date)/10000*10000+1500
                let x = Double(i) / (period == .today ? 19 : 4)
                let n = Int(2600+1550*sin(x)+450*cos(x*3))
                return Breadth(id:t, up:n, down:5300-n, total:5400)
            }
        } else {
            raw = try database().read { db in
                let filter = period == .today ? "stamp >= \(today*10000)" : "stamp%10000=1500"
                return try Row.fetchAll(db, sql: """
                SELECT stamp,sum(price>previous),sum(price<previous),count(*) FROM quotes
                WHERE \(filter) GROUP BY stamp ORDER BY stamp
                """).map { Breadth(id:$0[0],up:$0[1],down:$0[2],total:$0[3]) }
            }
        }
        var groups = [Int:Breadth]()
        for point in raw {
            let t = point.id
            let key: Int
            switch period {
            case .today: key = (t/100%100*60 + t%100 + step - 1)/step
            case .day: key = t
            case .week:
                let c = Shanghai.calendar
                let d = c.date(from: DateComponents(year:t/100000000, month:t/1000000%100, day:t/10000%100))!
                key = c.component(.yearForWeekOfYear,from:d)*100+c.component(.weekOfYear,from:d)
            }
            groups[key] = point
        }
        return groups.values.sorted { $0.id < $1.id }
    }
}
