import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct TransparencyGrid: View {
  @Environment(\.colorScheme) private var appearance
  var shadesFirstSquare = true
  var body: some View {
    Canvas { context, size in
      let square = 8
      var pattern = Path()
      for y in stride(from: 0, to: Int(ceil(size.height)), by: square) {
        let start = (y / square).isMultiple(of: 2) == shadesFirstSquare ? 0 : square
        for x in stride(from: start, to: Int(ceil(size.width)), by: square * 2) {
          pattern.addRect(CGRect(x: x, y: y, width: square, height: square))
        }
      }
      context.fill(pattern, with: .color(appearance == .dark ? .white.opacity(0.05) : .black.opacity(0.05)))
    }
  }
}

struct ImageCardBody: View {
  let image: NSImage
  let compact: Bool

  private var pixelSize: NSSize {
    if let rep = image.representations.filter({ $0.pixelsWide > 0 && $0.pixelsHigh > 0 })
      .max(by: { $0.pixelsWide < $1.pixelsWide }) {
      return NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
    return image.size
  }
  var body: some View {
    ZStack(alignment: .bottom) {
      TransparencyGrid()
      GeometryReader { g in
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
          .frame(width: g.size.width, height: g.size.height)
      }
      if !compact {
        Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
          .font(.system(size: 12)).foregroundStyle(.secondary)
          .padding(.horizontal, 8).padding(.vertical, 2)
          .background(.regularMaterial, in: Capsule()).padding(.bottom, 8)
      }
    }
  }
}

struct FileCardBody: View {
  let paths: [String]
  let compact: Bool
  private struct Preview {
    let image: NSImage
    let textPage: Bool
  }
  @State private var thumbnail: Preview?
  @Environment(\.displayScale) private var scale

  @ViewBuilder private func preview(_ item: Preview, in size: CGSize) -> some View {
    let height = size.height * 0.82
    let image = Image(nsImage: item.image).resizable().interpolation(.high)
    if item.textPage {
      image.scaledToFill().frame(width: height * 0.75, height: height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    } else {
      image.scaledToFit().frame(width: size.width * 0.76, height: height)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      GeometryReader { g in
        ZStack {
          if paths.count > 1, let image = NSImage(named: NSImage.multipleDocumentsName) {
            Image(nsImage: image).resizable().scaledToFit()
              .frame(height: g.size.height * 0.72).accessibilityLabel("多个文稿")
          } else if let item = thumbnail {
            preview(item, in: g.size).shadow(color: .black.opacity(0.2), radius: 3, y: 1)
          }
        }.frame(width: g.size.width, height: g.size.height)
      }
      if !compact, let first = paths.first {
        Text(paths.count == 1 ? first : "多个文件")
          .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
          .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12).frame(height: 34)
      }
    }
    .task(id: paths) {
      thumbnail = nil
      guard paths.count == 1, let path = paths.first else { return }
      let url = URL(fileURLWithPath: path)
      let icon = NSWorkspace.shared.icon(forFile: path)
      thumbnail = Preview(image: icon, textPage: false)
      let isTextPage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .plainText) == true
      let size = CGSize(width: isTextPage ? 168 : 224, height: 224)
      let request = QLThumbnailGenerator.Request(fileAt: url, size: size,
                                                 scale: scale, representationTypes: .all)
      let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
      guard !Task.isCancelled else { return }
      thumbnail = Preview(image: rep?.nsImage ?? icon, textPage: isTextPage && rep?.type == .thumbnail)
    }
  }
}

struct LinkCardBody: View {
  let item: Clip
  let thumbnail: URL
  let compact: Bool
  @Environment(\.colorScheme) private var appearance
  private var address: String {
    guard let url = URLComponents(string: item.text), let host = url.host else { return item.text }
    var value = host + (url.path == "/" ? "" : url.percentEncodedPath)
    if let query = url.percentEncodedQuery { value += "?" + query }
    if let fragment = url.percentEncodedFragment { value += "#" + fragment }
    return value
  }
  var body: some View {
    VStack(spacing: 0) {
      GeometryReader { g in
        if let image = NSImage(contentsOf: thumbnail) {
          Image(nsImage: image).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
        } else {
          LinearGradient(colors: [Color(nsColor: .textBackgroundColor), appearance == .dark ? Color(.sRGB, red: 28/255, green: 28/255, blue: 30/255) : Color(.sRGB, red: 242/255, green: 242/255, blue: 247/255)],
                         startPoint: .top, endPoint: .bottom)
            .overlay {
              Image(systemName: "safari").font(.system(size: compact ? 25 : 36, weight: .regular))
                .foregroundStyle(.tertiary)
            }
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        if let title = item.linkTitle, !title.isEmpty { Text(title).fontWeight(.medium).lineLimit(1) }
        Text(address).help(item.text).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
        .frame(height: item.linkTitle == nil || compact ? 35 : 48)
    }
  }
}

struct ColorCardBody: View {
  let color: ClipColor
  var expanded = false
  var body: some View {
    Color(nsColor: color.nsColor)
      .overlay {
        Text(color.code).font(.system(size: expanded ? 23 : 18, weight: .medium))
          .foregroundStyle((color.usesDarkText ? Color.black : Color.white).opacity(expanded ? 1 : 0.85))
      }
  }
}
