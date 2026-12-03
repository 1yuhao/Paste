import AppKit

@main enum PinboardChecks {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
    let format = NSPasteboard.PasteboardType.string.rawValue
    func raw(_ text: String) -> [Formats] { [[format: Data(text.utf8)]] }
    var last: UUID!
    let persistedBoard = Board(name: "顺序验收", color: 7)
    var persistedOrder: [UUID] = []
    do {
      let lib = try Library(root: root, pasteboard: pb)
      let board = lib.archive.boards[0].id
      let cards = ["10", "11", "12", "15"].map { lib.add(raw($0), appID: "test", name: "test")!.id }
      let (a,b,c,d) = (cards[0],cards[1],cards[2],cards[3])
      func row(_ id: UUID) -> Clip? { lib.archive.entries.first { $0.id == id } }
      lib.pin([a,b,c], to: board)
      lib.pin([d], to: board)
      precondition(lib.archive.boardOrder == [d,c,b,a])
      lib.moveCards([c,b], in: board, relativeTo: a, after: true)
      precondition(lib.archive.boardOrder == [d,a,c,b])
      lib.moveCards([c,b], in: board, relativeTo: d, after: false)
      precondition(lib.archive.boardOrder == [c,b,d,a])
      lib.cardUndo.undo()
      precondition(lib.archive.boardOrder == [d,a,c,b])
      lib.cardUndo.redo()
      precondition(lib.archive.boardOrder == [c,b,d,a])
      lib.moveCards([c,b], in: board, relativeTo: b, after: false)
      precondition(lib.archive.boardOrder == [c,b,d,a])
      lib.deleteCards([b,d], from: .pinboard)
      precondition(lib.archive.boardOrder == [c,a] && row(b)!.inHistory && row(b)!.board == nil)
      lib.cardUndo.undo()
      precondition(lib.archive.boardOrder == [c,b,d,a])
      lib.deleteCards([a], from: .history)
      precondition(!row(a)!.inHistory && row(a)!.board == board && lib.formats(a) == raw("10"))
      lib.cardUndo.undo()
      precondition(row(a)!.inHistory && lib.archive.boardOrder == [c,b,d,a])
      lib.cardUndo.redo()
      let recaptured = lib.add(raw("10"), appID: "test", name: "test")!
      precondition(recaptured.id == a && recaptured.inHistory && recaptured.board == board)

      let boardOnly = lib.add(raw("board only"), appID: "test", name: "test", board: board)!
      precondition(!boardOnly.inHistory)
      lib.deleteCards([boardOnly.id, c], from: .pinboard)
      precondition(row(boardOnly.id) == nil && row(c)!.board == nil && row(c)!.inHistory)
      lib.cardUndo.undo()
      precondition(lib.archive.boardOrder == [boardOnly.id,c,b,d,a])
      precondition(lib.formats(boardOnly.id) == raw("board only"))
      lib.deleteCards([a], from: .everywhere)
      precondition(row(a) == nil)
      lib.cardUndo.undo()
      precondition(row(a)!.inHistory && row(a)!.board == board)
      let gray = Board(name: "灰色板", color: 7)
      let next = Board(name: "右侧板", color: 4)
      lib.update { $0.boards += [gray, next] }
      lib.deleteBoard(gray.id)
      precondition(lib.archive.boards.map(\.id) == [board, next.id])
      lib.cardUndo.undo()
      precondition(lib.archive.boards[1] == gray)
      lib.cardUndo.redo()
      precondition(!lib.archive.boards.contains(gray))
      lib.cardUndo.undo()
      let added = lib.add(raw("撤销后新加"), appID: "test", name: "test", board: gray.id)!
      lib.cardUndo.redo()
      precondition(lib.archive.boards.contains(gray) && row(added.id)?.board == gray.id)
      lib.deleteBoard(gray.id)
      lib.deleteBoard(next.id)
      lib.remove([b], from: .history)
      lib.deleteBoard(board)
      precondition(lib.archive.boards.isEmpty && lib.archive.boardOrder.isEmpty)
      precondition(row(b) == nil && row(boardOnly.id) == nil)
      precondition(row(a)!.inHistory && row(a)!.board == nil)
      lib.update { $0.boards.append(persistedBoard) }
      lib.pin([a,c,d], to: persistedBoard.id)
      lib.moveCards([a,d], in: persistedBoard.id, relativeTo: c, after: false)
      persistedOrder = [a,d,c]

      let destination = Board(name: "转入", color: 2)
      lib.update { $0.boards.append(destination) }
      let fresh = lib.add(raw("未固定样本"), appID: "test", name: "test")!.id
      lib.pin([d, fresh, c], to: destination.id)
      precondition(lib.archive.boardOrder == [c, fresh, d, a])
      let recopy = lib.add(raw("未固定样本"), appID: "second", name: "second")!
      precondition(recopy.id == fresh)
      lib.cardUndo.undo()
      precondition(lib.archive.boardOrder == persistedOrder)
      precondition(row(d)?.board == persistedBoard.id && row(c)?.board == persistedBoard.id)
      precondition(row(fresh)?.board == nil && row(fresh)?.appID == "second")
      lib.cardUndo.redo()
      precondition(lib.archive.boardOrder == [c, fresh, d, a])
      precondition([c, fresh, d].allSatisfy { row($0)?.board == destination.id })
      lib.cardUndo.undo()
      lib.deleteBoard(destination.id)

      lib.update { $0.boardOrder = [] }
      let legacyOrder = lib.archive.entries.filter { $0.board == persistedBoard.id }.map(\.id)
      let middle = legacyOrder[1]
      lib.moveCards([middle], in: persistedBoard.id, relativeTo: legacyOrder[2], after: true)
      lib.cardUndo.undo()
      precondition(lib.archive.boardOrder == legacyOrder)
      lib.moveCards([middle], in: persistedBoard.id, relativeTo: legacyOrder[0], after: true)
      precondition(lib.cardUndo.canRedo)
      lib.cardUndo.redo()
      precondition(lib.archive.boardOrder == [legacyOrder[0], legacyOrder[2], middle])
      persistedOrder = lib.archive.boardOrder
      last = a
    }
    let reopened = try Library(root: root, pasteboard: pb)
    precondition(reopened.archive.entries.first { $0.id == last }?.inHistory == true)
    precondition(reopened.archive.boards == [persistedBoard])
    precondition(reopened.archive.boardOrder == persistedOrder)
    precondition(reopened.archive.entries.filter { persistedOrder.contains($0.id) }.allSatisfy { $0.board == persistedBoard.id })
    print("通过：批量固定、跨板移动和重排的撤销重做、双列表删除与撤销、再次复制、空板删除与撤销重做、撤销后新增卡片保护、重启保留板颜色与组内顺序。")
  }
}
