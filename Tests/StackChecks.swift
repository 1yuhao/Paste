import Foundation

@main enum StackChecks {
  static func main() {
    let a = UUID(), b = UUID(), c = UUID(), later = UUID()
    var queue = StackQueue()
    queue.add([a, b, a, c])
    let initial = queue.entries
    precondition(Set(initial.map(\.id)).count == 4)
    queue.remove([initial[0].id, initial[2].id])
    queue.add([later], before: queue.entries.first?.id)
    queue.undo()
    precondition(queue.entries.map(\.clipID) == [later, a, b, a, c])
    queue.move(initial[3].id, before: initial[1].id)
    precondition(queue.entries.map(\.clipID) == [later, a, c, b, a])
    queue.reverse()
    let order = queue.entries
    queue.remove(Set(order.map(\.id)))
    precondition(queue.entries.isEmpty && queue.canUndo)
    queue.undo()
    precondition(queue.entries == order && !queue.canUndo)
    queue.remove([order[0].id])
    queue.remove([order[1].id])
    queue.undo()
    queue.undo()
    precondition(queue.entries == order)
    print("通过：重复条目、逐次撤销、撤销时保留新加入的项目、拖动排序、反转和移除最后一项后恢复。")
  }
}
