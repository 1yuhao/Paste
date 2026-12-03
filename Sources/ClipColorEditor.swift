import AppKit
import SwiftUI

final class ClipColorEditor: ClipEditorPanel {
  private let original: ClipColor
  private var draft: ClipColor
  private let onSave: (ClipColor) -> Bool
  private let swatch: NSHostingView<ColorCardBody>
  private var pickerShown = false

  init(color: ClipColor, onSave: @escaping (ClipColor) -> Bool, onClose: @escaping () -> Void) {
    original = color
    draft = color
    self.onSave = onSave
    swatch = NSHostingView(rootView: ColorCardBody(color: color, expanded: true))
    super.init(title: "编辑颜色", creating: false, onClose: onClose)
    scroll.hasVerticalScroller = false
    scroll.layer?.borderWidth = 0
    swatch.sizingOptions = []
    swatch.translatesAutoresizingMaskIntoConstraints = false
    swatch.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(reopenPicker)))
    scroll.documentView = swatch
    NSLayoutConstraint.activate([
      swatch.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
      swatch.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
    ])
    saveButton.isEnabled = false
  }

  override func makeKeyAndOrderFront(_ sender: Any?) {
    super.makeKeyAndOrderFront(sender)
    if !pickerShown { showPicker() }
  }

  @objc private func reopenPicker() {
    showPicker()
    NSColorPanel.shared.makeKeyAndOrderFront(nil)
  }

  private func showPicker() {
    let picker = NSColorPanel.shared
    pickerShown = true
    picker.showsAlpha = false
    picker.isContinuous = true
    picker.color = draft.nsColor
    picker.setTarget(self)
    picker.setAction(#selector(pick(_:)))
    picker.orderFront(nil)
  }

  @objc private func pick(_ sender: NSColorPanel) {
    guard let color = ClipColor(sender.color) else { return }
    draft = color
    swatch.rootView = ColorCardBody(color: color, expanded: true)
    saveButton.isEnabled = original != color
  }

  override func commitDraft() -> Bool { onSave(draft) }
  override func close() {
    let picker = NSColorPanel.shared
    picker.setTarget(nil)
    picker.setAction(nil)
    picker.orderOut(nil)
    super.close()
  }
}
