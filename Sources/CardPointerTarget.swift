import AppKit
import SwiftUI

struct CardPointerTarget: NSViewRepresentable {
  let shelf: Shelf
  let clip: Clip
  let titleBounds: CGRect
  func makeNSView(context: Context) -> CardPointerView { CardPointerView() }
  func updateNSView(_ view: CardPointerView, context: Context) {
    view.shelf = shelf
    view.clip = clip
    view.titleBounds = titleBounds
  }
}

final class CardPointerView: NSView, NSDraggingSource {
  weak var shelf: Shelf?
  var clip: Clip?
  var titleBounds = CGRect.zero
  private var downAt: NSPoint?
  private var collapseOnClick = false
  private var renameOnClick = false
  private(set) var draggingIDs: [UUID] = []

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.init(dragID)])
  }
  required init?(coder: NSCoder) { fatalError("CardPointerView is created programmatically") }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    if let clip, shelf?.editingName == .clip(clip.id),
      titleBounds.contains(convert(point, from: superview)) { return nil }
    return super.hitTest(point)
  }

  override func rightMouseDown(with event: NSEvent) {
    if let clip { shelf?.showCardMenu(clip, event: event, in: self) }
  }
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
    guard let shelf, let clip else { return }
    if shelf.editingName != nil {
      shelf.finishName()
      window?.makeFirstResponder(nil)
    }
    downAt = event.locationInWindow
    shelf.focusResults()
    let extend = event.modifierFlags.contains(.shift), toggle = event.modifierFlags.contains(.command)
    collapseOnClick = !extend && !toggle && shelf.ids.contains(clip.id)
    renameOnClick = shelf.ids == [clip.id] && event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
      && titleBounds.contains(convert(event.locationInWindow, from: nil))
    if !collapseOnClick { shelf.select(clip.id, extend: extend, toggle: toggle) }
  }
  override func mouseUp(with event: NSEvent) {
    guard downAt != nil, let shelf, let clip else { return }
    downAt = nil
    if event.clickCount == 2 { shelf.doubleClick(clip, modifiers: event.modifierFlags) }
    else if renameOnClick && titleBounds.contains(convert(event.locationInWindow, from: nil)) { shelf.rename() }
    else if collapseOnClick { shelf.select(clip.id) }
  }
  override func mouseDragged(with event: NSEvent) {
    guard let downAt, let shelf, let clip,
      hypot(event.locationInWindow.x - downAt.x, event.locationInWindow.y - downAt.y) >= 3 else { return }
    self.downAt = nil
    let rows = shelf.ids.contains(clip.id) ? shelf.selected : [clip]
    let plain = UserDefaults.standard.bool(forKey: "plain") ||
      event.modifierFlags.contains(PasteModifierSetting.plain.flag)
    guard var objects = shelf.library.transferItems(rows, plain: plain), !objects.isEmpty else { return }
    draggingIDs = rows.map(\.id)
    let marker = NSPasteboard.PasteboardType(dragID)
    objects[0].setString(draggingIDs.map(\.uuidString).joined(separator: "\n"), forType: marker)
    if objects.count == 1 && rows.count > 1 {
      for row in rows.dropFirst() {
        let markerOnly = NSPasteboardItem()
        markerOnly.setString(row.id.uuidString, forType: marker)
        objects.append(markerOnly)
      }
    }
    let image = cardImage()
    let items = objects.map { object in
      let item = NSDraggingItem(pasteboardWriter: object)
      item.setDraggingFrame(bounds, contents: image)
      return item
    }
    let session = beginDraggingSession(with: items, event: event, source: self)
    session.draggingFormation = .pile
  }

  private func cardImage() -> NSImage {
    if let content = window?.contentView {
      let rect = convert(bounds, to: content)
      if let bitmap = content.bitmapImageRepForCachingDisplay(in: rect) {
        content.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        return image
      }
    }
    return NSWorkspace.shared.icon(for: .data)
  }
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    context == .withinApplication ? [.copy, .move] : .copy
  }
  func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
    draggingIDs = []
    guard !operation.isEmpty, let shelf, !shelf.panel.frame.contains(point),
      !(shelf.stackPanel?.isVisible == true && shelf.stackPanel?.frame.contains(point) == true) else { return }
    shelf.hide()
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let source = sender.draggingSource as? CardPointerView, let clip, let shelf,
      source.shelf === shelf, !shelf.searchOpen, let board = shelf.board,
      clip.board == board, !source.draggingIDs.contains(clip.id) else { return [] }
    return .move
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard draggingEntered(sender) == .move, let source = sender.draggingSource as? CardPointerView,
      let shelf, let clip, let board = shelf.board else { return false }
    let after = convert(sender.draggingLocation, from: nil).x >= bounds.midX
    shelf.library.moveCards(source.draggingIDs, in: board, relativeTo: clip.id, after: after)
    return true
  }
}
