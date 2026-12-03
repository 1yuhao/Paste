import Foundation

struct StackEntry: Identifiable, Equatable {
  let id = UUID()
  let clipID: UUID
}

struct StackQueue {
  private(set) var entries: [StackEntry] = []
  private struct Removal {
    let entry: StackEntry
    let index: Int
    let next: UUID?
    let previous: UUID?
  }
  private var undoHistory: [[Removal]] = []
  var canUndo: Bool { !undoHistory.isEmpty }

  mutating func add(_ clips: [UUID], before anchor: UUID? = nil) {
    let index = entries.firstIndex { $0.id == anchor } ?? entries.endIndex
    entries.insert(contentsOf: clips.map(StackEntry.init(clipID:)), at: index)
  }
  mutating func move(_ id: UUID, before anchor: UUID?) {
    guard id != anchor, let from = entries.firstIndex(where: { $0.id == id }) else { return }
    let item = entries.remove(at: from)
    let index = entries.firstIndex { $0.id == anchor } ?? entries.endIndex
    entries.insert(item, at: index)
  }
  mutating func reverse() { entries.reverse() }

  mutating func remove(_ ids: Set<UUID>) {
    var changes: [Removal] = []
    for (index, item) in entries.enumerated() where ids.contains(item.id) {
      changes.append(Removal(entry: item, index: index,
                             next: index + 1 < entries.count ? entries[index + 1].id : nil,
                             previous: index > 0 ? entries[index - 1].id : nil))
    }
    guard !changes.isEmpty else { return }
    undoHistory.append(changes)
    entries.removeAll { ids.contains($0.id) }
  }
  mutating func undo() {
    guard let changes = undoHistory.popLast() else { return }
    for change in changes.reversed() {
      let next = entries.firstIndex { $0.id == change.next }
      let previous = entries.firstIndex { $0.id == change.previous }
      let index = next ?? previous.map { $0 + 1 } ?? min(change.index, entries.count)
      entries.insert(change.entry, at: index)
    }
  }
}
