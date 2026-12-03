import AppKit
import Carbon.HIToolbox
import SwiftUI

struct Shortcut: Codable, Equatable {
  let code: UInt32
  let flags: UInt32
  let label: String
  static let defaults: [Int: Shortcut] = [
    1: Shortcut(code: UInt32(kVK_ANSI_Q), flags: UInt32(controlKey), label: "⌃Q"),
    2: Shortcut(code: UInt32(kVK_ANSI_C), flags: UInt32(cmdKey | shiftKey), label: "⇧⌘C"),
    3: Shortcut(code: UInt32(kVK_RightArrow), flags: UInt32(cmdKey), label: "⌘→"),
    4: Shortcut(code: UInt32(kVK_LeftArrow), flags: UInt32(cmdKey), label: "⌘←"),
  ]
  static func load(_ id: Int) -> Shortcut? {
    let name = "shortcut.\(id)"
    guard let data = UserDefaults.standard.data(forKey: name) else { return defaults[id] }
    do { return try JSONDecoder().decode(Shortcut?.self, from: data) }
    catch { return defaults[id] }
  }

  static func save(_ shortcut: Shortcut?, for id: Int) {
    if let data = try? JSONEncoder().encode(shortcut) {
      UserDefaults.standard.set(data, forKey: "shortcut.\(id)")
    }
  }
  static func flags(for event: NSEvent) -> UInt32 {
    var value = 0
    if event.modifierFlags.contains(.control) { value |= controlKey }
    if event.modifierFlags.contains(.option) { value |= optionKey }
    if event.modifierFlags.contains(.shift) { value |= shiftKey }
    if event.modifierFlags.contains(.command) { value |= cmdKey }
    return UInt32(value)
  }
  func matches(_ event: NSEvent) -> Bool {
    code == event.keyCode && flags == Self.flags(for: event)
  }
  init(code: UInt32, flags: UInt32, label: String) {
    self.code = code
    self.flags = flags
    self.label = label
  }
  init?(_ e: NSEvent) {
    code = UInt32(e.keyCode)
    flags = Self.flags(for: e)
    guard flags != 0 else { return nil }
    let symbol =
      [123: "←", 124: "→", 125: "↓", 126: "↑", 49: "空格", 36: "↩", 48: "⇥"][Int(e.keyCode)] ?? e
      .charactersIgnoringModifiers?.uppercased() ?? ""
    guard !symbol.isEmpty else { return nil }
    let signs = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
    let value = flags
    label = signs.filter { value & UInt32($0.0) != 0 }.map(\.1).joined() + symbol
  }
}

enum PasteModifierSetting: String {
  case quick = "quickModifier", plain = "plainModifier"

  var choices: [(symbol: String, name: String)] {
    let common = [("⌃", "Control"), ("⌥", "Option")]
    return [("⌘", "Command")] + (self == .plain ? [("⇧", "Shift")] : []) + common
  }
  var selected: (symbol: String, name: String) {
    let saved = UserDefaults.standard.string(forKey: rawValue)
    return choices.first { $0.symbol == saved } ?? (self == .quick ? ("⌘", "Command") : ("⇧", "Shift"))
  }
  var flag: NSEvent.ModifierFlags {
    switch selected.symbol {
    case "⌥": return .option
    case "⌃": return .control
    case "⇧": return .shift
    default: return .command
    }
  }
}

private struct ModifierPopup: NSViewRepresentable {
  let setting: PasteModifierSetting
  let title: String
  let shelf: Shelf

  final class Coordinator: NSObject {
    let control: ModifierPopup
    init(_ control: ModifierPopup) { self.control = control }
    @objc func choose(_ sender: NSPopUpButton) {
      guard let symbol = sender.selectedItem?.representedObject as? String else { return }
      UserDefaults.standard.set(symbol, forKey: control.setting.rawValue)
      control.shelf.objectWillChange.send()
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSPopUpButton {
    let button = NSPopUpButton(frame: .zero, pullsDown: false)
    button.isTransparent = true
    for choice in setting.choices {
      button.addItem(withTitle: choice.symbol + " " + choice.name)
      button.lastItem?.representedObject = choice.symbol
    }
    button.setAccessibilityLabel(title)
    button.target = context.coordinator
    button.action = #selector(Coordinator.choose(_:))
    return button
  }
  func updateNSView(_ button: NSPopUpButton, context: Context) {
    button.selectItem(withTitle: setting.selected.symbol + " " + setting.selected.name)
  }
}

extension SettingsView {
  var shortcuts: some View {
    VStack(alignment: .trailing, spacing: 20) {
      group {
        recorder(1, "启动 Paste")
        Divider().frame(height: 0.5)
        recorder(2, "启动 Paste Stack")
      }
      group {
        recorder(3, "显示下一个 Pinboard")
        Divider().frame(height: 0.5)
        recorder(4, "显示上一个 Pinboard")
      }
      group {
        modifierRow("快速粘贴", setting: .quick)
        Divider().frame(height: 0.5)
        modifierRow("纯文本模式", setting: .plain)
      }
      Button("将快捷方式重置为默认…") { confirmShortcutReset = true }
    }
    .onDisappear { s.cancelRecorder() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
      if let window = note.object as? NSWindow, window === s.settingsWindow { s.cancelRecorder() }
    }
    .alert("您确定要将所有快捷方式重置为默认值吗？", isPresented: $confirmShortcutReset) {
      Button("取消", role: .cancel) {}
      Button("重置") { s.resetShortcuts() }
    }
  }

  private func recorder(_ id: Int, _ title: String) -> some View {
    let key = Shortcut.load(id)
    let listening = s.recordingShortcut == id
    return HStack {
      Text(title)
      Spacer()
      ZStack(alignment: .trailing) {
        Button {
          if listening { s.cancelRecorder() } else { s.recordShortcut(id) }
        } label: {
          Text(listening ? "按下快捷键" : key?.label ?? "录制快捷键")
            .padding(.trailing, key != nil && !listening ? 8 : 0)
            .frame(width: 120, height: 24).contentShape(Rectangle())
        }.help(listening ? "取消" : "录制快捷键")
        if !listening && key != nil {
          Button { s.clearShortcut(id) } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
              .frame(width: 24, height: 24).contentShape(Rectangle())
          }.accessibilityLabel("删除" + title + "快捷键").help("删除")
        }
      }.buttonStyle(.plain)
        .background(Color(nsColor: .controlColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.13), lineWidth: 1).allowsHitTesting(false) }
    }.frame(height: 36)
  }

  private func modifierRow(_ title: String, setting: PasteModifierSetting) -> some View {
    HStack(spacing: 4) {
      Text(title)
      Spacer()
      HStack(spacing: 4) {
        Text(setting.selected.symbol + " " + setting.selected.name)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
          .frame(width: 16, height: 16).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
      }
      .accessibilityHidden(true)
      .overlay { ModifierPopup(setting: setting, title: title, shelf: s) }
      if setting == .quick { Text("+ 1...9") }
    }.frame(height: 36)
  }
}

extension Shelf {
  private func unregisterGlobalKeys() {
    for ref in refKeys { UnregisterEventHotKey(ref) }
    refKeys = []
  }
  func refreshGlobalKeys() {
    unregisterGlobalKeys()
    for id in [1, 2] {
      guard let key = Shortcut.load(id) else { continue }
      var ref: EventHotKeyRef?
      let code = RegisterEventHotKey(
        key.code, key.flags, EventHotKeyID(signature: Shelf.hotkeySignature, id: UInt32(id)),
        GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
      if let ref { refKeys.append(ref) }
      if code != noErr { library.message = "快捷键 \(key.label) 已被占用，可从菜单栏打开。" }
    }
  }
  func cancelRecorder() {
    if let r = shortcutRecorder {
      NSEvent.removeMonitor(r)
      shortcutRecorder = nil
    }
    if recordingShortcut != nil {
      recordingShortcut = nil
      refreshGlobalKeys()
    }
  }
  func clearShortcut(_ id: Int) {
    Shortcut.save(nil, for: id)
    cancelRecorder()
    refreshGlobalKeys()
    objectWillChange.send()
  }
  func recordShortcut(_ id: Int) {
    cancelRecorder()
    unregisterGlobalKeys()
    recordingShortcut = id
    shortcutRecorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self else { return e }
      if e.keyCode == 53 {
        self.cancelRecorder()
        return nil
      }
      guard let key = Shortcut(e) else {
        NSSound.beep()
        return nil
      }
      guard ![1, 2, 3, 4].filter({ $0 != id }).contains(where: { Shortcut.load($0)?.matches(e) == true })
      else {
        NSSound.beep()
        return nil
      }
      let previous = Shortcut.load(id)
      if id <= 2 {
        var probe: EventHotKeyRef?
        let code = RegisterEventHotKey(
          key.code, key.flags, EventHotKeyID(signature: Shelf.hotkeySignature, id: 99),
          GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &probe)
        if let probe { UnregisterEventHotKey(probe) }
        if code != noErr {
          self.library.message = "快捷键已被其他应用占用" + (previous.map { "，继续使用 " + $0.label } ?? "。")
          self.cancelRecorder()
          return nil
        }
      }
      Shortcut.save(key, for: id)
      self.cancelRecorder()
      return nil
    }
  }
  func resetShortcuts() {
    cancelRecorder()
    for key in [
      "quickModifier", "plainModifier", "shortcut.1", "shortcut.2", "shortcut.3", "shortcut.4",
    ] { UserDefaults.standard.removeObject(forKey: key) }
    refreshGlobalKeys()
    objectWillChange.send()
  }
}

extension Shortcut {
  var menuKey: String {
    let special = [123: String(UnicodeScalar(NSLeftArrowFunctionKey)!), 124: String(UnicodeScalar(NSRightArrowFunctionKey)!),
                   125: String(UnicodeScalar(NSDownArrowFunctionKey)!), 126: String(UnicodeScalar(NSUpArrowFunctionKey)!),
                   49: " ", 36: "\r", 48: "\t"]
    return special[Int(code)] ?? label.trimmingCharacters(in: CharacterSet(charactersIn: "⌃⌥⇧⌘")).lowercased()
  }
  var menuModifiers: NSEvent.ModifierFlags {
    var modifiers: NSEvent.ModifierFlags = []
    for (flag, modifier) in [(cmdKey, NSEvent.ModifierFlags.command), (shiftKey, .shift), (optionKey, .option), (controlKey, .control)]
      where flags & UInt32(flag) != 0 { modifiers.insert(modifier) }
    return modifiers
  }
}
