import AppKit
import SwiftUI

private struct FilterBubble: Shape {
  var tip: CGFloat
  var above: Bool

  func path(in rect: CGRect) -> Path {
    let body = rect.insetBy(dx: 13, dy: 13)
    let r: CGFloat = 17
    let left = body.minX, right = body.maxX, top = body.minY, bottom = body.maxY
    var path = Path()
    path.move(to: CGPoint(x: left + r, y: top))
    func arrow(at y: CGFloat, direction d: CGFloat) {
      func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
        CGPoint(x: tip + dx * d, y: y - dy * d)
      }
      path.addLine(to: point(-16, 0))
      path.addQuadCurve(to: point(-9, 3), control: point(-12, 0))
      path.addLine(to: point(-4, 8))
      path.addQuadCurve(to: point(4, 8), control: point(0, 12))
      path.addLine(to: point(9, 3))
      path.addQuadCurve(to: point(16, 0), control: point(12, 0))
    }
    if !above { arrow(at: top, direction: 1) }
    path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: bottom), radius: r)
    path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: left, y: bottom), radius: r)
    if above { arrow(at: bottom, direction: -1) }
    path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: top), radius: r)
    path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: right, y: top), radius: r)
    path.closeSubpath()
    return path
  }
}

private struct FilterPanelContent: View {
  @ObservedObject var shelf: Shelf
  @ObservedObject var library: Library
  let bubble: FilterBubble

  var body: some View {
    ZStack {
      if #available(macOS 26.0, *) {
        Color.clear.glassEffect(.regular, in: bubble)
      } else {
        bubble.fill(.regularMaterial)
      }
      ShelfView(s: shelf, library: library).filterPopover
        .clipShape(RoundedRectangle(cornerRadius: 17))
    }
  }
}

private final class FilterWindow: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

struct SearchFilterButton: NSViewRepresentable {
  @ObservedObject var shelf: Shelf

  final class Anchor: NSView {
    let button: NSButton
    weak var popup: NSPanel?
    init(button: NSButton) {
      self.button = button
      super.init(frame: .zero)
      addSubview(button)
      setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { return nil }
    override func layout() {
      super.layout()
      button.frame = bounds
    }
    override func accessibilityChildren() -> [Any]? {
      if let popup { return [button, popup] }
      return [button]
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(shelf) }
  func makeNSView(context: Context) -> Anchor {
    let button = NSButton(image: NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: "过滤")!,
                          target: context.coordinator, action: #selector(Coordinator.toggle))
    button.isBordered = false
    button.refusesFirstResponder = true
    button.contentTintColor = .secondaryLabelColor
    button.toolTip = "筛选 (⌘F)"
    button.setAccessibilityLabel("过滤")
    return Anchor(button: button)
  }
  func updateNSView(_ anchor: Anchor, context: Context) {
    if shelf.filters { context.coordinator.present(from: anchor) }
    else { context.coordinator.dismiss() }
  }
  static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) { coordinator.dismiss() }

  final class Coordinator: NSObject {
    let shelf: Shelf
    private var window: FilterWindow?
    private weak var anchorView: Anchor?
    private var clickMonitor: Any?
    private var lostFocus: NSObjectProtocol?
    init(_ shelf: Shelf) { self.shelf = shelf }
    @objc func toggle() { shelf.filters.toggle() }

    func present(from view: Anchor) {
      let button = view.button
      guard let owner = button.window, let screen = owner.screen else { return }
      let anchor = owner.convertToScreen(view.convert(view.bounds, to: nil))
      let size = NSSize(width: 466, height: 346)
      let limits = screen.visibleFrame
      let above = anchor.midY + 16 + size.height <= limits.maxY
      let x = min(max(anchor.midX - 173, limits.minX), limits.maxX - size.width)
      let y = above ? anchor.midY + 16 : anchor.midY - 16 - size.height
      let frame = NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: size)
      if let window, window.frame == frame { return }
      let panel = window ?? FilterWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
      let tip = min(max(anchor.midX - frame.minX, 45), size.width - 45)
      panel.contentView = NSHostingView(rootView: FilterPanelContent(
        shelf: shelf, library: shelf.library, bubble: FilterBubble(tip: tip, above: above)))
      panel.setFrame(frame, display: true)
      guard window == nil else { return }
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = true
      panel.hidesOnDeactivate = false
      panel.isReleasedWhenClosed = false
      panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
      panel.sharingType = owner.sharingType
      panel.setAccessibilityRole(.popover)
      panel.setAccessibilityLabel("筛选")
      panel.setAccessibilityParent(view)
      view.popup = panel
      anchorView = view
      window = panel
      owner.addChildWindow(panel, ordered: .above)
      panel.orderFrontRegardless()
      clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak panel, weak button] event in
        guard let self, let button, event.window !== panel else { return event }
        if event.window !== button.window || !button.bounds.contains(button.convert(event.locationInWindow, from: nil)) {
          self.shelf.filters = false
        }
        return event
      }
      lostFocus = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                        object: owner, queue: .main) { [weak self] _ in
        self?.shelf.filters = false
      }
    }
    func dismiss() {
      if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
      if let lostFocus { NotificationCenter.default.removeObserver(lostFocus); self.lostFocus = nil }
      if let window {
        anchorView?.popup = nil
        anchorView = nil
        window.setAccessibilityParent(nil)
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        self.window = nil
      }
    }
  }
}
