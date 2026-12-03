import AppKit

@main enum ImageSearchChecks {
  static func png(_ line: String) -> Data {
    let image = NSImage(size: NSSize(width: 640, height: 240), flipped: false) { bounds in
      NSColor.white.setFill()
      bounds.fill()
      (line as NSString).draw(at: NSPoint(x: 35, y: 100), withAttributes: [
        .font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black,
      ])
      return true
    }
    return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
  }

  static func waitForIndex(_ library: Library) {
    let deadline = Date().addingTimeInterval(90)
    while library.archive.entries.contains(where: { $0.imageTextIndexed != true }), Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    precondition(library.archive.entries.allSatisfy { $0.imageTextIndexed == true })
  }

  static func main() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let pb = NSPasteboard.withUniqueName()
    defer {
      pb.releaseGlobally()
      try? FileManager.default.removeItem(at: directory)
    }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = png("Cobalt Lantern")
    let blank = png("")
    let legacy = Clip(appID: "fixture", appName: "测试", kind: .image, text: "")
    let empty = Clip(appID: "fixture", appName: "测试", kind: .image, text: "")
    let archive = Archive(entries: [legacy, empty])
    try JSONEncoder().encode(archive).write(to: directory.appendingPathComponent("index.json"))
    for (row, image) in [(legacy, data), (empty, blank)] {
      let encoded = try PropertyListEncoder().encode([[NSPasteboard.PasteboardType.png.rawValue: image]])
      try encoded.write(to: directory.appendingPathComponent(row.id.uuidString + ".plist"))
    }
    do {
      let library = try Library(root: directory, pasteboard: pb)
      library.start()
      waitForIndex(library)
      let results = SearchFilter.results(in: library.archive.entries, query: "lantern", filters: [.kind(.image)])
      precondition(results.map(\.id) == [legacy.id])
      precondition(library.write(results, plain: false, to: pb) && pb.data(forType: .png) == data)
      precondition(library.archive.entries[1].recognized.isEmpty)
    }
    let reopened = try Library(root: directory, pasteboard: pb)
    precondition(reopened.archive.entries.allSatisfy { $0.imageTextIndexed == true })
    precondition(reopened.archive.entries[0].recognized.contains("Lantern"))
    // Replace a just-captured image before its first recognition job can commit.
    let pending = reopened.add([[NSPasteboard.PasteboardType.png.rawValue: data]], appID: "editing", name: "编辑器")!
    precondition(reopened.saveImage(NSBitmapImageRep(data: blank)!.cgImage!, replacing: pending))
    waitForIndex(reopened)
    let replacement = reopened.archive.entries.first { $0.id == pending.id }!
    precondition(replacement.recognized.isEmpty && replacement.payloadKey != pending.payloadKey)
    print("通过：旧历史补识别、按图片文字查找、PNG 原格式回贴、无文字图片完成标记、重启保留索引及编辑竞争。")
  }
}
