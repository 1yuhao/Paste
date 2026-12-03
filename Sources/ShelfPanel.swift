import AppKit

final class ShelfPanel: NSPanel {
  override var canBecomeKey: Bool { !isSlidingOut }
  override var canBecomeMain: Bool { false }

  private var slider: Timer?
  private var isSlidingOut = false
  var isPresented: Bool { isVisible && !isSlidingOut }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .scrollWheel, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
       let contentView,
       let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)),
       let scroll = (hit as? NSScrollView) ?? hit.enclosingScrollView,
       let document = scroll.documentView, document.bounds.width > scroll.contentSize.width,
       scroll.frame.height > 100, !scroll.hasVerticalScroller {
      let clip = scroll.contentView
      var next = clip.bounds
      // Discrete wheels report lines. Use the scroll view’s native line distance.
      next.origin.x -= event.hasPreciseScrollingDeltas ? event.deltaY : event.scrollingDeltaY * scroll.horizontalLineScroll
      clip.scroll(to: clip.constrainBoundsRect(next).origin)
      scroll.reflectScrolledClipView(clip)
      return
    }
    super.sendEvent(event)
  }

  func installContent(_ view: NSView) {
    let viewport = NSView(frame: contentView?.bounds ?? .zero)
    viewport.clipsToBounds = true
    contentView = viewport
    view.frame = viewport.bounds
    view.autoresizingMask = [.width, .height]
    viewport.addSubview(view)
  }

  func presentShelf() {
    guard !isPresented else { makeKeyAndOrderFront(nil); return }
    guard let view = contentView?.subviews.first else { return }
    if !isVisible { view.setFrameOrigin(NSPoint(x: 0, y: -frame.height)) }
    isSlidingOut = false
    ignoresMouseEvents = false
    makeKeyAndOrderFront(nil)
    slide(view, to: 0)
  }

  func dismissShelf() {
    guard isPresented, let view = contentView?.subviews.first else { return }
    isSlidingOut = true
    ignoresMouseEvents = true
    slide(view, to: -frame.height)
  }

  override func orderOut(_ sender: Any?) {
    slider?.invalidate()
    slider = nil
    super.orderOut(sender)
    isSlidingOut = false
    ignoresMouseEvents = false
    contentView?.subviews.first?.setFrameOrigin(.zero)
  }

  private func slide(_ view: NSView, to end: CGFloat) {
    slider?.invalidate()
    slider = nil
    let start = view.frame.minY
    let distance = abs(end - start)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, distance > 1 else {
      view.setFrameOrigin(NSPoint(x: 0, y: end))
      if isSlidingOut { orderOut(nil) }
      return
    }
    let duration = 0.17 * min(1, distance / max(frame.height, 1))
    let begin = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self, weak view] timer in
      guard let self, let view else { timer.invalidate(); return }
      let t = min(1, (ProcessInfo.processInfo.systemUptime - begin) / duration)
      let progress = self.isSlidingOut ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 4)
      view.setFrameOrigin(NSPoint(x: 0, y: start + (end - start) * progress))
      if t >= 1 {
        timer.invalidate()
        self.slider = nil
        if self.isSlidingOut { self.orderOut(nil) }
      }
    }
    slider = timer
    RunLoop.main.add(timer, forMode: .common)
  }
}
