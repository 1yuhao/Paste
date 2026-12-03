import Foundation
import IOKit
import os

enum SearchDate: String, CaseIterable, Hashable {
  case today = "Today", yesterday = "Yesterday", thisWeek = "This week"
  case lastWeek = "Last week", lastMonth = "Last 30 days"
  var localName: String {
    switch self {
    case .today: return "今天"
    case .yesterday: return "昨天"
    case .thisWeek: return "本周"
    case .lastWeek: return "上周"
    case .lastMonth: return "近30天"
    }
  }
  func predicate(now: Date, calendar: Calendar) -> (Date) -> Bool {
    let interval: DateInterval?
    switch self {
    case .today: interval = calendar.dateInterval(of: .day, for: now)
    case .yesterday:
      interval = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        .flatMap { calendar.dateInterval(of: .day, for: $0) }
    case .thisWeek: interval = calendar.dateInterval(of: .weekOfYear, for: now)
    case .lastWeek:
      interval = calendar.date(byAdding: .weekOfYear, value: -1, to: now)
        .flatMap { calendar.dateInterval(of: .weekOfYear, for: $0) }
    case .lastMonth:
      guard let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) else { return { _ in false } }
      return { start <= $0 && $0 <= now }
    }
    guard let interval else { return { _ in false } }
    return { interval.start <= $0 && $0 < interval.end }
  }
}

enum SearchFilter: Hashable {
  case kind(ClipKind), source(String, String), board(UUID, String), date(SearchDate)
  case thisMac
  static let modelName: String = {
    let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
    guard product != IO_OBJECT_NULL else { return Host.current().localizedName ?? "Mac" }
    defer { IOObjectRelease(product) }
    guard let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
      let name = String(data: data.prefix { $0 != 0 }, encoding: .utf8)?.components(separatedBy: " (").first,
      !name.isEmpty else { return Host.current().localizedName ?? "Mac" }
    return name
  }()
  enum Group: String, CaseIterable { case kind = "类型", source = "应用", board = "图钉板", date = "日期", device = "设备" }
  var group: Group {
    switch self {
    case .kind: return .kind
    case .source: return .source
    case .board: return .board
    case .thisMac: return .device
    case .date: return .date
    }
  }
  var label: String {
    switch self {
    case .kind(.other): return "Unknown"
    case .kind(.image): return "Image"
    case .kind(.color): return "Color"
    case .kind(.file): return "File"
    case .kind(.link): return "Link"
    case .kind(.text): return "Text"
    case let .source(_, name), let .board(_, name): return name
    case .thisMac: return Self.modelName
    case let .date(date): return date.rawValue
    }
  }
  var localName: String {
    switch self {
    case let .kind(kind): return kind.displayName
    case let .date(date): return date.localName
    default: return label
    }
  }
  var symbol: String {
    switch self {
    case .kind(.text): return "text.alignleft"
    case .kind(.link): return "link"
    case .kind(.file): return "doc"
    case .kind(.image): return "photo"
    case .kind(.color): return "paintpalette"
    case .kind(.other): return "questionmark.square"
    case .source: return "app"
    case .board: return "pin.fill"
    case .date: return "calendar"
    case .thisMac: return Self.modelName.contains("Book") ? "laptopcomputer" : "desktopcomputer"
    }
  }
  static func results(in rows: [Clip], query: String, filters: [Self], now: Date = Date(), calendar: Calendar = .current) -> [Clip] {
    let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    if words.isEmpty && filters.isEmpty { return rows }
    let matchesWord: [(String) -> Bool] = words.map { word in
      if word.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains),
        let prefix = try? NSRegularExpression(pattern: #"(?<!\p{Nd})"# + NSRegularExpression.escapedPattern(for: word)) {
        return { text in
          prefix.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
      }
      return { $0.localizedCaseInsensitiveContains(word) }
    }
    let groups = Dictionary(grouping: filters, by: \.group).values.map { group in
      group.map { $0.predicate(now: now, calendar: calendar) }
    }
    let matches: (Clip) -> Bool = { row in
      guard groups.allSatisfy({ $0.contains { accepts in accepts(row) } }) else { return false }
      if matchesWord.isEmpty { return true }
      let text = row.searchable
      return matchesWord.allSatisfy { $0(text) }
    }
    guard !words.isEmpty, rows.count >= 2048 else { return rows.filter(matches) }
    let workers = min(ProcessInfo.processInfo.activeProcessorCount, (rows.count + 1023) / 1024)
    let chunks = OSAllocatedUnfairLock(initialState: Array(repeating: [Clip](), count: workers))
    DispatchQueue.concurrentPerform(iterations: workers) { i in
      let start = rows.count * i / workers
      let end = rows.count * (i + 1) / workers
      let found = rows[start..<end].filter(matches)
      chunks.withLock { $0[i] = found }
    }
    return chunks.withLock { $0.flatMap { $0 } }
  }

  private func predicate(now: Date, calendar: Calendar) -> (Clip) -> Bool {
    switch self {
    case let .kind(kind): return { $0.kind == kind }
    case let .source(id, _): return { $0.appID == id }
    case let .board(id, _): return { $0.board == id }
    // This library contains only records captured on this Mac.
    case .thisMac: return { _ in true }
    case let .date(date):
      let accepts = date.predicate(now: now, calendar: calendar)
      return { accepts($0.time) }
    }
  }
}
