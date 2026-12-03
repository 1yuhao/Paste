import Foundation

@main struct SearchChecks {
  static func main() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    calendar.firstWeekday = 2
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 30))!
    let previous = calendar.date(byAdding: .hour, value: -1, to: now)!
    let board = UUID()
    let a = Clip(time: now, appID: "editor", appName: "编辑器", kind: .text, text: "设计 Review", board: board)
    let b = Clip(time: previous, appID: "browser", appName: "浏览器", kind: .link, text: "https://test.invalid/review")
    let c = Clip(time: now, appID: "editor", appName: "编辑器", kind: .color, text: "#123456", board: board)
    let rows = [a,b,c]
    func match(_ filters: [SearchFilter], _ query: String = "") -> [UUID] {
      SearchFilter.results(in: rows, query: query, filters: filters, now: now, calendar: calendar).map(\.id)
    }
    let types: [SearchFilter] = [.kind(.text), .kind(.link)]
    precondition(match(types, "review") == [a.id,b.id])
    precondition(match(types + [.source("editor", "编辑器"), .board(board, "模板")], "设计 REview") == [a.id])
    precondition(match([.source("editor", "编辑器"), .source("browser", "浏览器")]) == rows.map(\.id))
    precondition(match([.date(.today)]) == [a.id,c.id])
    precondition(match([.date(.yesterday)]) == [b.id])
    precondition(match([.date(.thisWeek)]) == [a.id,c.id])
    precondition(match([.date(.lastWeek)]) == [b.id])
    let cutoff = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))!
    let recent = SearchDate.lastMonth.predicate(now: now, calendar: calendar)
    precondition(recent(cutoff) && !recent(cutoff.addingTimeInterval(-1)))
    precondition(recent(now) && !recent(now.addingTimeInterval(1)))
    precondition(match([.thisMac, .kind(.text)], "review") == [a.id])
    precondition(!SearchFilter.thisMac.label.isEmpty)
    precondition(match([], "missing").isEmpty)
    let numbered = ["01", "10", "11"].map { Clip(appID: "qa", appName: "QA", kind: .text, text: "横向样卡 " + $0) }
    func numbers(_ query: String) -> [String] {
      SearchFilter.results(in: numbered, query: query, filters: []).map(\.text)
    }
    precondition(numbers("横向样卡 1") == ["横向样卡 10", "横向样卡 11"])
    precondition(numbers("11 横向样卡") == ["横向样卡 11"])
    precondition(numbers("01 横向样卡") == ["横向样卡 01"])
    precondition(numbers("1 01 横向样卡").isEmpty)
    let many = (0..<4097).map { index in
      Clip(time: index.isMultiple(of: 3) ? previous : now, appID: "editor", appName: "编辑器",
           kind: .text, text: index.isMultiple(of: 5) ? "蓝色 Review 123" : "便笺 01")
    }
    let hits = many.filter { $0.text.hasPrefix("蓝色") && $0.time == now }.map(\.id)
    let found = SearchFilter.results(in: many, query: "reView 12 蓝色", filters: [.date(.today), .kind(.text)], now: now, calendar: calendar)
    precondition(found.map(\.id) == hits)
    print("通过：多词及数字查询、日期边界、筛选组合、大列表并行匹配与原始顺序。")
  }
}
