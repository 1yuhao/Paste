import AppKit

@main enum ImageChecks {
  static func main() throws {
    let pixels: [UInt8] = [255,0,0,255, 0,255,0,255, 0,0,0,0, 0,0,255,255, 255,255,255,255, 0,0,0,255]
    let source = CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil,
                         shouldInterpolate: false, intent: .defaultIntent)!
    let original = NSBitmapImageRep(cgImage: source)
    precondition(original.colorAt(x: 0, y: 0)!.usingColorSpace(.sRGB)!.redComponent > 0.9)
    precondition(original.colorAt(x: 2, y: 0)!.alphaComponent == 0)
    let png = NSPasteboard.PasteboardType.png.rawValue
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root)
    let unrelated = [NSPasteboard.PasteboardType.string.rawValue: Data("第二项".utf8)]
    let row = library.add([[png: original.representation(using: .png, properties: [:])!], unrelated],
                          appID: "fixture", name: "样本", board: library.archive.boards[0].id)!
    library.update { $0.entries[0].title = "旋转样本" }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    func assertPixels(_ output: NSBitmapImageRep, turns: Int) {
      precondition(output.pixelsWide == (turns % 2 == 1 ? 2 : 3))
      precondition(output.pixelsHigh == (turns % 2 == 1 ? 3 : 2))
      for y in 0..<2 {
        for x in 0..<3 {
          let positions = [(x,y),(1-y,x),(2-x,1-y),(y,2-x)]
          let (ox, oy) = positions[turns]
          let a = original.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
          let b = output.colorAt(x: ox, y: oy)!.usingColorSpace(.sRGB)!
          precondition(abs(a.alphaComponent-b.alphaComponent) < 0.01)
          if a.alphaComponent > 0 {
            for (left, right) in [(a.redComponent,b.redComponent),(a.greenComponent,b.greenComponent),(a.blueComponent,b.blueComponent)] {
              precondition(abs(left-right) < 0.02)
            }
          }
        }
      }
    }
    for turns in 0..<4 {
      let image = Library.rotated(source, quarterTurns: turns)!
      assertPixels(NSBitmapImageRep(cgImage: image), turns: turns)
    }
    let right = Library.rotated(source, quarterTurns: 1)!
    precondition(library.saveImage(right, replacing: row))
    let saved = library.archive.entries[0]
    precondition(saved.id == row.id && saved.title == "旋转样本" && saved.board == row.board && saved.appID == row.appID)
    precondition(library.write([saved], plain: false, to: pb))
    assertPixels(NSBitmapImageRep(data: pb.data(forType: .png)!)!, turns: 1)
    precondition(library.formats(saved.id)?.last == unrelated)
    precondition(!library.saveImage(source, replacing: row))
    print("通过：四个方向的逐像素坐标、透明度、保存后回贴、标题与收藏板、多项载荷及草稿冲突。")
  }
}
