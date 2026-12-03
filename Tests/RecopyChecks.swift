import AppKit

@main enum RecopyChecks {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let stringType = NSPasteboard.PasteboardType.string.rawValue
    let text = "模板正文"
    let plain: Formats = [stringType: Data(text.utf8)]
    let rich = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
    let rtf = try rich.data(from: NSRange(location: 0, length: rich.length),
                            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    var bold = plain
    bold[NSPasteboard.PasteboardType.rtf.rawValue] = rtf
    var id: UUID!
    var pin: UUID!
    do {
      let library = try Library(root: root, pasteboard: pb)
      pin = library.archive.boards[0].id
      let first = library.add([bold], appID: "A", name: "甲")!
      id = first.id
      library.pin([id], to: pin)
      library.update { $0.entries[0].title = "常用模板" }
      precondition(library.styledText(first) != nil)
      let multi = library.add([plain, [stringType: Data("第二段".utf8)]], appID: "A", name: "甲")!
      precondition(multi.id != id)
      let after = library.add([plain], appID: "B", name: "乙")!
      precondition(after.id == id && after.title == "常用模板" && after.board == pin && after.inHistory)
      precondition(after.appID == "B" && after.appName == "乙" && after.time >= first.time)
      precondition(library.archive.entries.map(\.id) == [id, multi.id])
      precondition(library.archive.boardOrder == [id] && library.styledText(after) == nil)
      precondition(library.formats(multi.id)?.count == 2)
      precondition(library.write([after], plain: false) && pb.data(forType: .rtf) == nil)
      let stale = try library.saveText(rich, replacing: first, board: nil)
      precondition(stale == nil)
      for variant in [" " + text, text + " ", text + "\n"] {
        precondition(library.add([[stringType: Data(variant.utf8)]], appID: "B", name: "乙")!.id != id)
      }
      let oldKey = after.payloadKey!
      let url = root.appendingPathComponent("index.json")
      let index = try Data(contentsOf: url)
      try FileManager.default.removeItem(at: url)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
      let filesBefore = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
      precondition(library.add([bold], appID: "A", name: "甲") == nil)
      let filesAfter = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
      precondition(filesBefore == filesAfter && library.formats(id) == [plain])
      try FileManager.default.removeItem(at: url)
      try index.write(to: url)
      let retried = library.add([bold], appID: "A", name: "甲")!
      precondition(retried.id == id && retried.payloadKey != oldKey)
      precondition(!FileManager.default.fileExists(atPath: library.payloadURL(oldKey).path))
      for value in ["#F7B10A", "https://example.invalid/recopy"] {
        var format = [stringType: Data(value.utf8)]
        let original = library.add([format], appID: "A", name: "甲")!
        format["local.qa.marker"] = Data([1])
        let updated = library.add([format], appID: "B", name: "乙")!
        precondition(updated.id == original.id && updated.appID == "B")
        precondition(library.formats(original.id) == [format])
      }
      let urlType = NSPasteboard.PasteboardType.fileURL.rawValue
      let files = ["file:///tmp/first.txt", "file:///tmp/second.txt"].map { [urlType: Data($0.utf8)] }
      let original = library.add(files, appID: "A", name: "甲")!
      var newer = files
      newer[0]["local.qa.marker"] = Data([2])
      precondition(library.add(newer, appID: "B", name: "乙")!.id == original.id)
      precondition(library.formats(original.id) == newer)
      precondition(library.add(Array(newer.reversed()), appID: "B", name: "乙")!.id != original.id)
    }
    let reopened = try Library(root: root, pasteboard: pb)
    let saved = reopened.archive.entries.first { $0.id == id }!
    precondition(saved.id == id && saved.board == pin && saved.title == "常用模板")
    precondition(saved.appID == "A" && reopened.write([saved], plain: false))
    precondition(pb.data(forType: .rtf) == rtf)
    print("通过：跨应用重复复制、最新格式和来源、排序与收藏、过期草稿、空白与多条目、写入失败重试、重启。")
  }
}
