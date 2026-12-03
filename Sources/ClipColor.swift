import AppKit

struct ClipColor: Equatable {
  let red: Int
  let green: Int
  let blue: Int

  init?(_ text: String) {
    let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
    guard digits.utf8.count == 6, digits.utf8.allSatisfy({
      (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
    }), let rgb = Int(digits, radix: 16) else { return nil }
    red = rgb >> 16
    green = (rgb >> 8) & 255
    blue = rgb & 255
  }

  init?(_ color: NSColor) {
    guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
    func byte(_ channel: CGFloat) -> Int { Int((min(1, max(0, channel)) * 255).rounded()) }
    red = byte(rgb.redComponent)
    green = byte(rgb.greenComponent)
    blue = byte(rgb.blueComponent)
  }

  var code: String { String(format: "#%02X%02X%02X", red, green, blue) }
  var nsColor: NSColor {
    NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
  }
  var usesDarkText: Bool { 0.299 * Double(red) + 0.587 * Double(green) + 0.114 * Double(blue) > 153 }

  // Paste 7.1 uses a 256 multiplier for its RGB readout and the HSB saturation in both triplets.
  var rgbDescription: String {
    [red, green, blue].map { String(Int((Double($0) * 256 / 255).rounded())) }.joined(separator: ", ")
  }
  var hslDescription: String { triplet(last: Double(max(red, green, blue) + min(red, green, blue)) / 510) }
  var hsbDescription: String { triplet(last: Double(max(red, green, blue)) / 255) }
  private func triplet(last: Double) -> String {
    let color = nsColor
    return "\(Int((color.hueComponent * 360).rounded())), \(Int((color.saturationComponent * 100).rounded())), \(Int((last * 100).rounded()))"
  }
}
