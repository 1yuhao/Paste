import AppKit

func textStatistics(_ string: String) -> [String] {
  let lines = string.isEmpty ? 0 : string.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
  let words = string.split(separator: " ").count
  return ["\(string.count.formatted()) 个字符", "\(words.formatted()) 单词", "\(lines.formatted()) 行"]
}

final class ClipTextEditor: ClipEditorPanel, NSTextViewDelegate {
  private enum Style: Int, CaseIterable {
    case bold, italic, underline, strike
    var symbol: String { ["bold", "italic", "underline", "strikethrough"][rawValue] }
    var help: String { ["粗体 (⌘B)", "斜体 (⌘I)", "下划线 (⌘U)", "删除线"][rawValue] }
    var trait: NSFontTraitMask { self == .bold ? .boldFontMask : .italicFontMask }
    var lineKey: NSAttributedString.Key { self == .underline ? .underlineStyle : .strikethroughStyle }
    func active(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
      switch self {
      case .bold, .italic:
        guard let font = attributes[.font] as? NSFont else { return false }
        return NSFontManager.shared.traits(of: font).contains(trait)
      case .underline, .strike:
        return (attributes[lineKey] as? NSNumber)?.intValue != 0 && attributes[lineKey] != nil
      }
    }
    func apply(to attributes: inout [NSAttributedString.Key: Any], enabled: Bool) {
      switch self {
      case .bold, .italic:
        let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 13)
        attributes[.font] = enabled ? NSFontManager.shared.convert(font, toHaveTrait: trait)
                                    : NSFontManager.shared.convert(font, toNotHaveTrait: trait)
      case .underline, .strike:
        if enabled { attributes[lineKey] = NSUnderlineStyle.single.rawValue }
        else { attributes.removeValue(forKey: lineKey) }
      }
    }
  }
  private let input = NSTextView()
  private let stats = NSTextField(labelWithString: "")
  private var styles: [NSButton] = []
  private let editingLink: Bool
  private let original: NSAttributedString?
  private let onSave: (NSAttributedString) -> Bool

  init(initial: NSAttributedString?, editingLink: Bool = false, onSave: @escaping (NSAttributedString) -> Bool,
       onClose: @escaping () -> Void) {
    self.editingLink = editingLink
    original = initial
    self.onSave = onSave
    super.init(title: editingLink ? "编辑链接" : (initial == nil ? "新建文本" : "编辑文本"), creating: initial == nil, onClose: onClose)
    for style in Style.allCases where !editingLink {
      let btn = NSButton(image: NSImage(systemSymbolName: style.symbol, accessibilityDescription: style.help)!,
                         target: self, action: #selector(styleClicked(_:)))
      btn.setButtonType(.toggle)
      btn.bezelStyle = .inline
      btn.isBordered = false
      btn.contentTintColor = .labelColor
      btn.tag = style.rawValue
      btn.toolTip = style.help
      btn.setAccessibilityLabel(style.help)
      btn.refusesFirstResponder = true
      btn.wantsLayer = true
      btn.layer?.cornerRadius = 11
      editorTools.addArrangedSubview(btn)
      btn.widthAnchor.constraint(equalToConstant: 32).isActive = true
      btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
      styles.append(btn)
    }
    input.isRichText = !editingLink
    input.importsGraphics = !editingLink
    input.isEditable = true
    input.isSelectable = true
    input.allowsUndo = true
    input.drawsBackground = false
    input.minSize = NSSize(width: 0, height: 0)
    input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    input.isVerticallyResizable = true
    input.isHorizontallyResizable = false
    input.autoresizingMask = .width
    input.textContainer?.widthTracksTextView = true
    input.textContainerInset = NSSize(width: editingLink ? 12 : 8, height: 10)
    if editingLink { scroll.autohidesScrollers = true }
    input.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.textColor]
    if let initial { input.textStorage?.setAttributedString(initial) }
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
    input.delegate = self
    scroll.documentView = input
    stats.font = .systemFont(ofSize: 13)
    stats.textColor = .secondaryLabelColor
    stats.translatesAutoresizingMaskIntoConstraints = false
    surface.addSubview(stats)
    stats.isHidden = initial != nil
    NSLayoutConstraint.activate([
      stats.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
      stats.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -10),
    ])
    initialFirstResponder = input
    makeFirstResponder(input)
    refreshContent()
  }

  private func selectionAttributes() -> [NSAttributedString.Key: Any] {
    let range = input.selectedRange()
    if range.length > 0, let storage = input.textStorage, range.location < storage.length {
      return storage.attributes(at: range.location, effectiveRange: nil)
    }
    return input.typingAttributes
  }
  private func refreshStyles() {
    let attributes = selectionAttributes()
    for (style, button) in zip(Style.allCases, styles) {
      let active = style.active(attributes)
      button.state = active ? .on : .off
      button.layer?.backgroundColor = active ? NSColor.labelColor.withAlphaComponent(0.1).cgColor : nil
    }
  }
  private func refreshContent() {
    let string = input.string
    saveButton.isEnabled = !string.isEmpty && (editingLink || (original.map { !input.attributedString().isEqual(to: $0) } ?? true))
    if original == nil {
      stats.stringValue = textStatistics(string).joined(separator: " · ")
    }
    refreshStyles()
  }
  func textDidChange(_ notification: Notification) { refreshContent() }
  func textViewDidChangeSelection(_ notification: Notification) { refreshStyles() }
  @objc private func styleClicked(_ sender: NSButton) {
    if let style = Style(rawValue: sender.tag) { toggle(style) }
  }
  private func toggle(_ style: Style) {
    let range = input.selectedRange()
    let enable = !style.active(selectionAttributes())
    makeFirstResponder(input)
    if range.length == 0 {
      var attributes = input.typingAttributes
      style.apply(to: &attributes, enabled: enable)
      input.typingAttributes = attributes
    } else if let storage = input.textStorage {
      let changed = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
      changed.enumerateAttributes(in: NSRange(location: 0, length: changed.length)) { attributes, run, _ in
        var updated = attributes
        style.apply(to: &updated, enabled: enable)
        changed.setAttributes(updated, range: run)
      }
      input.insertText(changed, replacementRange: range)
      input.setSelectedRange(range)
    }
    refreshContent()
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if !editingLink, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "b": toggle(.bold); return true
      case "i": toggle(.italic); return true
      case "u": toggle(.underline); return true
      default: break
      }
    }
    return super.performKeyEquivalent(with: event)
  }
  override func commitDraft() -> Bool { onSave(NSAttributedString(attributedString: input.attributedString())) }
}
