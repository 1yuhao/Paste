import AppKit
import SwiftUI

private let stackRowType = NSPasteboard.PasteboardType("local.yuhao.clipboardshelf.stack-row")
private let stackDropTypes: [NSPasteboard.PasteboardType] = [
  stackRowType, .init(dragID), .string, .rtf, .rtfd, .html, .fileURL, .URL, .png, .tiff,
]

extension Shelf {
  fileprivate func acceptStackDrop(_ drag: NSDraggingInfo, before anchor: UUID?) -> Bool {
    let pb = drag.draggingPasteboard
    if let source = drag.draggingSource as? StackRowInput, source.shelf === self, let id = source.row?.id {
      queue.move(id, before: anchor)
      source.reordered = true
      return true
    }
    if drag.draggingSource != nil, let data = pb.data(forType: .init(dragID)) {
      let known = Set(library.archive.entries.map(\.id))
      let ids = draggedClipIDs(data).filter(known.contains)
      guard !ids.isEmpty else { return false }
      queue.add(ids, before: anchor)
      return true
    }
    guard let items = pb.pasteboardItems, !items.isEmpty else { return false }
    let data: [Formats] = items.map { item in
      var value = Formats()
      for type in item.types where type != stackRowType {
        if let bytes = item.data(forType: type) { value[type.rawValue] = bytes }
      }
      return value
    }
    guard data.allSatisfy({ !$0.isEmpty }),
          let clip = library.add(data, appID: target?.bundleIdentifier ?? "", name: target?.localizedName ?? "") else { return false }
    queue.add([clip.id], before: anchor)
    return true
  }
  fileprivate func dropOperation(_ drag: NSDraggingInfo) -> NSDragOperation {
    if let source = drag.draggingSource as? StackRowInput, source.shelf === self { return .move }
    return drag.draggingPasteboard.availableType(from: stackDropTypes) == nil ? [] : .copy
  }
}

final class StackHost: NSHostingView<StackView> {
  private weak var shelf: Shelf?
  init(rootView: StackView, shelf: Shelf) {
    self.shelf = shelf
    super.init(rootView: rootView)
    registerForDraggedTypes(stackDropTypes)
    sizingOptions = []
  }
  @MainActor required init(rootView: StackView) { super.init(rootView: rootView) }
  @MainActor required dynamic init?(coder: NSCoder) { super.init(coder: coder) }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    shelf?.dropOperation(sender) ?? []
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    shelf?.acceptStackDrop(sender, before: nil) ?? false
  }
}

private struct StackTitleDrag: NSViewRepresentable {
  final class Title: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
  }
  func makeNSView(context: Context) -> Title { Title() }
  func updateNSView(_ view: Title, context: Context) {}
}

private struct StackMenuButton: NSViewRepresentable {
  let shelf: Shelf

  final class Coordinator: NSObject {
    let shelf: Shelf
    init(_ shelf: Shelf) { self.shelf = shelf }

    @objc func openMenu(_ button: NSButton) {
      let menu = NSMenu()
      menu.autoenablesItems = false
      let paste = MenuAction("全部粘贴", key: "v", modifiers: [.control, .option, .command]) {
        self.shelf.enqueueStackPaste(.all, to: self.shelf.target)
      }
      paste.isEnabled = !shelf.queue.entries.isEmpty
      menu.addItem(paste)
      let reverse = MenuAction("反转顺序") {
        self.shelf.stackReverse.toggle()
        self.shelf.queue.reverse()
      }
      reverse.state = shelf.stackReverse ? .on : .off
      reverse.isEnabled = shelf.queue.entries.count >= 2
      menu.addItem(reverse)
      menu.addItem(.separator())
      let plain = MenuAction("以纯文本粘贴") { self.shelf.stackPlain.toggle() }
      plain.state = shelf.stackPlain ? .on : .off
      menu.addItem(plain)
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 4 : -4), in: button)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(shelf) }
  func makeNSView(context: Context) -> NSButton {
    let button = NSButton(image: NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)!,
                          target: context.coordinator, action: #selector(Coordinator.openMenu(_:)))
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.bezelStyle = .regularSquare
    button.symbolConfiguration = .init(pointSize: 14, weight: .medium)
    button.toolTip = "更多"
    button.setAccessibilityLabel("更多")
    return button
  }
  func updateNSView(_ button: NSButton, context: Context) {}
}

struct StackView: View {
  @ObservedObject var s: Shelf
  @ObservedObject var library: Library
  @Environment(\.displayScale) private var displayScale
  @Environment(\.colorScheme) private var appearance

  private func headerIcon(_ symbol: String) -> some View {
    Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle())
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        HStack(spacing: 6) {
          Image(systemName: "clipboard.fill").font(.system(size: 14)).frame(width: 20, height: 20)
          Text("Stack").font(.system(size: 15, weight: .semibold))
          Spacer(minLength: 0)
        }.overlay(StackTitleDrag())
        if s.queue.canUndo {
          Button { s.queue.undo() } label: { headerIcon("arrow.uturn.backward") }
            .help("撤销").accessibilityLabel("撤销")
        }
        StackMenuButton(shelf: s).frame(width: 28, height: 28)
        Button { s.stackPanel?.close() } label: { headerIcon("xmark") }
          .help("关闭").accessibilityLabel("关闭")
      }.font(.system(size: 14, weight: .medium)).padding(.horizontal, 12).frame(height: 52)
      if s.queue.entries.isEmpty {
        Text("拷贝或添加项目\n以按顺序粘贴").multilineTextAlignment(.center)
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      } else {
        ScrollView {
          VStack(spacing: 8) {
            ForEach(s.queue.entries) { row in
              if let clip = s.stackClip(row) { StackRow(s: s, entry: row, clip: clip) }
            }
          }.padding(.horizontal, 16)
        }.scrollIndicators(.hidden)
      }
    }.padding(.bottom, 16).buttonStyle(.plain)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background { Glass().overlay(.white.opacity(appearance == .dark ? 0.02 : 0)) }
      .clipShape(RoundedRectangle(cornerRadius: 26))
      .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.84), lineWidth: 1 / displayScale).allowsHitTesting(false) }
  }
}

struct StackRow: View {
  let s: Shelf
  let entry: StackEntry
  let clip: Clip
  @State private var hovered = false
  @Environment(\.colorScheme) private var appearance
  static func title(_ clip: Clip) -> String {
    if !clip.title.isEmpty { return clip.title }
    if clip.kind == .file { return String(clip.filePaths.joined(separator: "\n").prefix(600)) }
    if clip.kind == .link, let url = URL(string: clip.text), let host = url.host {
      return clip.linkTitle ?? (host + (url.path == "/" ? "" : url.path))
    }
    return clip.text.isEmpty ? clip.label : String(clip.text.prefix(600))
  }
  static func height(_ clip: Clip) -> CGFloat {
    let width = clip.kind == .text ? 184.0 : 128.0
    let text = title(clip)
    let measured = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: NSFont.systemFont(ofSize: 13)])
    let extraLine = text.hasSuffix("\n") ? 1 : 0
    let lines = min(4, max(1, Int((measured.height / 16).rounded()) + extraLine))
    return CGFloat(lines) * 16 + 24
  }
  var body: some View {
    HStack(spacing: 0) {
      Text(Self.title(clip)).font(.system(size: 13)).lineLimit(4)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
        .padding(.trailing, clip.kind == .text ? 12 : 28)
      if clip.kind == .image, let image = s.library.image(clip) {
        Image(nsImage: image).resizable().scaledToFill()
          .frame(width: 40, height: Self.height(clip)).clipped()
      } else if clip.kind == .color, let color = ClipColor(clip.text) {
        Color(nsColor: color.nsColor).frame(width: 40)
      } else if clip.kind != .text {
        let symbol = clip.kind == .link ? "link" : "doc"
        Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 40, height: Self.height(clip))
          .background(Color.primary.opacity(0.03))
      }
    }.frame(height: Self.height(clip))
      .background(appearance == .dark && clip.kind == .text ? Color(white: 0.08) : Color(nsColor: .textBackgroundColor))
      .clipShape(RoundedRectangle(cornerRadius: 16))
      .overlay(StackRowEvents(shelf: s, row: entry))
      .overlay(alignment: .topTrailing) {
        if hovered {
          Button { s.queue.remove([entry.id]) } label: {
            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
              .foregroundStyle(.white, .gray).font(.system(size: 15))
          }.padding(4).accessibilityLabel("删除")
        }
      }
      .onHover { hovered = $0 }
  }
}

private struct StackRowEvents: NSViewRepresentable {
  let shelf: Shelf
  let row: StackEntry
  func makeNSView(context: Context) -> StackRowInput { StackRowInput() }
  func updateNSView(_ view: StackRowInput, context: Context) {
    view.shelf = shelf
    view.row = row
  }
}

private final class StackRowInput: NSView, NSDraggingSource {
  weak var shelf: Shelf?
  var row: StackEntry?
  var reordered = false
  var start: NSPoint?
  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes(stackDropTypes)
  }
  required init?(coder: NSCoder) { super.init(coder: coder) }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    start = event.locationInWindow
    if event.clickCount == 2 { pasteRow() }
  }
  override func mouseUp(with event: NSEvent) { start = nil }
  @objc private func pasteRow() {
    guard let shelf, let row else { return }
    shelf.enqueueStackPaste(.entry(row.id), to: shelf.target)
  }
  @objc private func removeRow() {
    if let row { shelf?.queue.remove([row.id]) }
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    menu.addItem(withTitle: "粘贴到 " + (shelf?.target?.localizedName ?? "当前应用"), action: #selector(pasteRow), keyEquivalent: "").target = self
    menu.addItem(withTitle: "删除", action: #selector(removeRow), keyEquivalent: "").target = self
    return menu
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3,
          let shelf, let row, let formats = shelf.library.formats(row.clipID) else { return }
    self.start = nil
    reordered = false
    let drags = formats.map { format in
      let item = NSPasteboardItem()
      for (type, data) in format { item.setData(data, forType: .init(type)) }
      item.setString(row.id.uuidString, forType: stackRowType)
      let drag = NSDraggingItem(pasteboardWriter: item)
      let image = NSImage(size: bounds.size, flipped: false) { [weak self] rect in
        guard let source = self?.superview, let bitmap = source.bitmapImageRepForCachingDisplay(in: self?.frame ?? rect) else { return false }
        source.cacheDisplay(in: self?.frame ?? rect, to: bitmap)
        bitmap.draw(in: rect)
        return true
      }
      drag.setDraggingFrame(bounds, contents: image)
      return drag
    }
    beginDraggingSession(with: drags, event: event, source: self)
  }
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    context == .withinApplication ? [.move, .copy] : .copy
  }
  func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
    if !operation.isEmpty, !reordered, let row, let shelf {
      shelf.queue.remove([row.id])
      if shelf.queue.entries.isEmpty { shelf.stackPanel?.close() }
    }
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    shelf?.dropOperation(sender) ?? []
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let shelf, let row, let index = shelf.queue.entries.firstIndex(of: row) else { return false }
    let below = convert(sender.draggingLocation, from: nil).y < bounds.midY
    let anchor = below ? shelf.queue.entries.dropFirst(index + 1).first?.id : row.id
    return shelf.acceptStackDrop(sender, before: anchor)
  }
}
