import Cocoa

UserDefaults.standard.register(defaults: [
  "sounds": false, "ignoreSecrets": true, "ignoreTransient": true, "showDuringSharing": true,
])
if CommandLine.arguments.contains("--mcp") {
  let args = CommandLine.arguments
  let key = args.firstIndex(of: "--credential").flatMap {
    $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil
  }
  MCP.run(credential: key)
  exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let demo = CommandLine.arguments.contains("--sample")
let root: URL
if demo {
  root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "Shelf-Sample-" + UUID().uuidString)
} else {
  root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("ClipboardShelf", isDirectory: true)
}
do {
  let existingLibrary = FileManager.default.fileExists(atPath: root.appendingPathComponent("library.lock").path)
  let library = try Library(root: root)
  let shelf = Shelf(library)
  if demo {
    for text in ["每次复制的内容都可以按顺序找回。", "https://www.apple.com/mac/", "#1677FF", "周三评审，请带上最新一版的设计稿。"] {
      library.add(
        [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
        appID: "com.apple.TextEdit", name: "文本编辑")
    }
  }
  app.delegate = shelf
  shelf.launch()
  let defaults = UserDefaults.standard
  let welcomeKey = "welcomePending"
  if !demo && !existingLibrary { defaults.set(true, forKey: welcomeKey) }
  let welcome = demo ? CommandLine.arguments.contains("--welcome") : defaults.bool(forKey: welcomeKey)
  if welcome {
    DispatchQueue.main.async {
      shelf.presentWelcome {
        if !demo { defaults.removeObject(forKey: welcomeKey) }
      }
    }
  } else if demo {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { shelf.show() }
  }
  withExtendedLifetime(shelf) { app.run() }
} catch {
  let a = NSAlert(error: error)
  a.messageText = "无法打开本地剪贴板历史"
  a.runModal()
}
