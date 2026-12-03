import AppKit
import SwiftUI

@main enum SearchNavigationChecks {
  static func findScrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView, scroll.bounds.height > 100 { return scroll }
    return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
  }

  static func main() throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root, pasteboard: pb)
    let shelf = Shelf(library)
    let board = library.archive.boards[0]
    func add(_ text: String, board: UUID? = nil) -> Clip {
      library.add([[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                  appID: "fixture", name: "Fixture", board: board)!
    }
    let target = add("Oldest entry")
    let boardOnly = add("Pin only", board: board.id)
    library.pin([target.id], to: board.id)
    for index in 1...34 { _ = add("Sample \(index)") }
    let parent = NSRect(x: 0, y: 0, width: 900, height: 332)
    shelf.panel = ShelfPanel(contentRect: parent, styleMask: .borderless, backing: .buffered, defer: false)
    let view = NSHostingView(rootView: ShelfView(s: shelf, library: library))
    shelf.panel.contentView = view
    func layout() {
      view.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.16))
      view.layoutSubtreeIfNeeded()
    }
    func key(_ code: UInt16, _ chars: String, command: Bool = false) {
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
        timestamp: 0, windowNumber: shelf.panel.windowNumber, context: nil, characters: chars,
        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
      precondition(shelf.handle(event))
    }

    shelf.selectFirst()
    layout()
    shelf.beginSearch(target.text)
    layout()
    key(36, "\r")
    precondition(shelf.cursor == target.id && !shelf.inputFocused)
    let searchField = shelf.searchField!
    precondition(shelf.panel.makeFirstResponder(searchField) && shelf.inputFocused)
    let editor = searchField.currentEditor() as! NSTextView
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    let left = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: shelf.panel.windowNumber, context: nil, characters: "\u{f702}",
      charactersIgnoringModifiers: "\u{f702}", isARepeat: false, keyCode: 123)!
    precondition(!shelf.handle(left))
    editor.interpretKeyEvents([left])
    precondition(editor.selectedRange().location == 2 && shelf.cursor == target.id)
    key(48, "\t")
    precondition(searchField.currentEditor() == nil && !shelf.inputFocused)
    key(5, "g", command: true)
    layout()
    let historyScroll = findScrollView(in: view)!
    precondition(!shelf.searchOpen && shelf.board == nil && shelf.cursor == target.id)
    precondition(historyScroll.documentVisibleRect.maxX >= historyScroll.documentView!.bounds.maxX - 30)
    key(5, "g", command: true)
    precondition(shelf.board == board.id && shelf.cursor == target.id)
    key(5, "g", command: true)
    precondition(shelf.board == nil && shelf.cursor == target.id)
    shelf.beginSearch(boardOnly.text)
    layout()
    key(36, "\r")
    key(5, "g", command: true)
    precondition(shelf.board == board.id && shelf.cursor == boardOnly.id)
    precondition(shelf.revealDestinations(for: boardOnly).isEmpty)

    library.renameCard(target.id, to: "Juniper")
    library.renameCard(boardOnly.id, to: "Juniper")
    shelf.beginSearch("Juniper")
    layout()
    key(36, "\r")
    key(0, "a", command: true)
    key(5, "g", command: true)
    precondition(shelf.searchOpen && shelf.ids == [target.id, boardOnly.id])
    library.renameCard(boardOnly.id, to: "Revised")
    layout()
    precondition(shelf.ids == [target.id] && shelf.cursor == target.id)
    shelf.rename()
    shelf.nameDraft = "Updated"
    shelf.finishName()
    // A key can arrive before SwiftUI presents the empty result list.
    key(51, "\u{7f}")
    layout()
    precondition(shelf.results.isEmpty && shelf.ids.isEmpty && shelf.cursor == nil)
    precondition(library.archive.entries.contains { $0.id == target.id })
    library.cardUndo.undo()
    layout()
    precondition(shelf.ids == [target.id] && shelf.cursor == target.id)
    key(53, "\u{1b}")
    precondition(shelf.searchOpen && shelf.query.isEmpty && shelf.inputFocused)
    key(53, "\u{1b}")
    precondition(!shelf.searchOpen && shelf.board == board.id)
    shelf.beginSearch("Sample")
    let sampleIDs = shelf.results.map(\.id)
    precondition(sampleIDs.count == 34)
    let threeDaysAgo = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
    library.update { archive in
      for i in archive.entries.indices { archive.entries[i].time = threeDaysAgo }
    }
    shelf.searchTokens = [.date(.yesterday), .kind(.text)]
    precondition(shelf.results.isEmpty)
    shelf.searchTokens = [.date(.lastMonth), .kind(.text)]
    precondition(shelf.results.map(\.id) == sampleIDs)
    shelf.searchTokens = [.board(board.id, board.name)]
    precondition(shelf.results.isEmpty)
    library.pin([sampleIDs[0]], to: board.id)
    precondition(shelf.results.map(\.id) == [sampleIDs[0]])
    print("通过：搜索选区、零匹配删除保护、撤销后恢复选区、Esc 返回原板、多选与跨列表定位，以及水平滚动位置。")
  }
}
