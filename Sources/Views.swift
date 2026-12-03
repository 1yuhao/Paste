import AppKit
import ServiceManagement
import SwiftUI

struct Glass: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    if #available(macOS 26.0, *) {
      let v = NSGlassEffectView()
      v.style = .regular
      v.cornerRadius = 24
      return v
    }
    let v = NSVisualEffectView()
    v.material = .hudWindow
    v.blendingMode = .behindWindow
    v.state = .active
    return v
  }
  func updateNSView(_ nsView: NSView, context: Context) {}
}

let dragID = "local.yuhao.clipboardshelf.clip-id"
let boardDragID = "local.yuhao.clipboardshelf.board-id"
func draggedClipIDs(_ data: Data) -> [UUID] {
  String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { UUID(uuidString: String($0)) }
}
struct ClipDrop: DropDelegate {
  var types = [dragID]
  var moveBoard: ((UUID) -> Void)?
  let action: ([UUID], CGPoint) -> Void
  func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: types) }
  func performDrop(info: DropInfo) -> Bool {
    guard let type = types.first(where: { info.hasItemsConforming(to: [$0]) }),
      let item = info.itemProviders(for: [type]).first else { return false }
    let point = info.location
    item.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
      guard let data else { return }
      let ids = draggedClipIDs(data)
      guard let first = ids.first else { return }
      DispatchQueue.main.async {
        if type == boardDragID { moveBoard?(first) } else { action(ids, point) }
      }
    }
    return true
  }
}

private final class SearchTextField: NSTextField {
  weak var shelf: Shelf?
  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    if accepted, let shelf, shelf.searchField === self, !shelf.inputFocused {
      shelf.inputFocused = true
    }
    return accepted
  }
}

struct ShelfSearch: NSViewRepresentable {
  @ObservedObject var s: Shelf
  final class Coordinator: NSObject, NSTextFieldDelegate {
    let s: Shelf
    init(_ s: Shelf) { self.s = s }
    func controlTextDidChange(_ note: Notification) {
      guard let field = note.object as? NSTextField, s.searchField === field else { return }
      s.query = field.stringValue
      s.suggestionIndex = nil
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(s) }
  func makeNSView(context: Context) -> NSTextField {
    let field = SearchTextField()
    field.shelf = s
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 13)
    field.placeholderString = "搜索"
    field.stringValue = s.query
    field.delegate = context.coordinator
    s.searchField = field
    return field
  }
  func updateNSView(_ field: NSTextField, context: Context) {
    if s.inputFocused && field.currentEditor() == nil {
      DispatchQueue.main.async { [weak field, weak s] in
        guard let field, let s, s.searchField === field, s.inputFocused, s.panel.isKeyWindow else { return }
        if field.currentEditor() == nil { field.window?.makeFirstResponder(field) }
        s.deliverSearchEvents()
      }
    }
  }
}

private struct CardTitleBounds: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    if let anchor = nextValue() { value = anchor }
  }
}

private struct InlineNameField: NSViewRepresentable {
  let shelf: Shelf
  let id: Shelf.NameTarget
  var font = NSFont.systemFont(ofSize: 13, weight: .medium)
  var textColor = NSColor.labelColor
  final class Coordinator: NSObject, NSTextFieldDelegate {
    let shelf: Shelf
    let id: Shelf.NameTarget
    let session: UUID
    init(_ shelf: Shelf, id: Shelf.NameTarget) {
      self.shelf = shelf
      self.id = id
      session = shelf.nameSession
    }
    var isCurrent: Bool { shelf.nameSession == session && shelf.editingName == id }
    func controlTextDidChange(_ note: Notification) {
      if isCurrent, let field = note.object as? NSTextField { shelf.nameDraft = field.stringValue }
    }
    func controlTextDidEndEditing(_ note: Notification) {
      guard let field = note.object as? NSTextField else { return }
      DispatchQueue.main.async { [self, weak field] in
        if isCurrent, field?.currentEditor() == nil { shelf.finishName() }
      }
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(shelf, id: id) }
  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField(string: shelf.nameDraft)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = font
    field.textColor = textColor
    field.delegate = context.coordinator
    let coordinator = context.coordinator
    DispatchQueue.main.async {
      guard coordinator.isCurrent, let window = field.window else { return }
      if window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView {
        editor.setSelectedRange(NSRange(location: 0, length: (field.stringValue as NSString).length))
      }
    }
    return field
  }
  func updateNSView(_ view: NSTextField, context: Context) {}
}

struct ShelfView: View {
  @ObservedObject var s: Shelf
  @ObservedObject var library: Library
  private struct ScrollTarget: Equatable {
    let searching: Bool
    let board: UUID?
    let cursor: UUID?
  }

  var compact: Bool { s.panelHeight < 300 }
  var cardHeight: CGFloat { s.panelHeight - 100 }
  var body: some View {
    let rows = s.results
    let numbered = s.quick ? rows.prefix(9).map(\.id) : []
    VStack(spacing: 0) {
      ZStack {
        if s.searchOpen {
          GeometryReader { geometry in
            let width = min(448, max(150, geometry.size.width - 156))
            let leading = (geometry.size.width + width) / 2 + 15
            searchBox.frame(width: width).position(x: geometry.size.width / 2, y: 30)
            ScrollView(.horizontal) {
              HStack(spacing: 8) { boardTabs }
            }.scrollIndicators(.hidden)
              .frame(width: max(0, geometry.size.width - leading - 52), height: 32)
              .position(x: (leading + geometry.size.width - 52) / 2, y: 30)
          }
        } else {
          HStack(spacing: 8) {
            Button { s.beginSearch() } label: { Image(systemName: "magnifyingglass").font(.system(size: 17)) }
              .padding(.trailing, 12)
            boardTabs
          }.padding(.horizontal, 40).offset(y: -1)
        }
        HStack {
          if library.paused {
            ShelfMenuButton(shelf: s, pauseOnly: true)
              .frame(width: 28, height: 28).padding(.leading, 18).offset(y: -1)
          }
          Spacer()
          ShelfMenuButton(shelf: s, pauseOnly: false)
            .frame(width: 28, height: 28).padding(.trailing, 18)
        }
      }.font(.system(size: 13, weight: .medium)).frame(height: 62)
      if (s.searchOpen || s.board != nil) && rows.isEmpty {
        Text(s.searchOpen ? "无结果" : "Pinboard 为空").font(.system(size: 26, weight: s.searchOpen ? .medium : .regular)).foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity).frame(height: cardHeight).offset(y: -3)
      } else if rows.isEmpty {
        VStack(spacing: 6) {
          Spacer()
          Image(systemName: "clipboard").font(.system(size: 24))
          Text("历史记录为空")
          Spacer()
        }
        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ScrollView(.horizontal) {
            LazyHStack(spacing: 24) {
              ForEach(rows) { item in
                card(item, quick: numbered.firstIndex(of: item.id).map { $0 + 1 })
              }
            }.padding(.horizontal, 24).padding(.vertical, 6)
          }.scrollIndicators(.never, axes: .horizontal).frame(height: cardHeight + 12)
            .onChange(of: ScrollTarget(searching: s.searchOpen, board: s.board, cursor: s.cursor), initial: true) { _, target in
              if let id = target.cursor { proxy.scrollTo(id) }
            }
        }
      }
      if !library.message.isEmpty {
        Text(library.message).font(.caption).onTapGesture { library.message = "" }
      }
      Spacer(minLength: 0)
    }.buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Glass()).clipShape(RoundedRectangle(cornerRadius: 24))
      .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.35), lineWidth: 1))
      .overlay(alignment: .top) {
        Color.clear.frame(height: 6).contentShape(Rectangle())
          .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { _ in
              if s.resizeOrigin == nil { s.resizeOrigin = NSEvent.mouseLocation.y - s.panelHeight }
              s.position(height: NSEvent.mouseLocation.y - (s.resizeOrigin ?? 0))
            }.onEnded { _ in
              s.resizeOrigin = nil
              UserDefaults.standard.set(s.panelHeight, forKey: "height")
            })
      }
      .overlay(alignment: .top) {
        let suggestions = s.filterSuggestions
        if !suggestions.isEmpty {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(suggestions.enumerated()), id: \.offset) { index, suggestion in
              Button {
                s.applySuggestion(suggestion)
              } label: {
                Label(suggestion.label, systemImage: suggestion.symbol)
                  .frame(maxWidth: .infinity, alignment: .leading).padding(5)
                  .background(s.suggestionIndex == index ? Color.accentColor.opacity(0.2) : .clear,
                              in: RoundedRectangle(cornerRadius: 5))
              }
            }
          }.padding(5).frame(width: 270).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(radius: 5).padding(.top, 46)
        }
      }
      .padding(.horizontal, 8).padding(.bottom, 8)
      .onChange(of: s.query) { if s.searchOpen { s.selectFirst() } }
      .onChange(of: s.searchOpen ? rows.map(\.id) : nil) { _, ids in
        if let ids { s.reconcileSearchSelection(ids) }
      }
  }
  @ViewBuilder var boardTabs: some View {
    tab("剪贴板", symbol: "clock.arrow.circlepath", color: nil, id: nil)
    ForEach(library.archive.boards) { b in
      if s.editingName == .board(b.id) {
        HStack(spacing: 6) {
          Circle().fill(boardColors[b.color % boardColors.count]).frame(width: 11, height: 11)
          InlineNameField(shelf: s, id: .board(b.id))
            .id(s.nameSession)
            .frame(width: min(180, max(43, (s.nameDraft as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width + 6)), height: 20)
        }.padding(.horizontal, 9).frame(height: 27)
          .background(.thinMaterial, in: Capsule())
          .overlay(Capsule().stroke(Color.accentColor.opacity(0.55), lineWidth: 3))
      } else {
        tab(b.name, symbol: nil, color: boardColors[b.color % boardColors.count], id: b.id)
        .onDrag {
          let provider = NSItemProvider()
          provider.registerDataRepresentation(forTypeIdentifier: boardDragID, visibility: .ownProcess) { done in
            done(Data(b.id.uuidString.utf8), nil)
            return nil
          }
          return provider
        }
        .onDrop(of: [dragID, boardDragID], delegate: ClipDrop(
          types: [dragID, boardDragID],
          moveBoard: { id in
            guard id != b.id else { return }
            library.update { a in
              guard let from = a.boards.firstIndex(where: { $0.id == id }),
                    let to = a.boards.firstIndex(where: { $0.id == b.id }) else { return }
              let moved = a.boards.remove(at: from)
              a.boards.insert(moved, at: to)
            }
          },
          action: { ids, _ in library.pin(ids, to: b.id) }
        ))
        .overlay(BoardMenuTarget(shelf: s, board: b).accessibilityHidden(true))
        .accessibilityAction(.showMenu) { s.showBoardMenu(b) }
      }
    }
    if !s.searchOpen {
      Button {
        s.newBoard()
      } label: {
        Image(systemName: "plus").font(.system(size: 18))
      }.padding(.leading, 15)
    }
  }
  func tab(_ title: String, symbol: String?, color: Color?, id: UUID?) -> some View {
    Button {
      s.switchBoard(id)
    } label: {
      HStack(spacing: 6) {
        if let symbol { Image(systemName: symbol) }
        if let color {
          Circle().fill(color).overlay(Circle().strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
            .frame(width: s.searchOpen ? 11 : 12, height: s.searchOpen ? 11 : 12)
        }
        if !s.searchOpen { Text(title).font(.system(size: 13)).lineLimit(1) }
      }.padding(.leading, s.searchOpen ? 9 : 10).padding(.trailing, s.searchOpen ? 9 : 12)
        .padding(.vertical, s.searchOpen ? 5 : 0).frame(height: s.searchOpen ? nil : 28).background(
        Capsule().fill(s.board == id ? Color.primary.opacity(0.12) : .clear))
    }.accessibilityLabel(title)
  }
  func card(_ item: Clip, quick: Int?) -> some View {
    Tile(item: item, library: library, shelf: s, quick: quick,
         compact: compact, nameDraft: s.editingName == .clip(item.id) ? s.nameDraft : nil)
      .frame(width: cardHeight, height: cardHeight)
      .background(Color(nsColor: .textBackgroundColor)).clipShape(
        RoundedRectangle(cornerRadius: 17)
      )
      .shadow(color: .black.opacity(0.08), radius: 2)
      .overlay {
        RoundedRectangle(cornerRadius: 18).stroke(
          s.ids.contains(item.id) && !s.editingSearch ? (s.editingName == nil ? Color.accentColor : Color.gray) : .clear, lineWidth: 4
        ).padding(-2)
      }
      .accessibilityElement(children: s.editingName == .clip(item.id) ? .contain : .combine)
      .accessibilityLabel(
        [item.label, item.appName, String(item.text.prefix(90))].filter { !$0.isEmpty }.joined(
          separator: "，")
      )
      .accessibilityAddTraits(s.ids.contains(item.id) ? .isSelected : [])
      .contentShape(RoundedRectangle(cornerRadius: 17)).id(item.id)
      .onTapGesture(count: 2) {
        s.doubleClick(item, modifiers: NSEvent.modifierFlags)
      }
      .onTapGesture {
        let m = NSEvent.modifierFlags
        s.focusResults()
        s.select(item.id, extend: m.contains(.shift), toggle: m.contains(.command))
      }
      .accessibilityAction { s.select(item.id) }
      .accessibilityAction(.showMenu) { s.showCardMenu(item) }
      .overlayPreferenceValue(CardTitleBounds.self) { anchor in
        GeometryReader { geometry in
          CardPointerTarget(shelf: s, clip: item, titleBounds: anchor.map { geometry[$0] } ?? .zero)
            .accessibilityHidden(true)
        }
      }
      .popover(isPresented: Binding(
        get: { s.itemPreview?.id == item.id },
        set: { if !$0 && s.itemPreview?.id == item.id { s.itemPreview = nil } }
      ), attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
        if let preview = s.itemPreview, preview.id == item.id {
          ItemPreviewView(shelf: s, library: library, item: item, preview: preview)
        }
      }
  }

}

struct Tile: View {
  @Environment(\.colorScheme) private var appearance
  let item: Clip
  var library: Library
  var shelf: Shelf
  var quick: Int?
  var compact: Bool
  var nameDraft: String?
  var sourceIcon: NSImage? { SourceAppearance.forApp(item.appID).icon }
  var tint: Color {
    if let id = item.board, let board = library.archive.boards.first(where: { $0.id == id }) {
      return boardColors[board.color % boardColors.count]
    }
    return SourceAppearance.forApp(item.appID).color
  }
  func elapsed(at now: Date) -> String {
    let t = max(0, Int(now.timeIntervalSince(item.time)))
    if t < 10 { return "刚刚" }
    if t < 60 { return "\(t)秒钟前" }
    if t < 3600 { return "\(t/60)分钟前" }
    if t < 86400 { return "\(t/3600)小时前" }
    return "\(t/86400)天前"
  }
  private var title: some View {
    Group {
      if let nameDraft {
        let font = NSFont.systemFont(ofSize: compact ? 13 : 15, weight: compact ? .semibold : .medium)
        let width = ceil((nameDraft as NSString).size(withAttributes: [.font: font]).width) + 6
        let available = shelf.panelHeight - 100 - (compact ? 40 : 72)
        let color: NSColor = compact ? swatch.map { $0.usesDarkText ? .black : .white } ?? .labelColor : .white
        InlineNameField(shelf: shelf, id: .clip(item.id), font: font, textColor: color)
          .id(shelf.nameSession)
          .frame(width: min(available, max(10, width)), height: compact ? 18 : 21)
      } else {
        Text(item.label).font(.system(size: compact ? 13 : 15, weight: .semibold)).lineLimit(1)
      }
    }.anchorPreference(key: CardTitleBounds.self, value: .bounds) { $0 }
  }
  private var age: some View {
    TimelineView(.periodic(from: item.time, by: 1)) { timeline in
      let value = elapsed(at: timeline.date)
      Text(compact ? value.replacingOccurrences(of: "前", with: "") : value)
    }
  }
  private var swatch: ClipColor? { item.kind == .color ? ClipColor(item.text) : nil }
  private var compactHeader: some View {
    HStack(spacing: 7) {
      title
      age.opacity(0.58).lineLimit(1)
    }.frame(maxWidth: .infinity, alignment: .leading).clipped()
      .padding(.leading, 12).padding(.trailing, 28)
      .overlay(alignment: .trailing) {
        if let icon = sourceIcon {
          Image(nsImage: icon).resizable().frame(width: 20, height: 20).padding(.trailing, 8)
        }
      }.font(.system(size: 13)).padding(.top, 3).frame(height: 31)
  }
  private func shortcutBadge(_ number: Int) -> some View {
    let dark = swatch.map { !$0.usesDarkText } ?? (appearance == .dark)
    let background = dark ? Color.black.opacity(0.5) : Color(.sRGB, red: 231/255, green: 231/255, blue: 233/255)
    return Text(String(number)).font(.system(size: 12, weight: .medium))
      .foregroundStyle(dark ? .white.opacity(0.6) : .black.opacity(0.5))
      .frame(width: 18, height: 18).background(background, in: Circle())
      .padding(8).allowsHitTesting(false).accessibilityHidden(true)
  }
  var body: some View {
    VStack(spacing: 0) {
      if compact {
        if swatch == nil { compactHeader }
      } else {
        VStack(alignment: .leading, spacing: 1) {
          title
          age.font(.system(size: 12)).opacity(0.82)
        }.foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 12).padding(.trailing, 60).frame(height: 48)
          .overlay(alignment: .trailing) {
            if let icon = sourceIcon {
              Image(nsImage: icon).resizable().interpolation(.high).frame(width: 69, height: 69).offset(x: 6)
            }
          }
          .clipped().background(tint)
      }
      ZStack {
        switch item.kind {
        case .image:
          if let image = library.image(item) { ImageCardBody(image: image, compact: compact) }
        case .color:
          if let swatch {
            ColorCardBody(color: swatch).overlay(alignment: .top) {
              if compact {
                compactHeader.foregroundStyle((swatch.usesDarkText ? Color.black : Color.white).opacity(0.85))
              }
            }
          }
        case .file:
          FileCardBody(paths: item.filePaths, compact: compact)
        case .link:
          LinkCardBody(item: item, thumbnail: library.thumbnailURL(item.id), compact: compact)
        default:
          VStack(alignment: .leading, spacing: 4) {
            (library.styledText(item).map { Text($0) }
              ?? Text(item.text.isEmpty ? item.kind.rawValue : String(item.text.prefix(1600))))
              .font(.system(size: 13)).foregroundStyle(Color(.sRGB, white: appearance == .dark ? 220/255 : 38/255)).frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
            if !compact {
              Text("\(item.text.utf16.count) 个字符").font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            }
          }.clipped().padding(.horizontal, 12).padding(.top, compact ? 5 : 10).padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appearance == .dark ? Color(.sRGB, white: 20/255) : Color(nsColor: .textBackgroundColor))
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.overlay(alignment: .bottomTrailing) {
      if let quick { shortcutBadge(quick) }
    }
  }
}

struct SettingsView: View {
  @ObservedObject var s: Shelf
  @ObservedObject var library: Library
  @FocusState private var sidebarFocused: Bool
  private var section: String { s.settingsSection }
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.displayScale) private var displayScale
  @AppStorage("days") var days = 30
  @AppStorage("plain") var plain = false
  @AppStorage("copyOnly") var copyOnly = false
  @AppStorage("sounds") var sounds = false
  @State var confirmShortcutReset = false
  @State private var storageBytes: Int64 = 0
  @State private var loginEnabled = SMAppService.mainApp.status == .enabled
  let sections = [
    ("通用", "gearshape"), ("智能", "sparkles"), ("隐私", "hand.raised"), ("键盘快捷键", "keyboard"),
  ]
  let durations = [1, 7, 30, 365, 0]
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        VStack(spacing: 0) {
          ForEach(sections, id: \.0) { title, icon in
            Button {
              s.settingsSection = title
              sidebarFocused = true
            } label: {
              HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 18)
                  .foregroundStyle(section == title ? Color.white : Color.accentColor)
                Text(title).fontWeight(.medium)
                Spacer()
                if title == "通用", !copyOnly, !AXIsProcessTrusted() {
                  Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.white, .red)
                }
              }
              .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
              .foregroundStyle(section == title ? Color.white : Color.primary)
              .background(section == title ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
          }
        }
        .focusable().focusEffectDisabled().focused($sidebarFocused)
        .onMoveCommand { direction in
          guard sidebarFocused, direction == .up || direction == .down,
                let index = sections.firstIndex(where: { $0.0 == section }) else { return }
          let next = index + (direction == .down ? 1 : -1)
          if sections.indices.contains(next) { s.settingsSection = sections[next].0 }
        }
        Spacer()
        Button {
          s.showHelp()
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "questionmark.circle").font(.system(size: 17, weight: .medium)).foregroundStyle(Color.accentColor)
            Text("帮助中心").fontWeight(.medium)
          }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.leading, 10).padding(.bottom, 10)
      }.padding(.horizontal, 10).padding(.top, 52).frame(width: 200)
        .background(colorScheme == .dark
          ? Color(.displayP3, red: 33/255, green: 40/255, blue: 49/255)
          : Color(.displayP3, red: 236/255, green: 237/255, blue: 238/255))
        .overlay(alignment: .trailing) { Color(nsColor: .separatorColor).frame(width: 1 / displayScale) }
      VStack(alignment: .leading, spacing: 0) {
        Text(section).font(.system(size: 16, weight: .semibold))
          .padding(.leading, 30).frame(height: 52)
        GeometryReader { viewport in
          ScrollView {
            VStack(alignment: .leading, spacing: 14) {
              switch section {
              case "通用": general
              case "智能": AgentSettings(bridge: s.agents)
              case "隐私": PrivacySettings(shelf: s)
              default: shortcuts
              }
              if !library.message.isEmpty { Text(library.message).font(.caption) }
            }.frame(width: max(0, viewport.size.width - 40), alignment: .leading)
              .padding(.leading, 20).padding(.bottom, 20)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(SettingsScrollTrack())
          }.scrollIndicators(.visible, axes: .vertical)
        }
      }.frame(maxWidth: .infinity).background(SettingsContentBackground())
    }.frame(width: 640, height: 586).ignoresSafeArea()
    .task(id: library.archive.entries.count) {
      let root = library.root
      storageBytes = await Task.detached(priority: .utility) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))) ?? []
        return files.reduce(Int64(0)) { size, url in
          let values = try? url.resourceValues(forKeys: keys)
          return size + Int64(values?.isRegularFile == true ? values?.fileSize ?? 0 : 0)
        }
      }.value
    }
  }
  func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 0, content: content)
      .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
      .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
  }
  func sectionTitle(_ text: String) -> some View {
    Text(text).font(.headline).padding(.leading, 10).padding(.top, 28).padding(.bottom, 10)
  }
  func destination(_ title: String, description: String, clipboard: Bool) -> some View {
    Button { copyOnly = clipboard } label: {
      HStack(alignment: .top, spacing: 5) {
        Circle().fill(copyOnly == clipboard ? Color.accentColor : Color.secondary.opacity(0.22))
          .frame(width: 16, height: 16).overlay {
            if copyOnly == clipboard { Circle().fill(.white).frame(width: 5, height: 5) }
          }
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
          Text(description).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(copyOnly == clipboard ? .isSelected : [])
  }
  var general: some View {
    VStack(alignment: .leading, spacing: 0) {
      group {
        HStack {
          Text("登录时打开")
          Spacer()
          Toggle("登录时打开", isOn: Binding(
          get: { loginEnabled },
          set: { value in
            do {
              if value { try SMAppService.mainApp.register() }
              else { try SMAppService.mainApp.unregister() }
            } catch { library.message = error.localizedDescription }
            loginEnabled = SMAppService.mainApp.status == .enabled
          })).labelsHidden().controlSize(.mini)
        }.frame(height: 36)
        Divider()
        HStack {
          Text("音效")
          Spacer()
          Toggle("音效", isOn: $sounds).labelsHidden().controlSize(.mini)
        }.frame(height: 36)
      }.toggleStyle(.switch)
      sectionTitle("粘贴项目")
      group {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 9) {
            destination("到当前活动应用", description: "将选定的项目直接粘贴到您当前正在使用的应用程序中。", clipboard: false)
            if !copyOnly && !AXIsProcessTrusted() {
              Button("允许设备控制和数据访问") { s.openAccess() }.padding(.leading, 20)
            }
            destination("到剪贴板", description: "将选定的项目复制到系统剪贴板，以便稍后手动粘贴。", clipboard: true)
          }
          PasteDestinationIllustration(clipboard: copyOnly).frame(width: 96, height: 64)
        }.padding(.vertical, 10)
        Divider()
        Toggle("始终以纯文本粘贴", isOn: $plain).frame(height: 36)
      }
      sectionTitle("保留历史")
      group {
        Slider(value: Binding(
          get: { Double(durations.firstIndex(of: days) ?? 2) },
          set: { applyDuration(durations[Int($0.rounded())]) }), in: 0...4, step: 1)
          .padding(.top, 10)
        HStack {
          ForEach(["天", "周", "个月", "年", "永久"], id: \.self) { name in
            if name != "天" { Spacer() }
            Text(name).font(.caption).foregroundStyle(.secondary)
          }
        }.padding(.bottom, 10)
        Divider()
        HStack {
          Text("您有 \(library.archive.entries.count) 个项目（\(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))）")
            .font(.system(size: 12)).foregroundStyle(.secondary)
          Spacer()
          Button("删除历史…") { erase() }
        }.frame(height: 42)
      }
    }
  }
  func applyDuration(_ value: Int) {
    guard value != days else { return }
    let cutoff = Date().addingTimeInterval(-Double(value) * 86400)
    if value > 0, library.archive.entries.contains(where: { $0.board == nil && $0.time < cutoff }) {
      let a = NSAlert()
      a.messageText = "缩短保留期限？"
      a.informativeText = "超出新期限的历史记录会被删除，固定的项目会保留。"
      a.addButton(withTitle: "取消")
      a.addButton(withTitle: "应用")
      guard a.runModal() == .alertSecondButtonReturn else { return }
    }
    days = value
    library.prune()
  }
  func erase() {
    let a = NSAlert()
    a.messageText = "清空历史记录？"
    a.informativeText = "已固定的项目会保留。"
    a.addButton(withTitle: "取消")
    a.addButton(withTitle: "清空")
    if a.runModal() == .alertSecondButtonReturn {
      library.remove(Set(library.archive.entries.filter(\.inHistory).map(\.id)), from: .history)
    }
  }

}


extension ShelfView {
  private var searchBox: some View {
    HStack(spacing: 5) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      if !s.searchTokens.isEmpty {
        ViewThatFits(in: .horizontal) {
          tokenStrip.fixedSize()
          ScrollViewReader { proxy in
            ScrollView(.horizontal) { tokenStrip }.scrollIndicators(.hidden)
              .onChange(of: s.searchTokens, initial: true) { _, tokens in
                if let last = tokens.last { proxy.scrollTo(last, anchor: .trailing) }
              }
          }
        }.frame(maxWidth: 250, alignment: .leading).fixedSize(horizontal: true, vertical: false)
      }
      ShelfSearch(s: s).frame(minWidth: 38, maxWidth: .infinity)
      if s.hasSearchTerms {
        Button { s.clearTerms() } label: { Image(systemName: "xmark.circle.fill") }
          .accessibilityLabel("关闭").foregroundStyle(.secondary)
      }
      SearchFilterButton(shelf: s).frame(width: 18, height: 34).offset(x: 1)
    }.padding(.horizontal, 9).frame(height: 34)
      .background(.primary.opacity(0.09), in: Capsule())
      .overlay {
        if s.inputFocused && !s.filters { Capsule().stroke(Color.accentColor.opacity(0.48), lineWidth: 3.5) }
      }
  }

  private var tokenStrip: some View {
    HStack(spacing: 3) {
      ForEach(s.searchTokens, id: \.self) { token in
        Button { s.toggleFilter(token) } label: {
          HStack(spacing: 3) { filterIcon(token); Text(token.label).lineLimit(1) }
            .padding(.horizontal, 6).frame(height: 20)
            .background(.primary.opacity(0.09), in: Capsule())
        }.accessibilityLabel("移除 " + token.label).id(token)
      }
    }
  }

  @ViewBuilder private func filterIcon(_ filter: SearchFilter) -> some View {
    switch filter {
    case let .board(id, _):
      let color = library.archive.boards.first { $0.id == id }?.color ?? 0
      Circle().fill(boardColors[color % boardColors.count]).frame(width: 12, height: 12)
    case let .source(id, _):
      if let icon = SourceAppearance.forApp(id).icon { Image(nsImage: icon).resizable().frame(width: 14, height: 14) }
      else { Image(systemName: filter.symbol) }
    default: Image(systemName: filter.symbol).font(.system(size: 12))
    }
  }

  var filterPopover: some View {
    let options = s.searchOptions
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        ForEach(SearchFilter.Group.allCases, id: \.self) { group in
          let choices = options.filter { $0.group == group }
          if !choices.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
              Text(group.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
              LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
                ForEach(choices, id: \.self) { filter in
                  Button { s.toggleFilter(filter) } label: {
                    HStack(spacing: 5) {
                      filterIcon(filter).frame(width: 14)
                      Text(filter.label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.horizontal, 10).frame(height: 28)
                      .background(s.searchTokens.contains(filter) ? Color.accentColor.opacity(0.22) : .primary.opacity(0.06), in: Capsule())
                  }.buttonStyle(.plain)
                    .accessibilityLabel(filter.label).accessibilityAddTraits(s.searchTokens.contains(filter) ? .isSelected : [])
                }
              }
            }
          }
        }
      }.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 16)
    }.contentMargins(.vertical, 24, for: .scrollIndicators)
      .font(.system(size: 13)).frame(width: 440, height: 320)
  }
}
