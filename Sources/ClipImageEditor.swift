import AppKit
import SwiftUI

final class ClipImageEditor: ClipEditorPanel {
  private let source: CGImage
  private let onSave: (CGImage) -> Bool
  private let canvas: NSHostingView<RotationPreview>
  private var turns = 0

  init(image: CGImage, onSave: @escaping (CGImage) -> Bool, onClose: @escaping () -> Void) {
    self.source = image
    self.onSave = onSave
    canvas = NSHostingView(rootView: RotationPreview(image: image, turns: 0))
    super.init(title: "编辑图片", creating: false, onClose: onClose)
    for (delta, name, help) in [(-1, "rotate.left", "向左旋转 (⌘L)"), (1, "rotate.right", "向右旋转 (⌘R)")] {
      let button = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: help)!,
                            target: self, action: #selector(rotateButton(_:)))
      button.tag = delta
      button.toolTip = help
      button.setAccessibilityLabel(help)
      button.isBordered = false
      button.refusesFirstResponder = true
      editorTools.addArrangedSubview(button)
      button.widthAnchor.constraint(equalToConstant: 29).isActive = true
      button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }
    scroll.hasHorizontalScroller = true
    scroll.scrollerStyle = .legacy
    scroll.drawsBackground = false
    let grid = NSHostingView(rootView: TransparencyGrid(shadesFirstSquare: false)
      .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true))
    grid.translatesAutoresizingMaskIntoConstraints = false
    surface.addSubview(grid, positioned: .below, relativeTo: scroll)
    canvas.sizingOptions = []
    canvas.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = canvas
    let viewport = scroll.contentView
    NSLayoutConstraint.activate([
      grid.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
      grid.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
      grid.topAnchor.constraint(equalTo: scroll.topAnchor),
      grid.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
      canvas.widthAnchor.constraint(equalTo: viewport.widthAnchor),
      canvas.heightAnchor.constraint(equalTo: viewport.heightAnchor),
    ])
    saveButton.isEnabled = false
  }

  @objc private func rotateButton(_ sender: NSButton) { rotate(sender.tag) }
  private func rotate(_ delta: Int) {
    turns = (turns + delta + 4) % 4
    canvas.rootView = RotationPreview(image: source, turns: turns)
    saveButton.isEnabled = turns != 0
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "l": rotate(-1); return true
      case "r": rotate(1); return true
      default: break
      }
    }
    return super.performKeyEquivalent(with: event)
  }
  override func commitDraft() -> Bool {
    guard let output = Library.rotated(source, quarterTurns: turns) else { return false }
    return onSave(output)
  }
}

private struct RotationPreview: View {
  let image: CGImage
  let turns: Int
  var body: some View {
    GeometryReader { geometry in
      let width = CGFloat(image.width), height = CGFloat(image.height)
      let swapped = !turns.isMultiple(of: 2)
      let scale = min(1, max(0, geometry.size.width - 20) / (swapped ? height : width),
                          max(0, geometry.size.height - 20) / (swapped ? width : height))
      Image(decorative: image, scale: 1).resizable().interpolation(.high)
        .frame(width: width * scale, height: height * scale)
        .rotationEffect(.degrees(90 * Double(turns)))
        .frame(width: geometry.size.width, height: geometry.size.height)
    }.accessibilityElement(children: .ignore)
      .accessibilityLabel("图片").accessibilityValue(turns.isMultiple(of: 2)
        ? "\(image.width) × \(image.height)" : "\(image.height) × \(image.width)")
      .accessibilityAddTraits(.isImage)
  }
}
