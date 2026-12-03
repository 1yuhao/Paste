import AppKit
import SwiftUI

struct PrivacySettings: View {
  let shelf: Shelf
  @Environment(\.displayScale) private var displayScale
  @AppStorage("showDuringSharing") private var showDuringSharing = true
  @AppStorage("linkPreviews") private var linkPreviews = false
  @AppStorage("ignoreSecrets") private var ignoreSecrets = true
  @AppStorage("ignoreTransient") private var ignoreTransient = true
  @AppStorage("ignore") private var ignore = Library.defaultIgnoredApps
  @State private var selected = Set<String>()
  private var ids: [String] { Library.ignoredAppIDs(ignore) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(spacing: 0) {
        option("在屏幕共享期间显示", detail: "允许在共享屏幕时向其他人显示 Paste。", value: $showDuringSharing)
          .onChange(of: showDuringSharing) { _, on in shelf.panel.sharingType = on ? .readOnly : .none }
        rule
        option("生成链接预览", detail: "可能会影响一次性和分析敏感链接。", value: $linkPreviews)
      }.background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
      VStack(spacing: 0) {
        option("忽略机密内容", detail: "在检测到时不保存密码和敏感数据。", value: $ignoreSecrets)
        rule
        option("忽略瞬时内容", detail: "不要保存其他应用程序生成的临时数据。", value: $ignoreTransient)
      }.background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12)).padding(.top, 16)

      VStack(alignment: .leading, spacing: 2) {
        Text("忽略应用程序").fontWeight(.semibold)
        Text("不要保存从以下应用程序复制的内容。").font(.system(size: 11)).foregroundStyle(.secondary)
      }.padding(.leading, 10).padding(.top, 30).padding(.bottom, 10)
      VStack(spacing: 0) {
        ExcludedAppsTable(ids: ids, selected: $selected)
          .frame(height: CGFloat(max(1, min(ids.count, 5))) * 40)
        Divider()
        HStack(spacing: 0) {
          control("添加", symbol: "plus", action: add)
          Divider().frame(height: 14)
          control("移除", symbol: "minus", action: remove).disabled(selected.isEmpty)
          Spacer()
        }.frame(height: 24).background(.primary.opacity(0.045))
      }.background(.primary.opacity(0.035)).clipShape(RoundedRectangle(cornerRadius: 12))
    }
  }

  private var rule: some View {
    Rectangle().fill(.primary.opacity(0.06)).frame(height: 1 / displayScale).padding(.horizontal, 10)
  }

  private func option(_ name: String, detail: String, value: Binding<Bool>) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(name)
        Spacer()
        Toggle(name, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.mini)
      }
      Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
    }.padding(.horizontal, 10).frame(height: 52)
  }

  private func control(_ name: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24)
    }.buttonStyle(.plain).accessibilityLabel(name).help(name)
  }

  private func add() {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.prompt = "选择"
    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
          !ids.contains(id) else { return }
    var paths = ExcludedAppsTable.savedPaths
    paths[id] = url.path
    ExcludedAppsTable.savedPaths = paths
    ignore = (ids + [id]).joined(separator: "\n")
  }

  private func remove() {
    let removed = selected
    selected.removeAll()
    ignore = ids.filter { !removed.contains($0) }.joined(separator: "\n")
    ExcludedAppsTable.savedPaths = ExcludedAppsTable.savedPaths.filter { !removed.contains($0.key) }
  }
}

private struct ExcludedAppsTable: NSViewRepresentable {
  let ids: [String]
  @Binding var selected: Set<String>
  static var savedPaths: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: "ignoredAppPaths") as? [String: String] ?? [:] }
    set {
      if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: "ignoredAppPaths") }
      else { UserDefaults.standard.set(newValue, forKey: "ignoredAppPaths") }
    }
  }

  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var owner: ExcludedAppsTable
    init(_ owner: ExcludedAppsTable) { self.owner = owner }
    func numberOfRows(in tableView: NSTableView) -> Int { owner.ids.count }
    func tableViewSelectionDidChange(_ notification: Notification) {
      guard let table = notification.object as? NSTableView else { return }
      let selection = Set(table.selectedRowIndexes.compactMap { owner.ids.indices.contains($0) ? owner.ids[$0] : nil })
      if owner.selected != selection { owner.selected = selection }
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
      let id = owner.ids[row]
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        ?? ExcludedAppsTable.savedPaths[id].map { URL(fileURLWithPath: $0) }
      let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
      let cell = NSTableCellView()
      let icon = NSImageView()
      icon.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
      let title = NSTextField(labelWithString: name)
      title.font = .systemFont(ofSize: 13)
      title.lineBreakMode = .byTruncatingMiddle
      cell.imageView = icon
      cell.textField = title
      for view in [icon, title] as [NSView] {
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(view)
      }
      NSLayoutConstraint.activate([
        icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
        icon.widthAnchor.constraint(equalToConstant: 32), icon.heightAnchor.constraint(equalToConstant: 32),
        icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 46),
        title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
        title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      ])
      if row + 1 < owner.ids.count {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(separator)
        NSLayoutConstraint.activate([
          separator.leadingAnchor.constraint(equalTo: title.leadingAnchor, constant: 2),
          separator.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
          separator.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
        ])
      }
      return cell
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let table = NSTableView()
    table.style = .plain
    table.headerView = nil
    table.backgroundColor = .clear
    table.focusRingType = .none
    table.allowsMultipleSelection = true
    table.rowHeight = 40
    table.intercellSpacing = .zero
    let column = NSTableColumn(identifier: .init("application"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.dataSource = context.coordinator
    table.delegate = context.coordinator
    table.setAccessibilityLabel("忽略应用程序")
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = table
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let table = scroll.documentView as? NSTableView else { return }
    let before = context.coordinator.owner.ids
    context.coordinator.owner = self
    if before != ids { table.reloadData() }
    let indexes = IndexSet(ids.indices.filter { selected.contains(ids[$0]) })
    if indexes != table.selectedRowIndexes { table.selectRowIndexes(indexes, byExtendingSelection: false) }
  }
}
