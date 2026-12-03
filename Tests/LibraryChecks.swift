import AppKit
import Foundation

@main
enum LibraryChecks {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let text = NSPasteboard.PasteboardType.string.rawValue
    func raw(_ s: String) -> [Formats] { [[text: Data(s.utf8)]] }
    var id: UUID!
    do {
      let library = try Library(root: root)
      let styled = NSAttributedString(
        string: "测试段落", attributes: [.font: NSFont.boldSystemFont(ofSize: 17)])
      let rtf = try styled.data(
        from: NSRange(location: 0, length: styled.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
      let item = library.add(
        [[text: Data("测试段落".utf8), NSPasteboard.PasteboardType.rtf.rawValue: rtf]], appID: "test",
        name: "测试")!
      id = item.id
      precondition(library.write([item], plain: false, to: pb))
      precondition(pb.data(forType: .rtf) == rtf && pb.string(forType: .string) == "测试段落")
      precondition(library.write([item], plain: true, to: pb) && pb.data(forType: .rtf) == nil)
      precondition(library.add(raw("#1A2B3C"), appID: "test", name: "测试")!.kind == .color)
      precondition(library.add(raw("235442"), appID: "test", name: "测试")!.kind == .text)
      let url = library.add(raw("https://example.com/a?q=1"), appID: "test", name: "测试")!
      precondition(url.kind == .link)
      let files = ["file:///tmp/FixtureA.txt", "file:///tmp/FixtureB.pdf"].map {
        [NSPasteboard.PasteboardType.fileURL.rawValue: Data($0.utf8)]
      }
      let f = library.add(files, appID: "test", name: "测试")!
      precondition(
        f.kind == .file && library.write([f], plain: false, to: pb)
          && pb.pasteboardItems?.count == 2)
      let same = library.add(files, appID: "test", name: "测试")!
      precondition(same.id == f.id && library.archive.entries.count == 5)
      let specialFile = root.appendingPathComponent("两行\n文件名.txt")
      let otherFile = root.appendingPathComponent("另一个文件.txt")
      try Data("1234".utf8).write(to: specialFile)
      try Data("123456789".utf8).write(to: otherFile)
      let batch = [specialFile, otherFile].map { [NSPasteboard.PasteboardType.fileURL.rawValue: Data($0.absoluteString.utf8)] }
      let pairOfFiles = library.add(batch, appID: "test", name: "测试")!
      precondition(pairOfFiles.filePaths == [specialFile.path, otherFile.path] && pairOfFiles.firstFileSize == 4)
      precondition(pairOfFiles.label == "2 个文件")
      library.update {
        let index = $0.entries.firstIndex { $0.id == pairOfFiles.id }!
        $0.entries[index].capturedFilePaths = nil
        $0.entries[index].firstFileSize = nil
      }
      let migrated = library.fileForPreview(library.archive.entries.first { $0.id == pairOfFiles.id }!)
      precondition(migrated.filePaths == pairOfFiles.filePaths && migrated.firstFileSize == 4)
      try FileManager.default.moveItem(at: specialFile, to: root.appendingPathComponent("移走.txt"))
      let recopy = library.add(batch, appID: "test", name: "测试")!
      precondition(recopy.id == migrated.id && recopy.firstFileSize == 4 && recopy.filePaths == migrated.filePaths)
      precondition(library.write([recopy], plain: false, to: pb))
      precondition(pb.pasteboardItems?.count == 2 && pb.pasteboardItems?.first?.string(forType: .fileURL) == specialFile.absoluteString)
      let address = "http://127.0.0.1:8173/note?a=1#start"
      let linkPair = library.add(raw(address) + raw("保留链接后的第二项"), appID: "test", name: "测试")!
      precondition(!library.saveLink("  ", replacing: linkPair))
      precondition(library.saveLink("example.org/revised?q=2#end", replacing: linkPair))
      let revisedLink = library.archive.entries.first { $0.id == linkPair.id }!
      precondition(revisedLink.kind == .link && revisedLink.text == "https://example.org/revised?q=2#end")
      precondition(library.write([revisedLink], plain: false, to: pb))
      precondition(pb.pasteboardItems?.first?.string(forType: .URL) == revisedLink.text)
      precondition(pb.pasteboardItems?.map { $0.string(forType: .string) } == [revisedLink.text, "保留链接后的第二项"])
      precondition(!library.saveLink(address, replacing: linkPair))
      precondition(library.saveLink(address, replacing: revisedLink))
      precondition(library.archive.entries.first { $0.id == linkPair.id }?.text == address)
      library.remove([linkPair.id])
      let board = library.archive.boards[0].id
      let rose = ClipColor("d1749c")!
      let blue = ClipColor("#1677FF")!
      precondition(rose.code == "#D1749C" && ClipColor(rose.nsColor) == rose)
      precondition(rose.rgbDescription == "210, 116, 157" && rose.hslDescription == "334, 44, 64")
      precondition(blue.rgbDescription == "22, 119, 256" && blue.hsbDescription == "215, 91, 100")
      let pair = library.add(raw("d1749c") + raw("保留第二项"), appID: "test", name: "测试", board: board)!
      precondition(pair.kind == .color && library.write([pair], plain: false, to: pb))
      precondition(pb.pasteboardItems?.first?.string(forType: .string) == "d1749c")
      precondition(library.saveColor(blue, replacing: pair))
      let changedColor = library.archive.entries.first { $0.id == pair.id }!
      precondition(changedColor.text == blue.code && changedColor.kind == .color && changedColor.board == board)
      precondition(library.write([changedColor], plain: false, to: pb))
      precondition(pb.pasteboardItems?.map { $0.string(forType: .string) } == [blue.code, "保留第二项"])
      precondition(!library.saveColor(rose, replacing: pair))
      library.remove([pair.id])
      library.pin([item.id], to: board)
      let edited = NSMutableAttributedString(string: "编辑后的文本", attributes: [.font: NSFont.systemFont(ofSize: 13)])
      let emphasized = NSRange(location: 2, length: 2)
      edited.addAttributes([.font: NSFont.boldSystemFont(ofSize: 17),
                            .underlineStyle: NSUnderlineStyle.single.rawValue], range: emphasized)
      let revised = try library.saveText(edited, replacing: item, board: nil)!
      precondition(revised.id == item.id && revised.board == board && revised.appID == item.appID)
      precondition(library.write([revised], plain: false, to: pb))
      let saved = NSAttributedString(rtf: pb.data(forType: .rtf)!, documentAttributes: nil)!
      let font = saved.attribute(.font, at: 2, effectiveRange: nil) as! NSFont
      precondition(abs(font.pointSize - 17) < 0.01)
      precondition(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
      precondition(!(NSFontManager.shared.traits(of: saved.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).contains(.boldFontMask)))
      precondition((saved.attribute(.underlineStyle, at: 2, effectiveRange: nil) as? NSNumber)?.intValue == 1)
      let stale = try library.saveText(NSAttributedString(string: "过期草稿"), replacing: item, board: nil)
      precondition(stale == nil && library.archive.entries.first(where: { $0.id == item.id })?.text == "编辑后的文本")
      let revisedFormats = library.formats(item.id)
      library.renameCard(item.id, to: "草稿")
      library.renameCard(item.id, to: "草稿")
      func current() -> Clip { library.archive.entries.first { $0.id == item.id }! }
      library.cardUndo.undo()
      precondition(current().title.isEmpty && current().board == board && library.formats(item.id) == revisedFormats)
      library.cardUndo.undo()
      precondition(current().board == board && library.formats(item.id)?.first?[NSPasteboard.PasteboardType.rtf.rawValue] == rtf)
      library.cardUndo.undo()
      precondition(current().board == nil)
      library.cardUndo.redo()
      library.cardUndo.redo()
      library.cardUndo.redo()
      precondition(current().title == "草稿" && current().board == board && library.formats(item.id) == revisedFormats)
      precondition(library.write([revised, url], plain: true, to: pb))
      precondition(pb.string(forType: .string) == "编辑后的文本\nhttps://example.com/a?q=1")
      let richSource = library.add([[text: Data("甲".utf8), NSPasteboard.PasteboardType.html.rawValue: Data("<b>甲</b>".utf8)]],
                                   appID: "fixture", name: "Fixture")!
      let joinedItems = library.transferItems([richSource, revised], plain: false)!
      precondition(joinedItems.count == 1 && joinedItems[0].data(forType: .html) == nil)
      precondition(joinedItems[0].string(forType: .string) == "甲\n编辑后的文本")
      let joinedRTF = NSAttributedString(rtf: joinedItems[0].data(forType: .rtf)!, documentAttributes: nil)!
      precondition(joinedRTF.string == "甲\n编辑后的文本")
      let joinedFont = joinedRTF.attribute(.font, at: 4, effectiveRange: nil) as! NSFont
      precondition(NSFontManager.shared.traits(of: joinedFont).contains(.boldFontMask))
      let composite = library.add(raw("第一段") + raw("第二段"), appID: "fixture", name: "Fixture")!
      let parts = library.transferItems([composite, richSource], plain: true)!
      precondition(parts.map { $0.string(forType: .string) } == ["第一段", "第二段", "甲"])
      library.pin([url.id, f.id], to: board)
      let oldHistory = library.archive.entries
      let oldOrder = library.archive.boardOrder
      let oldFormats = library.formats(revised.id)!
      let preview = Data("thumbnail fixture".utf8)
      try preview.write(to: library.thumbnailURL(url.id))
      library.deleteCards([revised.id, url.id])
      precondition(!library.archive.entries.contains { $0.id == revised.id || $0.id == url.id })
      precondition(!FileManager.default.fileExists(atPath: library.payloadURL(revised.payloadKey!).path))
      library.deleteCards([f.id])
      let fresh = library.add(raw("撤销期间新复制"), appID: "test", name: "测试")!
      library.cardUndo.undo()
      precondition(library.archive.entries.contains(where: { $0.id == f.id }))
      precondition(!library.archive.entries.contains(revised))
      library.cardUndo.undo()
      precondition(library.archive.entries == [fresh] + oldHistory && library.archive.boardOrder == oldOrder)
      precondition(library.formats(revised.id) == oldFormats)
      let restoredPreview = try Data(contentsOf: library.thumbnailURL(url.id))
      precondition(restoredPreview == preview)
      library.cardUndo.redo()
      precondition(!library.archive.entries.contains(revised) && library.archive.entries.contains(where: { $0.id == f.id }))
      library.cardUndo.redo()
      precondition(!library.archive.entries.contains(where: { $0.id == f.id }))
      library.cardUndo.undo()
      library.cardUndo.undo()
      precondition(library.write([revised], plain: false, to: pb) && pb.data(forType: .rtf) != nil)
      library.pin([url.id, f.id], to: nil)
      library.update { a in for i in a.entries.indices { a.entries[i].time = .distantPast } }
      library.prune()
      precondition(library.archive.entries.map(\.id) == [item.id] && !library.cardUndo.canRedo)
      do {
        _ = try Library(root: root)
        preconditionFailure("second writer acquired the same library")
      } catch {}
    }
    let restored = try Library(root: root)
    precondition(
      restored.archive.entries.first?.id == id && restored.archive.entries.first?.board != nil)
    precondition(
      restored.write(restored.archive.entries, plain: false, to: pb)
        && pb.string(forType: .string) == "编辑后的文本")
    restored.remove([id])
    precondition(restored.archive.entries.isEmpty)
    print("通过：富文本往返、纯文本、颜色、URL、多文件、去重、编辑、批量粘贴、固定项目保留、重启恢复、互斥写入和删除。")
  }
}
