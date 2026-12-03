import AppKit
import SwiftUI

struct SourceAppearance {
  let icon: NSImage?
  let color: Color
  private static var cache: [String: Self] = [:]
  static func forApp(_ id: String) -> Self {
    if let v = cache[id] { return v }
    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
      NSWorkspace.shared.icon(forFile: $0.path)
    }
    let color: Color
    switch id {
    case "com.apple.TextEdit": color = Color(.sRGB, red: 142/255, green: 142/255, blue: 147/255)
    case "com.microsoft.edgemac": color = Color(.sRGB, red: 3/255, green: 203/255, blue: 240/255)
    default: color = icon.map(accent) ?? .gray
    }
    let value = Self(icon: icon, color: color)
    cache[id] = value
    return value
  }
  private static func accent(_ icon: NSImage) -> Color {
    let size = NSSize(width: 24, height: 24)
    let thumb = NSImage(size: size, flipped: false) { r in
      icon.draw(in: r)
      return true
    }
    guard let bytes = thumb.tiffRepresentation, let rep = NSBitmapImageRep(data: bytes) else {
      return .gray
    }
    var bins = Array(repeating: (weight: 0.0, hue: 0.0), count: 24)
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
      for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.7,
          c.saturationComponent > 0.28, c.brightnessComponent > 0.25
        else { continue }
        let h = c.hueComponent
        let weight = c.saturationComponent * c.brightnessComponent
        let bin = min(23, Int(h * 24))
        bins[bin].weight += weight
        bins[bin].hue += h * weight
      }
    }
    guard let bin = bins.max(by: { $0.weight < $1.weight }), bin.weight > 2 else {
      return Color(nsColor: .systemGray)
    }
    return Color(hue: bin.hue / bin.weight, saturation: 0.76, brightness: 0.86)
  }
}
