import AppKit
import SwiftUI

@main enum NameChecks {
  static func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, of: type) }
  }
  static func click(_ card: CardPointerView, title: Bool) {
    let area = title ? card.titleBounds : card.bounds
    let point = card.convert(CGPoint(x: area.midX, y: area.midY), to: nil)
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: card.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    card.mouseDown(with: event(.leftMouseDown))
    card.mouseUp(with: event(.leftMouseUp))
  }
  static func main() throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root, pasteboard: pb)
    func add(_ text: String) -> Clip {
      library.add([[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]], appID: "fixture", name: "Fixture")!
    }
    let text = add("Sample"), color = add("#38A874")
    let shelf = Shelf(library)
    for height in [332, 268] {
      shelf.panelHeight = CGFloat(height)
      let rect = NSRect(x: 0, y: 0, width: 900, height: height)
      shelf.panel = ShelfPanel(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
      let view = NSHostingView(rootView: ShelfView(s: shelf, library: library))
      view.frame = rect
      shelf.panel.contentView = view
      func layout() {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        view.layoutSubtreeIfNeeded()
      }
      func pointer(_ id: UUID) -> CardPointerView {
        descendants(view, of: CardPointerView.self).first { $0.clip?.id == id }!
      }
      shelf.select(text.id)
      layout()
      precondition(pointer(color.id).titleBounds.width > 0)
      click(pointer(color.id), title: true)
      precondition(shelf.ids == [color.id] && shelf.editingName == nil)
      click(pointer(color.id), title: true)
      layout()
      precondition(shelf.editingName == .clip(color.id))
      let field = descendants(view, of: NSTextField.self).first { $0.isEditable && $0.stringValue == color.label }!
      precondition(field.font?.pointSize == (height == 332 ? 15 : 13))
      let draft = "Juniper42798"
      shelf.nameDraft = draft
      layout()
      let active = pointer(color.id)
      precondition(abs(active.titleBounds.width - (height == 332 ? 105 : 95)) <= 1)
      let titlePoint = NSPoint(x: active.titleBounds.midX, y: active.titleBounds.midY)
      precondition(active.hitTest(active.convert(titlePoint, to: active.superview)) == nil)
      click(pointer(text.id), title: false)
      precondition(shelf.editingName == nil && library.archive.entries.first { $0.id == color.id }?.title == draft)
      library.cardUndo.undo()
      precondition(library.archive.entries.first { $0.id == color.id }?.title == "")
      shelf.select(color.id)
      shelf.rename()
      shelf.nameDraft = String(repeating: "Juniper", count: 10)
      layout()
      let width = pointer(color.id).titleBounds.width
      precondition(shelf.editingName == .clip(color.id) && abs(width - (height == 332 ? 160 : 128)) <= 1)
      let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: shelf.panel.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
      precondition(shelf.handle(escape) && shelf.editingName == nil && shelf.ids == [color.id])
      precondition(library.archive.entries.first { $0.id == color.id }?.title == "")
      shelf.panel.contentView = nil
    }
    print("通过：普通和紧凑卡片的标题点击、输入框字体与宽度、编辑时命中范围、切换卡片提交、撤销和 Esc 放弃草稿。")
  }
}
