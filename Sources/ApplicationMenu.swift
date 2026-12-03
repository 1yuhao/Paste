import AppKit
import SwiftUI

extension Shelf {
  private func command(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.target = self
    return item
  }
  private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = menu
    return item
  }
  func pauseMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(command(library.paused ? "恢复" : "暂停", #selector(pause), key: "t"))
    menu.addItem(.separator())
    for minutes in [15, 30, 60, 180, 480] {
      let duration = minutes < 60 ? "\(minutes)分钟" : "\(minutes / 60)小时"
      let item = command("暂停 " + duration, #selector(pauseFor(_:)))
      item.tag = minutes
      menu.addItem(item)
    }
    return menu
  }
  func applicationMenu(includeShow: Bool = false) -> NSMenu {
    let menu = NSMenu(title: "Paste")
    if includeShow {
      menu.addItem(command("显示剪贴板", #selector(openShelf)))
      menu.addItem(.separator())
    }
    menu.addItem(command("关于 Paste", #selector(openAbout)))
    menu.addItem(.separator())
    menu.addItem(command("新文本项", #selector(newTextItem), key: "n"))
    menu.addItem(command("设置…", #selector(openSettings), key: ","))
    let help = NSMenu()
    help.addItem(command("入门指南", #selector(openGuide)))
    help.addItem(command("键盘快捷键", #selector(openShortcutHelp)))
    help.addItem(command("帮助中心", #selector(openHelpCenter)))
    menu.addItem(submenu("帮助", help))
    menu.addItem(.separator())
    menu.addItem(submenu("暂停 Paste", pauseMenu()))
    menu.addItem(.separator())
    menu.addItem(command("退出 Paste", #selector(quit), key: "q"))
    return menu
  }
  func updatePausePresentation(deadline: Date?) {
    status?.button?.appearsDisabled = deadline != nil
    status?.button?.toolTip = deadline == nil ? "Paste" : "Paste 已暂停"
    if let menu = NSApp.mainMenu?.items.first?.submenu?.item(withTitle: "暂停 Paste")?.submenu {
      menu.items.first?.title = deadline == nil ? "暂停" : "恢复"
    }
  }
  @objc private func pauseFor(_ sender: NSMenuItem) {
    library.pause(until: Date().addingTimeInterval(TimeInterval(sender.tag * 60)))
  }
  @objc private func openAbout() {
    if panel.isPresented { hide() }
    NSApp.activate(ignoringOtherApps: true)
    var options: [NSApplication.AboutPanelOptionKey: Any] = [.applicationName: "Paste"]
    if let icon = NSImage(named: "Paste") { options[.applicationIcon] = icon }
    NSApp.orderFrontStandardAboutPanel(options: options)
  }
  @objc private func newTextItem() {
    if !panel.isPresented { show() }
    guard welcomeWindow == nil else { return }
    edit(nil)
  }
  @objc private func openGuide() {
    if panel.isPresented { hide() }
    presentWelcome(onFinish: {})
  }
  @objc private func openShortcutHelp() {
    settingsSection = "键盘快捷键"
    settings()
  }
  @objc private func openHelpCenter() { showHelp() }
  @objc private func quit() { NSApp.terminate(nil) }
}

struct ShelfMenuButton: NSViewRepresentable {
  let shelf: Shelf
  let pauseOnly: Bool
  func makeCoordinator() -> Coordinator { Coordinator(shelf: shelf, pauseOnly: pauseOnly) }
  func makeNSView(context: Context) -> NSButton {
    let name = pauseOnly ? "记录已暂停" : "更多"
    let image = NSImage(systemSymbolName: pauseOnly ? "pause.circle" : "ellipsis", accessibilityDescription: name)!
    let config = NSImage.SymbolConfiguration(pointSize: pauseOnly ? 17 : 16, weight: .medium)
    let button = NSButton(image: image.withSymbolConfiguration(config) ?? image,
                          target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
    button.isBordered = false
    button.refusesFirstResponder = true
    button.toolTip = name
    button.setAccessibilityLabel(name)
    button.sendAction(on: .leftMouseDown)
    return button
  }
  func updateNSView(_ button: NSButton, context: Context) {}
  final class Coordinator: NSObject {
    let shelf: Shelf
    let pauseOnly: Bool
    init(shelf: Shelf, pauseOnly: Bool) { self.shelf = shelf; self.pauseOnly = pauseOnly }
    @objc func openMenu(_ sender: NSButton) {
      let menu = pauseOnly ? shelf.pauseMenu() : shelf.applicationMenu()
      let x = pauseOnly ? sender.bounds.minX - 2 : sender.bounds.maxX - menu.size.width
      let gap: CGFloat = pauseOnly ? 8 : 2
      let position = NSPoint(x: x, y: sender.isFlipped ? sender.bounds.maxY + gap : sender.bounds.minY - gap)
      menu.popUp(positioning: nil, at: position, in: sender)
    }
  }
}
