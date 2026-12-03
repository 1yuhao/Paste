import AppKit
import ServiceManagement
import SwiftUI

extension Shelf {
  func presentWelcome(onFinish: @escaping () -> Void) {
    if let welcomeWindow { welcomeWindow.makeKeyAndOrderFront(nil); return }
    let window = ShelfPanel(
      contentRect: NSRect(x: 0, y: 0, width: 544, height: 684),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.title = "欢迎使用 Paste"
    window.hidesOnDeactivate = false
    window.isMovableByWindowBackground = true
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    window.isReleasedWhenClosed = false
    let view = WelcomeView(requestAccess: { [weak self] in self?.openAccess() }) { [weak self] in
      guard let self else { return }
      onFinish()
      self.welcomeWindow?.close()
      self.welcomeWindow = nil
      self.show()
    }
    let host = NSHostingView(rootView: view)
    host.sizingOptions = []
    window.contentView = host
    window.setContentSize(NSSize(width: 544, height: 684))
    welcomeWindow = window
    window.center()
    show()
  }
}

private struct WelcomeView: View {
  let requestAccess: () -> Void
  let finish: () -> Void
  private enum Page { case welcome, login, access, ready }
  @State private var page = Page.welcome
  @State private var loginEnabled = SMAppService.mainApp.status == .enabled
  @State private var loginError = ""
  @State private var trusted = AXIsProcessTrusted()

  var body: some View {
    ZStack {
      Color(nsColor: .textBackgroundColor)
      VStack(spacing: 0) {
        if page == .welcome {
          Image(nsImage: NSImage(named: "Paste") ?? NSApp.applicationIconImage)
            .resizable().interpolation(.high).frame(width: 156, height: 156)
            .accessibilityHidden(true)
        } else {
          Image(systemName: page == .login ? "power" : (page == .access ? "hand.tap" : "keyboard"))
            .font(.system(size: 68, weight: .medium))
            .foregroundStyle(.tint).frame(width: 156, height: 156)
            .accessibilityHidden(true)
        }
        Text(title).font(.system(size: 21, weight: .bold)).padding(.top, 12)
        Text(detail).font(.system(size: 13))
          .multilineTextAlignment(.center)
          .frame(maxWidth: 360).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        if page == .login {
          Toggle("登录时打开 Paste", isOn: Binding(get: { loginEnabled }, set: changeLogin))
            .toggleStyle(.switch).fixedSize().padding(.top, 16)
          if !loginError.isEmpty {
            Text(loginError).foregroundStyle(.secondary).font(.caption).frame(maxWidth: 340)
          }
        }
        Button(primaryTitle, action: proceed)
          .buttonStyle(WelcomeButton()).keyboardShortcut(.defaultAction).padding(.top, 24)
        if page == .access && !trusted {
          Button("稍后设置") { page = .ready }
            .buttonStyle(.link).padding(.top, 12)
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      trusted = AXIsProcessTrusted()
      loginEnabled = SMAppService.mainApp.status == .enabled
    }
  }

  private var title: String {
    switch page {
    case .welcome: return "一种更好的复制和粘贴方式"
    case .login: return "登录时打开 Paste"
    case .access: return "直接粘贴到其他应用"
    case .ready: return "打开你的剪贴板"
    }
  }
  private var detail: String {
    switch page {
    case .welcome: return "Paste 会把你复制过的内容保存在这台 Mac 上，方便你随时找回文字、图片、链接和文件。"
    case .login: return "Paste 运行时会自动保存新复制的内容。你可以让它在每次登录 Mac 时打开。"
    case .access:
      return trusted ? "已获得辅助功能权限。选中一项并按回车，即可粘贴到刚才的光标位置。" :
        "允许 Paste 使用辅助功能后，选中一项并按回车，就能把它粘贴到刚才的光标位置。"
    case .ready:
      let opener = Shortcut.load(1).map { "按 " + $0.label } ?? "点击菜单栏的 Paste 图标"
      return "在其他应用中复制内容，" + opener + " 打开历史。用左右方向键选择，按空格预览，按回车粘贴。"
    }
  }
  private var primaryTitle: String {
    switch page {
    case .welcome: return "开始使用"
    case .access where !trusted: return "打开系统设置"
    case .ready: return "打开剪贴板"
    default: return "继续"
    }
  }
  private func changeLogin(_ enabled: Bool) {
    do {
      if enabled { try SMAppService.mainApp.register() }
      else { try SMAppService.mainApp.unregister() }
      loginError = SMAppService.mainApp.status == .requiresApproval ? "请在系统设置的登录项中允许 Paste。" : ""
    } catch { loginError = error.localizedDescription }
    loginEnabled = SMAppService.mainApp.status == .enabled
  }
  private func proceed() {
    switch page {
    case .welcome: page = .login
    case .login:
      trusted = AXIsProcessTrusted()
      page = .access
    case .access:
      if AXIsProcessTrusted() { page = .ready } else { requestAccess() }
    case .ready: finish()
    }
  }
}

private struct WelcomeButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
      .padding(.horizontal, 17).frame(height: 36)
      .background(Color.accentColor, in: Capsule()).opacity(configuration.isPressed ? 0.8 : 1)
      .contentShape(Capsule())
  }
}
