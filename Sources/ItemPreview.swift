import AppKit
import Quartz
import SwiftUI
import VisionKit
import WebKit

struct ItemPreview: Identifiable {
  enum Content {
    case color(ClipColor)
    case files([URL])
    case link(URL, browserName: String)
    case image(NSImage)
    case text(NSAttributedString, statistics: [String])
  }
  let id: UUID
  let content: Content
  let size: CGSize
  let caption: String

  init(id: UUID, image: NSImage, screen: NSScreen?) {
    self.id = id
    content = .image(image)
    let available = screen?.visibleFrame.size ?? CGSize(width: 1024, height: 768)
    size = CGSize(width: max(250, min(image.size.width, available.width - 60)),
                  height: max(100, min(image.size.height, available.height * 0.68 - 76)))
    let pixels = image.representations.filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }
      .max { $0.pixelsWide < $1.pixelsWide }
    caption = "\(pixels?.pixelsWide ?? Int(image.size.width)) × \(pixels?.pixelsHigh ?? Int(image.size.height))"
  }

  init(id: UUID, text: NSAttributedString, screen: NSScreen?) {
    self.id = id
    let statistics = textStatistics(text.string)
    content = .text(text, statistics: statistics)
    let display = screen?.frame.size ?? CGSize(width: 1024, height: 768)
    let maximum = CGSize(width: display.width / 2, height: display.height / 2)
    let bounds = (text.string as NSString).boundingRect(
      with: CGSize(width: maximum.width - 20, height: maximum.height),
      options: .usesLineFragmentOrigin, attributes: nil)
    size = CGSize(width: min(maximum.width, max(380, ceil(bounds.width) + 20)),
                  height: min(maximum.height, max(240, ceil(bounds.height) + 20)))
    caption = statistics.joined(separator: " · ")
  }

  init(id: UUID, color: ClipColor, screen: NSScreen?) {
    self.id = id
    content = .color(color)
    let width = min(450, (screen?.visibleFrame.width ?? 1024) - 60)
    size = CGSize(width: width, height: width * 0.65)
    caption = ""
  }

  init(file: Clip, screen: NSScreen?) {
    id = file.id
    let paths = file.filePaths
    content = .files(paths.map { URL(fileURLWithPath: $0) })
    size = Self.documentSize(on: screen)
    let name = paths.count == 1 ? paths[0] : "多个文件"
    caption = file.firstFileSize.map {
      name + "  ·  " + $0.formatted(.byteCount(style: .file).locale(Locale(identifier: "zh_CN")))
    } ?? name
  }

  private static func documentSize(on screen: NSScreen?) -> CGSize {
    let frame = screen?.frame.size ?? CGSize(width: 1024, height: 768)
    return CGSize(width: frame.width / 2, height: frame.height / 2 - 8)
  }

  init(id: UUID, link: URL, screen: NSScreen?) {
    self.id = id
    let app = NSWorkspace.shared.urlForApplication(toOpen: link).flatMap { Bundle(url: $0) }
    let name = app?.object(forInfoDictionaryKey: "CFBundleName") as? String
    content = .link(link, browserName: name ?? "浏览器")
    size = Self.documentSize(on: screen)
    caption = link.absoluteString
  }

  var openButtonTitle: String? {
    switch content {
    case .files: return "在 Finder 中显示"
    case .link(_, let browser): return "在 " + browser + " 中打开"
    default: return nil
    }
  }

  var isFile: Bool {
    if case .files = content { return true }
    return false
  }

  var shareObjects: [Any] {
    switch content {
    case .link(let url, _): return [url]
    case .color(let color): return [color.code]
    case .files(let urls): return urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    case .image(let image): return [image]
    case .text(let text, _): return [text]
    }
  }
}

struct ItemPreviewView: View {
  @Environment(\.displayScale) private var displayScale
  @ObservedObject var shelf: Shelf
  @ObservedObject var library: Library
  let item: Clip
  let preview: ItemPreview

  var body: some View {
    let board = library.archive.boards.first { $0.id == item.board }
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Button { shelf.itemPreview = nil } label: {
          Image(systemName: "xmark.circle.fill").opacity(0.75)
        }.frame(width: 17).accessibilityLabel("关闭")
        Text(item.label).fontWeight(.semibold).lineLimit(1).padding(.leading, 1)
        Spacer()
        Menu {
          ForEach(library.archive.boards) { group in
            Button { library.pin([item.id], to: group.id) } label: {
              if board?.id == group.id { Label(group.name, systemImage: "checkmark") }
              else { Text(group.name) }
            }
          }
          if board != nil { Button("取消固定") { library.pin([item.id], to: nil) } }
          Divider()
          Button("创建 Pinboard…") {
            shelf.itemPreview = nil
            shelf.newBoard(pinning: [item.id])
          }
        } label: {
          HStack(spacing: 4) {
            if let board {
              Circle().fill(boardColors[board.color % boardColors.count]).frame(width: 13, height: 13)
            } else {
              Image(systemName: "circle.dashed").foregroundStyle(.secondary).opacity(0.9)
            }
            Image(systemName: "chevron.down").font(.system(size: 7)).offset(y: 0.5)
              .accessibilityHidden(true)
          }.frame(width: 45, height: 24)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("固定").help("固定")
        let objects = preview.shareObjects
        PreviewShare(objects: objects).frame(width: 34, height: 24)
          .disabled(objects.isEmpty).accessibilityHidden(objects.isEmpty)
        if !preview.isFile {
          Button { shelf.editPreviewItem(item) } label: {
            Text("编辑").frame(width: 56, height: 26).background(.primary.opacity(0.06), in: Capsule())
          }
        }
      }.buttonStyle(.plain).padding(.leading, 9).padding(.trailing, 7).frame(height: 38)
      Group {
        switch preview.content {
        case .link(let url, _):
          LinkPreviewCanvas(url: url)
        case .files(let urls):
          if urls.count == 1, let url = urls.first {
            FilePreviewCanvas(url: url)
          } else if let image = NSImage(named: NSImage.multipleDocumentsName) {
            Image(nsImage: image).resizable().scaledToFit().frame(width: 162, height: 162)
              .accessibilityLabel("多个文稿")
          }
        case .color(let color):
          ColorCardBody(color: color, expanded: true)
        case .image(let image):
          ImageTextCanvas(image: image)
            .background { TransparencyGrid(shadesFirstSquare: false) }
            .overlay {
              RoundedRectangle(cornerRadius: 5)
                .strokeBorder(.primary.opacity(0.15), lineWidth: 1 / displayScale)
                .allowsHitTesting(false)
            }
        case .text(let text, _):
          PreviewTextCanvas(text: text)
        }
      }.frame(width: preview.size.width, height: preview.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 5))
      Group {
        if case let .color(color) = preview.content {
          HStack(spacing: 10) {
            channels("RGB", color.rgbDescription)
            Text("·")
            channels("HSL", color.hslDescription)
            Text("·")
            channels("HSB", color.hsbDescription)
          }.tracking(0.3).lineLimit(1).minimumScaleFactor(0.8)
        } else if case let .text(_, statistics) = preview.content {
          HStack(spacing: 10) {
            ForEach(statistics.indices, id: \.self) { index in
              if index > 0 { Text("·").foregroundStyle(.tertiary) }
              Text(statistics[index])
            }
          }.lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 2)
            .accessibilityElement(children: .ignore).accessibilityLabel(preview.caption)
        } else if let title = preview.openButtonTitle {
          HStack(spacing: 10) {
            Text(preview.caption).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Button {
              if preview.isFile { shelf.revealFiles(item) }
              else { shelf.hide(); shelf.openItem(item) }
            } label: {
              Text(title).fontWeight(.medium).padding(.horizontal, 14)
                .frame(minWidth: preview.isFile ? 127 : 120).frame(height: 26)
                .background(.primary.opacity(0.06), in: Capsule())
            }.buttonStyle(.plain).foregroundStyle(.primary)
          }.padding(.trailing, 11)
        } else {
          Text(preview.caption).padding(.leading, 1).opacity(0.8)
        }
      }
        .font(.system(size: 13)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 11).frame(height: preview.openButtonTitle == nil ? 38 : 46)
    }.frame(width: preview.size.width + 10)
  }

  private func channels(_ label: String, _ value: String) -> Text {
    Text(label).foregroundColor(Color(nsColor: .tertiaryLabelColor)) + Text(" " + value)
  }
}

private struct LinkPreviewCanvas: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: .zero, configuration: configuration)
    if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { web.load(URLRequest(url: url)) }
    return web
  }
  func updateNSView(_ web: WKWebView, context: Context) {}
  static func dismantleNSView(_ web: WKWebView, coordinator: ()) { web.stopLoading() }
}

private struct FilePreviewCanvas: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> QLPreviewView {
    let view = QLPreviewView(frame: .zero, style: .normal)!
    view.shouldCloseWithWindow = false
    view.autostarts = false
    view.previewItem = url as NSURL
    return view
  }
  func updateNSView(_ view: QLPreviewView, context: Context) {}
  static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

private struct PreviewTextCanvas: NSViewRepresentable {
  let text: NSAttributedString
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .legacy
    scroll.autohidesScrollers = false
    scroll.backgroundColor = .textBackgroundColor
    let input = NSTextView()
    input.isRichText = true
    input.isEditable = false
    input.isSelectable = true
    input.drawsBackground = false
    input.isVerticallyResizable = true
    input.isHorizontallyResizable = false
    input.autoresizingMask = .width
    input.textContainer?.widthTracksTextView = true
    input.textContainerInset = NSSize(width: 8, height: 10)
    input.textStorage?.setAttributedString(text)
    scroll.documentView = input
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

private struct ImageTextCanvas: NSViewRepresentable {
  let image: NSImage
  final class Coordinator { var analysisTask: Task<Void, Never>? }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .legacy
    scroll.autohidesScrollers = false
    scroll.drawsBackground = false
    scroll.allowsMagnification = true
    let picture = NSImageView(frame: NSRect(origin: .zero, size: image.size))
    picture.image = image
    picture.imageScaling = .scaleProportionallyUpOrDown
    picture.setAccessibilityLabel("图片")
    scroll.documentView = picture
    if ImageAnalyzer.isSupported {
      let overlay = ImageAnalysisOverlayView(frame: picture.bounds)
      overlay.autoresizingMask = [.width, .height]
      picture.addSubview(overlay)
      overlay.trackingImageView = picture
      overlay.preferredInteractionTypes = .textSelection
      context.coordinator.analysisTask = Task { @MainActor [weak overlay] in
        let analysis = try? await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init(.text))
        if !Task.isCancelled { overlay?.analysis = analysis }
      }
    }
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {}
  static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
    coordinator.analysisTask?.cancel()
  }
}

private struct PreviewShare: NSViewRepresentable {
  let objects: [Any]
  final class Coordinator: NSObject {
    var objects: [Any]
    init(_ objects: [Any]) { self.objects = objects }
    @objc func share(_ button: NSButton) {
      NSSharingServicePicker(items: objects).show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(objects) }
  func makeNSView(context: Context) -> NSButton {
    let icon = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "分享")!
    let button = NSButton(image: icon, target: context.coordinator, action: #selector(Coordinator.share(_:)))
    button.isBordered = false
    button.toolTip = "分享"
    return button
  }
  func updateNSView(_ button: NSButton, context: Context) {
    context.coordinator.objects = objects
    button.isEnabled = !objects.isEmpty
  }
}
