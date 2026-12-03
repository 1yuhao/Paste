import AppKit
import SwiftUI

struct BoardMenuTarget: NSViewRepresentable {
  let shelf: Shelf
  let board: Board
  func makeNSView(context: Context) -> BoardContextView { BoardContextView() }
  func updateNSView(_ view: BoardContextView, context: Context) {
    view.shelf = shelf
    view.board = board
  }
}

final class BoardContextView: NSView {
  weak var shelf: Shelf?
  var board: Board?

  // Let the underlying tab handle ordinary clicks and drag and drop.
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let event = NSApp.currentEvent, event.type == .rightMouseDown ||
      (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
    return super.hitTest(point)
  }
  override func rightMouseDown(with event: NSEvent) {
    if let board { shelf?.showBoardMenu(board, event: event, in: self) }
  }
  override func mouseDown(with event: NSEvent) { rightMouseDown(with: event) }
}

extension Shelf {
  func showBoardMenu(_ board: Board, event: NSEvent? = nil, in view: NSView? = nil) {
    let menu = NSMenu()
    menu.addItem(MenuAction("重命名") { self.beginBoardName(board) })
    let containsCards = library.archive.entries.contains { $0.board == board.id }
    menu.addItem(MenuAction(containsCards ? "删除…" : "删除") { self.requestBoardDeletion(board) })
    menu.addItem(.separator())
    let colors = NSMenuItem()
    colors.view = BoardPalette(selected: board.color) { index in
      self.library.update { archive in
        if let position = archive.boards.firstIndex(where: { $0.id == board.id }) {
          archive.boards[position].color = index
        }
      }
    }
    menu.addItem(colors)
    if let event, let view { NSMenu.popUpContextMenu(menu, with: event, for: view) }
    else { menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
  }

  private func requestBoardDeletion(_ board: Board) {
    if library.archive.entries.contains(where: { $0.board == board.id }) {
      showingModal = true
      defer { showingModal = false }
      let alert = NSAlert()
      alert.messageText = "删除“\(board.name)”？"
      alert.informativeText = "删除 Pinboard 及其所有内容将无法恢复。"
      alert.addButton(withTitle: "删除").hasDestructiveAction = true
      alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    library.deleteBoard(board.id)
  }
}

private final class BoardPalette: NSView {
  private let choose: (Int) -> Void

  init(selected: Int, choose: @escaping (Int) -> Void) {
    self.choose = choose
    let names = ["红", "橙", "黄", "绿", "蓝", "紫", "粉", "灰"]
    super.init(frame: NSRect(x: 0, y: 0, width: 210, height: 28))
    for (index, name) in names.enumerated() {
      let image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { bounds in
        if index == selected {
          NSColor.white.withAlphaComponent(0.8).setFill()
          NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        }
        NSColor(boardColors[index]).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).fill()
        return true
      }
      let button = NSButton(image: image, target: self, action: #selector(selectColor(_:)))
      button.frame = NSRect(x: 9 + 24 * index, y: 2, width: 24, height: 24)
      button.tag = index
      button.isBordered = false
      button.toolTip = name
      button.setAccessibilityLabel(name)
      button.setAccessibilityValue(index == selected ? 1 : 0)
      addSubview(button)
    }
  }
  required init?(coder: NSCoder) { fatalError("BoardPalette is created programmatically") }
  @objc private func selectColor(_ sender: NSButton) {
    enclosingMenuItem?.menu?.cancelTracking()
    choose(sender.tag)
  }
}
