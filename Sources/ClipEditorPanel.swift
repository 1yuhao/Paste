import AppKit

class ClipEditorPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  let saveButton = EditorActionButton(primary: true)
  let editorTools = NSStackView()
  let scroll = NSScrollView()
  let surface: EditorSurface
  private var onFinish: (() -> Void)?

  init(title: String, creating: Bool, onClose: @escaping () -> Void) {
    onFinish = onClose
    let size = creating ? NSSize(width: 500, height: 360) : NSSize(width: 390, height: 283)
    surface = EditorSurface(frame: NSRect(origin: .zero, size: size))
    super.init(contentRect: NSRect(origin: .zero, size: size),
               styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    hasShadow = true
    isFloatingPanel = true
    level = .floating
    minSize = NSSize(width: 310, height: 180)
    isMovableByWindowBackground = true
    isOpaque = false
    backgroundColor = .clear
    self.title = title
    contentView = surface
    let cancel = EditorActionButton(primary: false)
    cancel.title = "取消"
    cancel.target = self
    cancel.action = #selector(discard)
    cancel.toolTip = "放弃更改 (⎋)"
    saveButton.title = creating ? "创建" : "保存"
    saveButton.target = self
    saveButton.action = #selector(save)
    saveButton.toolTip = creating ? "创建文本项 (⌘S)" : "保存更改 (⌘S)"
    for button in [cancel, saveButton] {
      button.bezelStyle = .rounded
      button.translatesAutoresizingMaskIntoConstraints = false
      surface.addSubview(button)
      NSLayoutConstraint.activate([
        button.topAnchor.constraint(equalTo: surface.topAnchor, constant: 6),
        button.widthAnchor.constraint(equalToConstant: 54), button.heightAnchor.constraint(equalToConstant: 25),
      ])
    }
    saveButton.bezelColor = .controlAccentColor
    editorTools.spacing = 8
    editorTools.orientation = .horizontal
    editorTools.translatesAutoresizingMaskIntoConstraints = false
    surface.addSubview(editorTools)

    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = false
    scroll.borderType = .noBorder
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 5
    scroll.layer?.masksToBounds = true
    surface.updateColors()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    surface.addSubview(scroll)
    let outline = EditorScrollOutline()
    outline.translatesAutoresizingMaskIntoConstraints = false
    surface.addSubview(outline, positioned: .above, relativeTo: scroll)
    NSLayoutConstraint.activate([
      outline.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      outline.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      outline.topAnchor.constraint(equalTo: scroll.topAnchor),
      outline.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      cancel.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 8),
      saveButton.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -8),
      editorTools.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
      editorTools.centerYAnchor.constraint(equalTo: cancel.centerYAnchor),
      scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 5),
      scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -5),
      scroll.topAnchor.constraint(equalTo: surface.topAnchor, constant: 38),
      scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: creating ? -38 : -5),
    ])
  }

  func commitDraft() -> Bool { false }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
       event.charactersIgnoringModifiers?.lowercased() == "s" {
      save()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func cancelOperation(_ sender: Any?) { discard() }
  @objc private func discard() { close() }
  @objc private func save() {
    guard saveButton.isEnabled else { return }
    if commitDraft() { close() }
    else {
      let alert = NSAlert()
      alert.messageText = "未能保存更改"
      alert.informativeText = "草稿仍在编辑器中，可重试或取消。"
      alert.beginSheetModal(for: self)
    }
  }
  override func close() {
    let done = onFinish
    onFinish = nil
    super.close()
    done?()
  }
}

final class EditorActionButton: NSButton {
  private let primary: Bool
  init(primary: Bool) {
    self.primary = primary
    super.init(frame: .zero)
    isBordered = false
  }
  required init?(coder: NSCoder) { return nil }
  override func draw(_ dirtyRect: NSRect) {
    let rect = bounds.insetBy(dx: 0, dy: 0.5)
    let fill: NSColor = primary ? .controlAccentColor : .labelColor
    let alpha: CGFloat = primary ? (isEnabled ? 1 : 0.30) : 0.06
    fill.withAlphaComponent(isHighlighted ? max(0.16, alpha * 0.72) : alpha).setFill()
    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    let color: NSColor = primary ? .white.withAlphaComponent(isEnabled ? 1 : 0.65) : .labelColor
    let label = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color,
    ])
    let size = label.size()
    label.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
  }
}

private final class EditorScrollOutline: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    let width = 1 / (window?.backingScaleFactor ?? 1)
    let radius = 5 - width / 2
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2),
                            xRadius: radius, yRadius: radius)
    NSColor.labelColor.withAlphaComponent(0.1).setStroke()
    path.lineWidth = width
    path.stroke()
  }
}

final class EditorSurface: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.masksToBounds = true
  }
  required init?(coder: NSCoder) { super.init(coder: coder) }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }
  func updateColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }
  }
}
