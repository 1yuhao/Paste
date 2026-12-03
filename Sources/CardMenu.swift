import AppKit
import SwiftUI

final class MenuAction: NSMenuItem {
  private let performAction: () -> Void
  init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, action: @escaping () -> Void) {
    performAction = action
    super.init(title: title, action: #selector(run), keyEquivalent: key)
    keyEquivalentModifierMask = modifiers
    target = self
  }
  required init(coder: NSCoder) { fatalError("MenuAction is created programmatically") }
  @objc private func run() { performAction() }
}

extension Shelf {
  func showCardMenu(_ item: Clip, event: NSEvent? = nil, in view: NSView? = nil) {
    if !ids.contains(item.id) { select(item.id) }
    let rows = selected
    guard !rows.isEmpty else { return }
    let rowIDs = Set(rows.map(\.id))
    let menu = NSMenu()
    let destinations = rows.count == 1 ? revealDestinations(for: item) : []
    if !destinations.isEmpty {
      for (index, destination) in destinations.enumerated() {
        menu.addItem(MenuAction("在 " + destination.name + " 中显示", key: index == 0 ? "g" : "") {
          self.reveal(item, in: destination.id)
        })
      }
      menu.addItem(.separator())
    }
    if rows.count == 1 && [.file, .link].contains(item.kind) {
      var title = "打开"
      if item.kind == .file, let path = item.filePaths.first,
         let app = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: path)) {
        title = "使用 " + FileManager.default.displayName(atPath: app.path) + " 打开"
      }
      menu.addItem(MenuAction(title, key: "o") { self.openItem(item) })
      if item.kind == .file {
        menu.addItem(MenuAction("在 Finder 中显示") {
          self.revealFiles(item)
        })
      }
      menu.addItem(.separator())
    }
    menu.addItem(MenuAction("粘贴到 " + (target?.localizedName ?? "当前应用"), key: "\r", modifiers: []) { self.paste(rows) })
    menu.addItem(MenuAction("以纯文本粘贴", key: "\r", modifiers: PasteModifierSetting.plain.flag) { self.paste(rows, plain: true) })
    menu.addItem(MenuAction("复制", key: "c") { self.paste(rows, copyOnly: true) })
    let stackKey = Shortcut.load(2)
    menu.addItem(MenuAction(stackPanel?.isVisible == true ? "添加到 Stack" : "创建 Stack",
                            key: stackKey?.menuKey ?? "", modifiers: stackKey?.menuModifiers ?? []) { self.startStack() })
    menu.addItem(.separator())
    if rows.count == 1 {
      if [.text, .link, .color, .image].contains(item.kind) {
        menu.addItem(MenuAction("编辑", key: "e") { self.edit(item) })
      }
      menu.addItem(MenuAction("重命名", key: "r") { self.rename() })
    }
    menu.addItem(MenuAction("删除", key: "\u{8}", modifiers: []) { self.deleteSelection(rowIDs) })
    if rows.count == 1, item.kind == .image && !item.recognized.isEmpty {
      menu.addItem(MenuAction("拷贝图中文字") { self.library.copyText(item.recognized); self.hide() })
    }
    menu.addItem(.separator())
    let pin = NSMenuItem(title: "固定", action: nil, keyEquivalent: "")
    let boards = NSMenu()
    for board in library.archive.boards {
      let action = MenuAction(board.name) { self.library.pin(rows.map(\.id), to: board.id) }
      action.state = rows.allSatisfy { $0.board == board.id } ? .on : .off
      boards.addItem(action)
    }
    if !boards.items.isEmpty { boards.addItem(.separator()) }
    boards.addItem(MenuAction("创建 Pinboard…") { self.newBoard(pinning: rows.map(\.id)) })
    pin.submenu = boards
    menu.addItem(pin)
    if rows.contains(where: { $0.board != nil }) {
      menu.addItem(MenuAction("取消固定") { self.library.pin(rows.map(\.id), to: nil) })
    }
    menu.addItem(.separator())
    menu.addItem(MenuAction("预览", key: " ", modifiers: []) { self.preview() })
    let shareItem = NSMenuItem(title: "分享", action: nil, keyEquivalent: "")
    let shareMenu = NSMenu()
    let objects = library.shareObjects(rows)
    for service in NSSharingService.sharingServices(forItems: objects) {
      let action = MenuAction(service.title) { service.perform(withItems: objects) }
      action.image = service.image
      shareMenu.addItem(action)
    }
    shareItem.submenu = shareMenu
    menu.addItem(shareItem)
    menu.allowsContextMenuPlugIns = false
    if #available(macOS 15.2, *) { menu.automaticallyInsertsWritingToolsItems = false }
    let window = view?.window ?? panel
    var point = event.flatMap { window?.convertPoint(toScreen: $0.locationInWindow) } ?? NSEvent.mouseLocation
    if let screen = window?.screen {
      point.y = min(screen.visibleFrame.maxY - 4, max(point.y, screen.frame.minY + menu.size.height + 4))
    }
    if let event, let view, let window {
      // AppKit can shorten a contextual menu to the space below the pointer at the Dock edge.
      let anchor = NSEvent.mouseEvent(with: event.type, location: window.convertPoint(fromScreen: point),
        modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: window.windowNumber,
        context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure)
      NSMenu.popUpContextMenu(menu, with: anchor ?? event, for: view)
    } else {
      menu.popUp(positioning: nil, at: point, in: nil)
    }
  }
}
