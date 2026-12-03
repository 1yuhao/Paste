import AppKit
import SwiftUI

struct SettingsContentBackground: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .contentBackground
    view.blendingMode = .withinWindow
    return view
  }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// Settings keeps the system scroll track even on pages that already fit.
struct SettingsScrollTrack: NSViewRepresentable {
  final class Anchor: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      enclosingScrollView?.autohidesScrollers = false
    }
  }
  func makeNSView(context: Context) -> Anchor { Anchor() }
  func updateNSView(_ view: Anchor, context: Context) {}
}

struct PasteDestinationIllustration: View {
  let clipboard: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Canvas { context, size in
      context.scaleBy(x: size.width / 96, y: size.height / 64)
      var ink = Color(red: 0.27, green: 0.11, blue: 0.01)
      let dark = scheme == .dark
      if !dark { ink = .white }
      func box(_ rect: CGRect, radius: CGFloat, color: Color) {
        context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
      }
      let bounds = CGRect(x: 0, y: 0, width: 96, height: 64)
      let colors = dark
        ? [Color(red: 0.81, green: 0.37, blue: 0), Color(red: 0.60, green: 0.22, blue: 0)]
        : [Color(red: 1, green: 0.78, blue: 0.31), Color(red: 1, green: 0.50, blue: 0.12)]
      context.fill(Path(bounds), with: .linearGradient(Gradient(colors: colors),
        startPoint: .zero, endPoint: CGPoint(x: 90, y: 64)))
      var sweep = Path()
      sweep.move(to: CGPoint(x: 0, y: 6))
      sweep.addQuadCurve(to: CGPoint(x: 42, y: 27), control: CGPoint(x: 20, y: 29))
      sweep.addLine(to: CGPoint(x: 24, y: 52))
      sweep.addQuadCurve(to: CGPoint(x: 0, y: 14), control: CGPoint(x: 17, y: 26))
      sweep.closeSubpath()
      context.fill(sweep, with: .color(.yellow.opacity(0.28)))
      let window = CGRect(x: 28, y: 8, width: 40, height: 43)
      box(window, radius: 2, color: ink.opacity(0.78))
      for i in 0..<3 {
        context.fill(Path(ellipseIn: CGRect(x: 30 + 2.4 * Double(i), y: 10, width: 1.5, height: 1.5)),
                     with: .color(.black.opacity(0.22)))
      }
      let trayY: CGFloat = clipboard ? 44 : 39
      if !clipboard {
        for (i, width) in [32, 28, 32, 28].enumerated() {
          box(CGRect(x: 31, y: 14 + 4*i, width: width, height: 1), radius: 0.5, color: .black.opacity(0.75))
        }
      }
      box(CGRect(x: clipboard ? -2 : 4, y: trayY, width: 94, height: 20), radius: 4, color: ink.opacity(0.62))
      for i in 0..<6 {
        let x = CGFloat(i*15 + (clipboard ? 3 : 8))
        box(CGRect(x: x, y: trayY + 3, width: 13, height: 14), radius: 2,
            color: !dark || (clipboard && i == 0) ? .white.opacity(i == 0 ? 0.96 : 0.5) : .orange.opacity(0.28))
      }
      var arrow = Path()
      if clipboard {
        box(CGRect(x: 38, y: 38, width: 20, height: 20), radius: 2, color: dark ? .black : .white)
        let fg: Color = dark ? .white : .black
        context.draw(Text("✓").font(.system(size: 10, weight: .bold)).foregroundStyle(fg), at: CGPoint(x: 48, y: 45))
        context.draw(Text("Copied").font(.system(size: 3.8, weight: .semibold)).foregroundStyle(fg), at: CGPoint(x: 48, y: 53))
        arrow.move(to: CGPoint(x: 10, y: 54))
        arrow.addQuadCurve(to: CGPoint(x: 35, y: 48), control: CGPoint(x: 22, y: 48))
        arrow.move(to: CGPoint(x: 32, y: 45)); arrow.addLine(to: CGPoint(x: 36, y: 48))
        arrow.addLine(to: CGPoint(x: 32, y: 52))
        context.stroke(arrow, with: .color(fg), lineWidth: 1)
      } else {
        box(CGRect(x: 9, y: 36, width: 14, height: 14), radius: 2, color: .white)
        arrow.move(to: CGPoint(x: 16, y: 36))
        arrow.addQuadCurve(to: CGPoint(x: 26, y: 20), control: CGPoint(x: 17, y: 27))
        arrow.move(to: CGPoint(x: 22, y: 20)); arrow.addLine(to: CGPoint(x: 26, y: 20))
        arrow.addLine(to: CGPoint(x: 26, y: 24))
        context.stroke(arrow, with: .color(.white), lineWidth: 1)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
  }
}
