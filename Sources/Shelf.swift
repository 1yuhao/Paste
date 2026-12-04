import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import QuickLookUI
import SwiftUI

let boardColors: [Color] = [
  .red, .orange, Color(.sRGB, red: 242 / 255, green: 182 / 255, blue: 3 / 255),
  .green, .blue, .purple, .pink, Color(nsColor: .systemGray),
]

final class Shelf: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate,
  QLPreviewPanelDataSource
{
  let library: Library
  lazy var agents = AgentBridge(library: library)
  enum NameTarget: Equatable { case board(UUID), clip(UUID) }
  @Published var editingName: NameTarget?
  private(set) var nameSession = UUID()
  @Published var nameDraft = ""
  @Published var board: UUID?
  @Published var ids = Set<UUID>()
  @Published var cursor: UUID?
  @Published var query = ""
  @Published var searchOpen = false
  @Published var inputFocused = false
  @Published var searchTokens: [SearchFilter] = []
  var hasSearchTerms: Bool { !query.isEmpty || !searchTokens.isEmpty }
  @Published var quick = false
  @Published var suggestionIndex: Int?
  var searchOptions: [SearchFilter] {
    var options = [ClipKind.other, .image, .color, .file, .link, .text].map(SearchFilter.kind)
    var seen = Set<String>()
    for row in library.archive.entries where !row.appID.isEmpty && seen.insert(row.appID).inserted {
      options.append(.source(row.appID, row.appName))
    }
    options += library.archive.boards.map { .board($0.id, $0.name) }
    options += SearchDate.allCases.map(SearchFilter.date)
    options.append(.thisMac)
    return options
  }
  var filterSuggestions: [SearchFilter] {
    guard editingSearch, !filters, let last = query.last, !last.isWhitespace,
      let word = query.split(whereSeparator: \.isWhitespace).last else { return [] }
    return Array(searchOptions.filter {
      !searchTokens.contains($0) && [$0.label, $0.localName].contains { $0.localizedCaseInsensitiveContains(String(word)) }
    }.prefix(5))
  }
  func updateQuery(_ text: String) {
    query = text
    searchField?.stringValue = text
    if let editor = searchField?.currentEditor() as? NSTextView {
      editor.string = text
      editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
    }
    suggestionIndex = nil
  }
  func clearTerms() {
    searchTokens = []
    updateQuery("")
    inputFocused = true
    selectFirst()
  }
  func toggleFilter(_ filter: SearchFilter) {
    if let index = searchTokens.firstIndex(of: filter) { searchTokens.remove(at: index) }
    else { searchTokens.append(filter) }
    filters = false
    inputFocused = true
    suggestionIndex = nil
    selectFirst()
  }
  func applySuggestion(_ filter: SearchFilter) {
    updateQuery(query.split(whereSeparator: \.isWhitespace).dropLast().joined(separator: " "))
    toggleFilter(filter)
  }
  @Published var filters = false
  @Published var queue = StackQueue() { didSet { sizeStack() } }
  @Published var panelHeight: CGFloat = 332
  var panel: ShelfPanel!
  private var panelDisplayNumber: NSNumber?
  var stackPanel: NSPanel?
  var settingsWindow: NSWindow?
  @Published var settingsSection = "通用"
  private var pauseObservation: AnyCancellable?
  var welcomeWindow: NSWindow?
  @Published var itemPreview: ItemPreview?
  var previewURL: URL?
  var target: NSRunningApplication?
  var keyboardMonitor: Any?
  var stackKeys: [EventHotKeyRef] = []
  enum StackSelection { case first, all, entry(UUID) }
  var stackRequests: [(NSRunningApplication, StackSelection)] = []
  var stackSession = UUID()
  var stackBusy = false
  @Published var recordingShortcut: Int?
  var shortcutRecorder: Any?
  var refKeys: [EventHotKeyRef] = []
  var status: NSStatusItem!
  var showingModal = false
  var clipEditor: ClipEditorPanel?
  @Published var stackReverse = UserDefaults.standard.bool(forKey: "stackReverse") {
    didSet { UserDefaults.standard.set(stackReverse, forKey: "stackReverse") }
  }
  @Published var stackPlain = UserDefaults.standard.bool(forKey: "stackPlain") {
    didSet { UserDefaults.standard.set(stackPlain, forKey: "stackPlain") }
  }
  private var neighborAfterDeletion: UUID?
  var anchor: UUID?
  var resizeOrigin: CGFloat?
  weak var searchField: NSTextField?
  var pendingSearchEvents: [NSEvent] = []
  var editingSearch: Bool { searchOpen && inputFocused }
  private let frontmostApplication: () -> NSRunningApplication?
  private let sendCommandKey: (CGKeyCode, NSRunningApplication) -> Void
  init(_ library: Library,
       frontmostApplication: @escaping () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
       sendCommandKey: @escaping (CGKeyCode, NSRunningApplication) -> Void = Shelf.postCommandKey) {
    self.library = library
    self.frontmostApplication = frontmostApplication
    self.sendCommandKey = sendCommandKey
  }
  private enum CardList: Equatable {
    case history, pinboard(UUID), search(String, [SearchFilter], Locale)
  }
  private var cachedList: (revision: UInt64, list: CardList, rows: [Clip])?
  var results: [Clip] {
    let list: CardList = searchOpen
      ? .search(query, searchTokens.filter { $0.group != .date }, .current)
      : board.map(CardList.pinboard) ?? .history
    let rows: [Clip]
    if let cachedList, cachedList.revision == library.archiveRevision, cachedList.list == list {
      rows = cachedList.rows
    } else {
      let archive = library.archive
      switch list {
      case .history:
        rows = archive.entries.filter(\.inHistory)
      case let .pinboard(id):
        let order = Dictionary(uniqueKeysWithValues: archive.boardOrder.enumerated().map { ($1, $0) })
        rows = archive.entries.filter { $0.board == id }.sorted {
          order[$0.id, default: Int.max] < order[$1.id, default: Int.max]
        }
      case let .search(query, filters, _):
        rows = SearchFilter.results(in: archive.entries, query: query, filters: filters)
      }
      cachedList = (library.archiveRevision, list, rows)
    }
    // Relative dates can change at midnight while the panel stays open.
    if searchOpen {
      let dates = searchTokens.filter { $0.group == .date }
      if !dates.isEmpty { return SearchFilter.results(in: rows, query: "", filters: dates) }
    }
    return rows
  }
  var selected: [Clip] { results.filter { ids.contains($0.id) } }
  func select(_ id: UUID?, extend: Bool = false, toggle: Bool = false) {
    if let itemPreview, id != itemPreview.id { self.itemPreview = nil }
    guard let id else {
      ids = []
      cursor = nil
      anchor = nil
      return
    }
    if extend, let anchor, let a = results.firstIndex(where: { $0.id == anchor }),
      let b = results.firstIndex(where: { $0.id == id })
    {
      ids = Set(results[min(a, b)...max(a, b)].map(\.id))
    } else if toggle {
      if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
      anchor = id
    } else {
      ids = [id]
      anchor = id
    }
    cursor = id
  }
  func selectFirst() { select(results.first?.id) }
  func reconcileSearchSelection(_ visibleIDs: [UUID]) {
    guard searchOpen else { return }
    let visible = Set(visibleIDs)
    let remaining = ids.intersection(visible)
    if let cursor, visible.contains(cursor) {
      if remaining != ids { ids = remaining }
      if let anchor, !visible.contains(anchor) { self.anchor = cursor }
    } else if let next = visibleIDs.first(where: remaining.contains) {
      ids = remaining
      cursor = next
      if anchor.map(visible.contains) != true { anchor = next }
    } else {
      select(visibleIDs.first)
    }
  }
  func move(_ distance: Int, extend: Bool = false) {
    let rows = results
    guard !rows.isEmpty else { return }
    let i = rows.firstIndex(where: { $0.id == cursor }) ?? 0
    select(rows[max(0, min(rows.count - 1, i + distance))].id, extend: extend)
  }
  func switchBoard(_ next: UUID?) {
    finishName()
    board = next
    endSearch()
    selectFirst()
  }
  func endSearch() {
    pendingSearchEvents = []
    suggestionIndex = nil
    searchOpen = false
    inputFocused = false
    filters = false
    query = ""
    searchTokens = []
  }
  func deliverSearchEvents() {
    guard let editor = searchField?.currentEditor() as? NSTextView else { return }
    let events = pendingSearchEvents
    pendingSearchEvents.removeAll()
    for event in events { editor.interpretKeyEvents([event]) }
  }
  func beginSearch(_ initial: String = "") {
    searchOpen = true
    inputFocused = true
    if !initial.isEmpty { query = initial }
    selectFirst()
  }
  func focusResults() {
    if inputFocused { inputFocused = false }
    if searchField?.currentEditor() != nil { panel.makeFirstResponder(nil) }
  }
  func position(height: CGFloat, on display: NSScreen? = nil) {
    guard let screen = display ?? panel.screen ?? NSScreen.main else { return }
    panelDisplayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    let h = min(screen.frame.height, max(252, min(412, height.rounded())))
    panelHeight = h
    panel.setFrame(
      NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: h),
      display: true)
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    guard panel?.isPresented == true, let panelDisplayNumber else { return }
    if let screen = NSScreen.screens.first(where: {
      $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber == panelDisplayNumber
    }) {
      position(height: panelHeight, on: screen)
    } else {
      hide()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if panel?.isPresented == true {
      panel.makeKeyAndOrderFront(nil)
      return true
    }
    if settingsWindow?.isVisible == true {
      settingsWindow?.makeKeyAndOrderFront(nil)
    } else {
      show()
    }
    return true
  }
  func applicationWillTerminate(_ notification: Notification) { clearPreview() }
  func clearPreview() {
    if let temporaryPreview { try? FileManager.default.removeItem(at: temporaryPreview) }
    temporaryPreview = nil
  }
  var temporaryPreview: URL?
  private func installEditMenu() {
    let main = NSMenu()
    let application = NSMenuItem()
    application.submenu = applicationMenu()
    main.addItem(application)
    let file = NSMenuItem()
    file.submenu = NSMenu(title: "文件")
    file.submenu?.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    main.addItem(file)
    let edit = NSMenu(title: "编辑")
    for (label, action, key) in [
      ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
      ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: label, action: Selector(action), keyEquivalent: key)
    }
    let item = NSMenuItem()
    item.submenu = edit
    main.addItem(item)
    NSApp.mainMenu = main
  }
  func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
    guard window === panel, editingName == nil, !editingSearch else { return nil }
    return library.cardUndo
  }
  func deleteSelection(_ requested: Set<UUID>) {
    let ids = requested.intersection(results.map(\.id))
    guard !ids.isEmpty else { return }
    if ids.count > 1 {
      showingModal = true
      let alert = NSAlert()
      alert.messageText = "删除 \(ids.count) 个项目？"
      alert.informativeText = ""
      alert.addButton(withTitle: "删除").hasDestructiveAction = true
      alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
      let response = alert.runModal()
      showingModal = false
      panel.makeKeyAndOrderFront(nil)
      guard response == .alertFirstButtonReturn else { return }
    }
    library.deleteCards(ids, from: searchOpen ? .everywhere : board == nil ? .history : .pinboard)
  }
  func launch() {
    library.didDeleteBoard = { [weak self] deleted, neighbor in
      if let self, self.board == deleted { self.switchBoard(neighbor) }
    }
    library.willChangeCardLocations = { [weak self] removing in
      guard let self else { return }
      let rows = self.results
      guard let first = rows.firstIndex(where: { removing.contains($0.id) }) else { return }
      self.neighborAfterDeletion = rows[first...].first { !removing.contains($0.id) }?.id
        ?? rows[..<first].last?.id
    }
    library.didChangeCardLocations = { [weak self] in
      guard let self else { return }
      defer { self.neighborAfterDeletion = nil }
      let visible = Set(self.results.map(\.id))
      if let cursor = self.cursor, visible.contains(cursor) {
        self.ids.formIntersection(visible)
      } else if let next = self.neighborAfterDeletion, visible.contains(next) {
        self.select(next)
      } else { self.selectFirst() }
    }
    installEditMenu()
    panel = ShelfPanel(
      contentRect: .zero, styleMask: [.borderless, .fullSizeContentView], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.sharingType = UserDefaults.standard.bool(forKey: "showDuringSharing") ? .readOnly : .none
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.delegate = self
    panel.installContent(NSHostingView(rootView: ShelfView(s: self, library: library)))
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Paste")
    status.button?.action = #selector(statusClick)
    status.button?.target = self
    status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    pauseObservation = library.$pauseDeadline.sink { [weak self] deadline in
      self?.updatePausePresentation(deadline: deadline)
    }
    keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) {
      [weak self] e in
      guard let self else { return e }
      if let editor = self.clipEditor as? ClipColorEditor, e.type == .keyDown,
         e.window === NSColorPanel.shared {
        let modifiers = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, e.keyCode == 53 { editor.cancelOperation(nil); return nil }
        if modifiers == .command, e.charactersIgnoringModifiers?.lowercased() == "s" {
          _ = editor.performKeyEquivalent(with: e)
          return nil
        }
      }
      guard !self.showingModal else { return e }
      if let id = self.itemPreview?.id {
        if e.type == .keyDown {
          let modifiers = e.modifierFlags.intersection([.command, .option, .control, .shift])
          if modifiers.isEmpty && [49, 53].contains(e.keyCode) { self.itemPreview = nil; return nil }
          if modifiers == .command, e.charactersIgnoringModifiers?.lowercased() == "e",
             let item = self.library.archive.entries.first(where: { $0.id == id }), item.kind != .file {
            self.editPreviewItem(item)
            return nil
          }
        }
        return e
      }
      if QLPreviewPanel.sharedPreviewPanelExists(), let preview = QLPreviewPanel.shared(), preview.isKeyWindow {
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           e.charactersIgnoringModifiers?.lowercased() == "e", let clip = self.selected.first,
           [.text, .link, .color, .image].contains(clip.kind) {
          preview.close()
          self.edit(clip)
          return nil
        }
        return e
      }
      guard self.panel.isPresented, self.panel.isKeyWindow else { return e }
      if e.type == .flagsChanged {
        self.quick = e.modifierFlags.contains(PasteModifierSetting.quick.flag)
        return e
      }
      return self.handle(e) ? nil : e
    }
    installHotkeyHandler()
    refreshGlobalKeys()
    library.didCapture = { [weak self] item in
      guard let self else { return }
      if self.stackPanel?.isVisible == true {
        self.queue.add([item.id], before: self.stackReverse ? nil : self.queue.entries.first?.id)
      }
      if self.panel.isPresented && !self.searchOpen && self.board == nil { self.selectFirst() }
    }
    NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: nil, queue: .main
    ) { [weak self] note in
      if note.object is QLPreviewPanel { self?.clearPreview() }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      guard let self, !self.panel.isPresented,
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        app.activationPolicy == .regular,
        app.processIdentifier != ProcessInfo.processInfo.processIdentifier
      else { return }
      self.target = app
    }
    agents.resumeIfEnabled()
    library.start()
  }
  func installHotkeyHandler() {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, ctx in
        guard let event, let ctx else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == Shelf.hotkeySignature
        else { return OSStatus(eventNotHandledErr) }
        let s = Unmanaged<Shelf>.fromOpaque(ctx).takeUnretainedValue()
        switch key.id {
        case 1: s.toggle()
        case 2: s.startStack()
        case 5, 6: s.enqueueStackPaste(key.id == 6 ? .all : .first)
        default: return OSStatus(eventNotHandledErr)
        }
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
  }
  static let hotkeySignature: OSType = 0x5348_4C46
  @objc func statusClick() {
    if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
      applicationMenu(includeShow: true).popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: status.button)
    } else {
      toggle(on: NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
    }
  }
  func toggle(on screen: NSScreen? = nil) { panel.isPresented ? hide() : show(on: screen) }
  private func workingScreen(for app: NSRunningApplication?) -> NSScreen? {
    let screens = NSScreen.screens
    guard let primary = screens.first, screens.count > 1 else { return screens.first }
    let pointerScreen = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
    guard let pid = app?.processIdentifier, pid != ProcessInfo.processInfo.processIdentifier,
          let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return pointerScreen }
    for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid
      && window[kCGWindowLayer as String] as? Int == 0 {
      guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
            var frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { continue }
      // WindowServer measures y downwards from the top of the primary display.
      frame.origin.y = primary.frame.maxY - frame.maxY
      var largestArea: CGFloat = 0
      var display: NSScreen?
      for screen in screens {
        let overlap = screen.frame.intersection(frame)
        let area = overlap.width * overlap.height
        if area > largestArea {
          largestArea = area
          display = screen
        }
      }
      if let display { return display }
    }
    return pointerScreen
  }
  func show(on display: NSScreen? = nil) {
    if let welcomeWindow {
      NSApp.activate(ignoringOtherApps: true)
      welcomeWindow.makeKeyAndOrderFront(nil)
      return
    }
    if let clipEditor { clipEditor.makeKeyAndOrderFront(nil); return }
    let app = frontmostApplication()
    if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { target = app }
    guard let screen = display ?? workingScreen(for: app) else { return }
    let h = UserDefaults.standard.double(forKey: "height")
    position(height: h > 0 ? h : 332, on: screen)
    quick = false
    endSearch()
    selectFirst()
    NSApp.activate(ignoringOtherApps: true)
    panel.presentShelf()
  }
  func hide() {
    itemPreview = nil
    finishName()
    let wasKey = panel.isKeyWindow
    panel.dismissShelf()
    quick = false
    filters = false
    if wasKey, let target, !target.isTerminated { target.activate(options: []) }
  }
  func windowDidResignKey(_ notification: Notification) {
    guard panel.isPresented, !showingModal else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.panel.isPresented, !self.panel.isKeyWindow, !self.showingModal, !self.filters,
        self.itemPreview == nil,
        !(QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible)
      else { return }
      self.hide()
    }
  }
  func doubleClick(_ item: Clip, modifiers: NSEvent.ModifierFlags) {
    select(item.id)
    paste([item], plain: modifiers.contains(PasteModifierSetting.plain.flag))
  }
  func paste(_ items: [Clip], plain: Bool = false, copyOnly: Bool = false) {
    let usePlainText = !copyOnly && (plain || UserDefaults.standard.bool(forKey: "plain"))
    guard library.write(items, plain: usePlainText) else {
      return
    }
    if UserDefaults.standard.bool(forKey: "sounds") { NSSound(named: "Pop")?.play() }
    hide()
    guard !copyOnly, !UserDefaults.standard.bool(forKey: "copyOnly"), let target,
      !target.isTerminated
    else { return }
    target.activate(options: [])
    guard AXIsProcessTrusted() else {
      if !UserDefaults.standard.bool(forKey: "accessExplained") {
        UserDefaults.standard.set(true, forKey: "accessExplained")
        let a = NSAlert()
        a.messageText = "内容已拷贝"
        a.informativeText = "回到原应用按 ⌘V 即可粘贴。要在原光标处直接粘贴，请为 Paste 开启辅助功能权限。"
        a.addButton(withTitle: "知道了")
        a.addButton(withTitle: "打开系统设置")
        if a.runModal() == .alertSecondButtonReturn { openAccess() }
      }
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
      guard self.frontmostApplication()?.processIdentifier == target.processIdentifier
      else { return }
      self.sendCommandKey(9, target)
    }
  }
  static func postCommandKey(_ code: CGKeyCode, _ app: NSRunningApplication) {
    for down in [true, false] {
      let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
      event?.flags = .maskCommand
      event?.postToPid(app.processIdentifier)
    }
  }
  func openAccess() {
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(prompt)
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  }
  func handle(_ e: NSEvent) -> Bool {
    let cmd = e.modifierFlags.contains(.command)
    let shift = e.modifierFlags.contains(.shift)
    let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
    if editingName != nil {
      if let view = panel.firstResponder as? NSTextView, view.hasMarkedText() { return false }
      switch e.keyCode {
      case 53:
        if case .clip = editingName {
          editingName = nil
          panel.makeFirstResponder(nil)
        } else { hide() }
        return true
      case 36, 76, 48:
        finishName()
        panel.makeFirstResponder(nil)
        return true
      default: return false
      }
    }
    if editingSearch, let tv = panel.firstResponder as? NSTextView, tv.hasMarkedText() {
      return false
    }
    if editingSearch, !cmd, e.keyCode == 51, let token = searchTokens.last,
      let editor = searchField?.currentEditor() as? NSTextView,
      editor.selectedRange() == NSRange(location: 0, length: 0), !editor.hasMarkedText() {
      toggleFilter(token)
      return true
    }
    if editingSearch, !cmd, [125, 126, 36, 76].contains(e.keyCode) {
      let suggestions = filterSuggestions
      if !suggestions.isEmpty {
        if [125, 126].contains(e.keyCode) {
          let step = e.keyCode == 125 ? 1 : -1
          let start = suggestionIndex ?? (step == 1 ? -1 : 0)
          suggestionIndex = (start + step + suggestions.count) % suggestions.count
          return true
        }
        if let index = suggestionIndex, suggestions.indices.contains(index) {
          applySuggestion(suggestions[index])
          return true
        }
      }
    }
    if Shortcut.load(1)?.matches(e) == true {
      hide()
      return true
    }
    if Shortcut.load(2)?.matches(e) == true {
      startStack()
      return true
    }
    if e.keyCode == 53 {
      if filters {
        filters = false
      } else if searchOpen && hasSearchTerms {
        clearTerms()
      } else if searchOpen {
        endSearch()
        selectFirst()
      } else {
        hide()
      }
      return true
    }
    let plain = e.modifierFlags.contains(PasteModifierSetting.plain.flag)
    if e.modifierFlags.contains(PasteModifierSetting.quick.flag),
      let n = Int(chars) ?? e.characters(byApplyingModifiers: []).flatMap(Int.init),
      (1...9).contains(n), results.count >= n
    {
      paste([results[n - 1]], plain: plain)
      return true
    }
    if !editingSearch, let direction = [3, 4].first(where: { Shortcut.load($0)?.matches(e) == true }) {
      let boards: [UUID?] = [nil] + library.archive.boards.map { Optional($0.id) }
      let i = boards.firstIndex(of: board) ?? 0
      switchBoard(boards[(i + boards.count + (direction == 3 ? 1 : -1)) % boards.count])
      return true
    }
    if cmd {
      switch chars {
      case "f":
        if searchOpen { filters.toggle() } else { beginSearch() }
        return true
      case ",":
        settings()
        return true
      case "n":
        shift ? newBoard() : edit(nil)
        return true
      case "t":
        pause()
        return true
      default: break
      }
      if editingSearch { return false }
      switch chars {
      case "z":
        let undo = library.cardUndo
        if shift && undo.canRedo { undo.redo(); return true }
        if !shift && undo.canUndo { undo.undo(); return true }
        return false
      case "a":
        ids = Set(results.map(\.id))
        return true
      case "c":
        paste(selected, copyOnly: true)
        return true
      case "r":
        rename()
        return true
      case "e":
        edit(selected.first)
        return true
      case "o":
        if let item = selected.first { openItem(item) }
        return true
      case "g":
        let rows = selected
        if rows.count == 1, let item = rows.first, let destination = revealDestinations(for: item).first {
          reveal(item, in: destination.id)
        }
        return true
      default: break
      }
      if [125, 126].contains(e.keyCode) {
        select(e.keyCode == 126 ? results.first?.id : results.last?.id)
        return true
      }
    }
    switch e.keyCode {
    case 36, 76:
      if editingSearch {
        focusResults()
        selectFirst()
      } else {
        paste(selected, plain: plain)
      }
      return true
    case 48:
      if searchOpen {
        if inputFocused { focusResults() } else { inputFocused = true }
      }
      return searchOpen
    default: break
    }
    if editingSearch {
      if !cmd && (searchField?.currentEditor() == nil || !pendingSearchEvents.isEmpty) {
        pendingSearchEvents.append(e)
        deliverSearchEvents()
        return true
      }
      return false
    }
    switch e.keyCode {
    case 123, 124:
      move(e.keyCode == 123 ? -1 : 1, extend: shift)
      return true
    case 49:
      preview()
      return true
    case 51, 117:
      deleteSelection(ids)
      return true
    default:
      if !cmd, !e.modifierFlags.contains(.control), let chars = e.characters, !chars.isEmpty,
        chars.unicodeScalars.allSatisfy({
          !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700
        })
      {
        pendingSearchEvents.append(e)
        beginSearch()
        return true
      }
    }
    return false
  }
  func revealFiles(_ item: Clip) {
    let urls = item.filePaths.map { URL(fileURLWithPath: $0) }
    hide()
    NSWorkspace.shared.activateFileViewerSelecting(urls)
  }
  func openItem(_ item: Clip) {
    if item.kind == .file {
      for path in item.filePaths { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }
    if item.kind == .link, let url = URL(string: item.text) { NSWorkspace.shared.open(url) }
  }
  func preview() {
    guard let clip = selected.first else { return }
    let screen = panel.screen ?? NSScreen.main
    if clip.kind == .file {
      itemPreview = ItemPreview(file: library.fileForPreview(clip), screen: screen)
      return
    }
    if clip.kind == .color, let color = ClipColor(clip.text) {
      itemPreview = ItemPreview(id: clip.id, color: color, screen: screen)
      return
    }
    if clip.kind == .image, let image = library.image(clip) {
      itemPreview = ItemPreview(id: clip.id, image: image, screen: screen)
      return
    }
    guard let raw = library.formats(clip.id)?.first else { return }
    if clip.kind == .text {
      itemPreview = ItemPreview(id: clip.id, text: Library.displayText(clip, formats: raw), screen: screen)
      return
    }
    if clip.kind == .link, let url = URL(string: clip.text) {
      itemPreview = ItemPreview(id: clip.id, link: url, screen: screen)
      return
    }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Shelf-Preview-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file: (Data, String)
      if let d = Library.bitmap(raw), let image = NSImage(data: d)?.tiffRepresentation {
        file = (image, "tiff")
      } else if let d = raw[NSPasteboard.PasteboardType.rtfd.rawValue],
                let rich = NSAttributedString(rtfd: d, documentAttributes: nil),
                let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [:]) {
        file = (rtf, "rtf")
      } else if let d = raw[NSPasteboard.PasteboardType.rtf.rawValue] {
        file = (d, "rtf")
      } else {
        file = (Data(clip.text.utf8), "txt")
      }
      let u = tmp.appendingPathComponent(clip.id.uuidString).appendingPathExtension(file.1)
      if temporaryPreview != u { clearPreview() }
      try file.0.write(to: u, options: .atomic)
      temporaryPreview = u
      previewURL = u
      let q = QLPreviewPanel.shared()!
      q.dataSource = self
      q.reloadData()
      q.makeKeyAndOrderFront(nil)
    } catch { library.message = error.localizedDescription }
  }
  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
    previewURL as NSURL?
  }
  func rename() {
    guard let clip = selected.first else { return }
    beginName(.clip(clip.id), name: clip.label)
  }
  func revealDestinations(for item: Clip) -> [(id: UUID?, name: String)] {
    var lists: [(id: UUID?, name: String)] = []
    if item.inHistory && (searchOpen || board != nil) { lists.append((nil, "剪贴板")) }
    if let pin = library.archive.boards.first(where: { $0.id == item.board }), searchOpen || pin.id != board {
      lists.append((pin.id, pin.name))
    }
    return lists
  }
  func reveal(_ item: Clip, in destination: UUID?) {
    guard let current = library.archive.entries.first(where: { $0.id == item.id }),
      destination.map({ current.board == $0 }) ?? current.inHistory else { return }
    switchBoard(destination)
    select(item.id)
  }
  func editPreviewItem(_ item: Clip) {
    itemPreview = nil
    edit(item)
  }
  func edit(_ item: Clip?) {
    if let clipEditor { clipEditor.makeKeyAndOrderFront(nil); return }
    let onClose: () -> Void = { [weak self] in
      guard let self else { return }
      self.clipEditor = nil
      self.showingModal = false
      self.panel.makeKeyAndOrderFront(nil)
    }
    let editor: ClipEditorPanel
    if let item, item.kind == .color, let color = ClipColor(item.text) {
      editor = ClipColorEditor(color: color, onSave: { [weak self] value in
        self?.library.saveColor(value, replacing: item) ?? false
      }, onClose: onClose)
    } else if let item, item.kind == .link {
      editor = ClipTextEditor(initial: NSAttributedString(string: item.text,
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]),
        editingLink: true, onSave: { [weak self] value in
          self?.library.saveLink(value.string, replacing: item) ?? false
        }, onClose: onClose)
    } else if let item, item.kind == .image {
      guard let formats = library.formats(item.id)?.first, let data = Library.bitmap(formats),
        let image = NSBitmapImageRep(data: data)?.cgImage else { return }
      editor = ClipImageEditor(image: image, onSave: { [weak self] output in
        self?.library.saveImage(output, replacing: item) ?? false
      }, onClose: onClose)
    } else {
      var initial: NSAttributedString?
      if let item {
        guard [.text, .link, .color].contains(item.kind),
          let data = library.formats(item.id)?.first else { return }
        initial = Library.displayText(item, formats: data)
      }
      let destination = board
      editor = ClipTextEditor(initial: initial, onSave: { [weak self] value in
        guard let self else { return false }
        do {
          guard let result = try self.library.saveText(value, replacing: item, board: destination) else { return false }
          self.select(result.id)
          return true
        } catch {
          self.library.message = error.localizedDescription
          return false
        }
      }, onClose: onClose)
    }
    finishName()
    if let item { select(item.id) }
    showingModal = true
    panel.orderOut(nil)
    clipEditor = editor
    editor.center()
    if item?.kind == .text, let screen = editor.screen {
      let offset = editor.frame.offsetBy(dx: 30, dy: -30)
      editor.setFrame(editor.constrainFrameRect(offset, to: screen), display: false)
    }
    editor.makeKeyAndOrderFront(nil)
  }
  func newBoard(pinning ids: [UUID] = []) {
    finishName()
    endSearch()
    let colors = [5, 4, 3, 1, 6, 2, 0]
    let color = colors[max(0, library.archive.boards.count - 1) % colors.count]
    let b = Board(name: "未命名", color: color)
    library.update { $0.boards.append(b) }
    guard library.archive.boards.contains(where: { $0.id == b.id }) else { return }
    if !ids.isEmpty { library.pin(ids, to: b.id) }
    beginBoardName(b)
  }
  func beginBoardName(_ board: Board) {
    beginName(.board(board.id), name: board.name)
  }
  private func beginName(_ target: NameTarget, name: String) {
    finishName()
    nameSession = UUID()
    nameDraft = name
    editingName = target
  }
  func finishName() {
    guard let target = editingName else { return }
    editingName = nil
    let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    switch target {
    case .board(let id):
      guard !name.isEmpty, let current = library.archive.boards.first(where: { $0.id == id }), current.name != name else { return }
      library.update { archive in
        if let index = archive.boards.firstIndex(where: { $0.id == id }) { archive.boards[index].name = name }
      }
    case .clip(let id):
      guard let current = library.archive.entries.first(where: { $0.id == id }), current.label != name else { return }
      library.renameCard(id, to: name)
    }
  }
  @objc func openShelf() { show() }
  @objc func openSettings() { settings() }
  @objc func pause() {
    if library.paused { library.resume() }
    else { library.pause(until: .distantFuture) }
  }
  func showHelp() {
    guard let help = Bundle.main.url(forResource: "帮助", withExtension: "html") else { return }
    NSWorkspace.shared.open(help)
  }
  func settings() {
    hide()
    if settingsWindow == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 640, height: 586), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      w.titlebarAppearsTransparent = true
      w.titlebarSeparatorStyle = .none
      w.titleVisibility = .hidden
      w.title = "Paste 设置"
      w.toolbar = NSToolbar(identifier: "settings")
      w.toolbarStyle = .unified
      w.isReleasedWhenClosed = false
      let host = NSHostingView(rootView: SettingsView(s: self, library: library))
      host.safeAreaRegions = []
      w.contentView = host
      w.setFrame(NSRect(x: 0, y: 0, width: 640, height: 586), display: false)
      w.center()
      settingsWindow = w
    }
    NSApp.activate(ignoringOtherApps: true)
    settingsWindow?.makeKeyAndOrderFront(nil)
  }
  private static let stackShortcutConflict = "Stack 的粘贴快捷键已被占用。"
  private func registerStackKeys() -> Bool {
    guard stackKeys.isEmpty else { return true }
    var acquired: [EventHotKeyRef] = []
    for (id, mods) in [(5, cmdKey), (6, cmdKey | optionKey | controlKey)] {
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        UInt32(kVK_ANSI_V), UInt32(mods), EventHotKeyID(signature: Shelf.hotkeySignature, id: UInt32(id)),
        GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
      guard status == noErr, let ref else {
        for key in acquired { UnregisterEventHotKey(key) }
        library.message = Self.stackShortcutConflict
        return false
      }
      acquired.append(ref)
    }
    stackKeys = acquired
    if library.message == Self.stackShortcutConflict { library.message = "" }
    return true
  }
  private static let stackFrameName = "ClipboardShelfStack"

  func startStack() {
    guard AXIsProcessTrusted() else {
      library.message = "Stack 需要辅助功能权限。请在设置中允许 Paste 直接粘贴。"
      settings()
      return
    }
    let fromShelf = panel.isPresented
    guard registerStackKeys() else {
      if !fromShelf { show() }
      return
    }
    let picks = fromShelf ? selected.map(\.id) : []
    if !fromShelf { target = frontmostApplication() }
    hide()
    if stackPanel == nil {
      let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 108),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      w.isFloatingPanel = true
      w.level = .floating
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      w.hidesOnDeactivate = false
      w.isReleasedWhenClosed = false
      w.backgroundColor = .clear
      w.isOpaque = false
      w.hasShadow = true
      w.title = "Stack"
      w.contentView = StackHost(rootView: StackView(s: self, library: library), shelf: self)
      NotificationCenter.default.addObserver(
        forName: NSWindow.willCloseNotification, object: w, queue: .main
      ) { [weak self] _ in self?.endStack() }
      NotificationCenter.default.addObserver(
        forName: NSWindow.didMoveNotification, object: w, queue: .main
      ) { [weak w] _ in
        guard let w, w.isVisible else { return }
        w.saveFrame(usingName: Self.stackFrameName)
      }
      stackPanel = w
    }
    if let window = stackPanel, !window.isVisible,
       !window.setFrameUsingName(Self.stackFrameName, force: true) {
      let pointer = NSEvent.mouseLocation
      let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
      if let frame = screen?.visibleFrame {
        window.setFrameTopLeftPoint(NSPoint(
          x: max(frame.minX, min(pointer.x + 12, frame.maxX - 240)),
          y: min(frame.maxY, max(pointer.y + 12, frame.minY + 160))))
      }
    }
    queue.add(picks)
    stackPanel?.orderFrontRegardless()
    if !fromShelf, let target { sendCommandKey(8, target) }
  }
  func stackClip(_ row: StackEntry) -> Clip? { library.archive.entries.first { $0.id == row.clipID } }
  func sizeStack() {
    guard let window = stackPanel else { return }
    let heights = queue.entries.compactMap { stackClip($0).map(StackRow.height) }
    let contentHeight = heights.isEmpty ? 40 : heights.reduce(0, +) + CGFloat(heights.count - 1) * 8
    let screen = window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
    let height = min(contentHeight + 68, screen.height * 0.72)
    let frame = window.frame
    let x = max(screen.minX, min(frame.minX, screen.maxX - 240))
    let y = min(max(frame.maxY - height, screen.minY), screen.maxY - height)
    window.setFrame(NSRect(x: x, y: y, width: 240, height: height), display: true)
  }
  func enqueueStackPaste(_ choice: StackSelection, to explicitTarget: NSRunningApplication? = nil) {
    guard let app = explicitTarget ?? frontmostApplication(),
          !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
    stackRequests.append((app, choice))
    dispatchStackPaste()
  }
  private func dispatchStackPaste() {
    guard !stackBusy else { return }
    while !stackRequests.isEmpty {
      let (destination, choice) = stackRequests.removeFirst()
      guard frontmostApplication()?.processIdentifier == destination.processIdentifier else { continue }
      let entries: [StackEntry]
      switch choice {
      case .first: entries = Array(queue.entries.prefix(1))
      case .all: entries = queue.entries
      case .entry(let id): entries = queue.entries.filter { $0.id == id }
      }
      if entries.isEmpty {
        // A further ⌘V may already be waiting when the last card is consumed.
        if case .first = choice { sendCommandKey(9, destination) }
        continue
      }
      let clips = entries.compactMap(stackClip)
      guard clips.count == entries.count,
            library.write(clips, plain: stackPlain || UserDefaults.standard.bool(forKey: "plain")) else { continue }
      stackBusy = true
      let session = stackSession
      queue.remove(Set(entries.map(\.id)))
      sendCommandKey(9, destination)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
        guard let self, self.stackSession == session else { return }
        self.stackBusy = false
        self.dispatchStackPaste()
        if !self.stackBusy && self.queue.entries.isEmpty { self.stackPanel?.close() }
      }
      return
    }
  }
  func endStack() {
    stackSession = UUID()
    queue = StackQueue()
    stackRequests = []
    stackBusy = false
    for key in stackKeys { UnregisterEventHotKey(key) }
    stackKeys = []
  }
}
