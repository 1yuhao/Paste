import AppKit
import CryptoKit
import Darwin
import SwiftUI

typealias JSONObject = [String: Any]

struct AgentError: LocalizedError {
  var text: String
  init(_ text: String) { self.text = text }
  var errorDescription: String? { text }
}

struct AgentGrant: Codable, Identifiable {
  let id: UUID
  let name: String
  let secret: String
}

enum AgentTransport {
  static let limit = 8 * 1024 * 1024
  static func socketURL(for root: URL) -> URL { root.appendingPathComponent("agent.sock") }
  static func address<T>(_ url: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> T)
    throws -> T
  {
    var addr = sockaddr_un()
    let path = Array(url.path.utf8CString)
    guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
      throw AgentError("本机通信路径过长")
    }
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
      path.withUnsafeBytes { buf.copyBytes(from: $0) }
    }
    return try withUnsafePointer(to: &addr) { pointer in
      try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        try body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
  }
  static func configure(_ fd: Int32) {
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
    var time = timeval(tv_sec: 8, tv_usec: 0)
    for key in [SO_RCVTIMEO, SO_SNDTIMEO] {
      setsockopt(fd, SOL_SOCKET, key, &time, socklen_t(MemoryLayout.size(ofValue: time)))
    }
  }
  private static func read(_ fd: Int32, _ count: Int) throws -> Data {
    var d = Data(count: count)
    try d.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
      var offset = 0
      while offset < count {
        let n = Darwin.read(fd, buf.baseAddress!.advanced(by: offset), count - offset)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw AgentError("本机连接已断开") }
        offset += n
      }
    }
    return d
  }
  static func receive(_ fd: Int32) throws -> JSONObject {
    let bytes = try read(fd, 4)
    let count = bytes.reduce(0) { $0 * 256 + Int($1) }
    guard (1...limit).contains(count),
      let obj = try JSONSerialization.jsonObject(with: read(fd, count)) as? JSONObject
    else { throw AgentError("无效的本机请求") }
    return obj
  }
  static func send(_ obj: JSONObject, _ fd: Int32) throws {
    let data = try JSONSerialization.data(withJSONObject: obj)
    guard data.count <= limit else { throw AgentError("返回内容过大") }
    var count = UInt32(data.count).bigEndian
    var frame = withUnsafeBytes(of: &count) { Data($0) }
    frame.append(data)
    try frame.withUnsafeBytes { buf in
      var i = 0
      while i < buf.count {
        let written = Darwin.write(fd, buf.baseAddress!.advanced(by: i), buf.count - i)
        if written < 0 && errno == EINTR { continue }
        guard written > 0 else { throw AgentError("发送失败") }
        i += written
      }
    }
  }
  static func call(keyFile: URL, name: String, arguments: JSONObject) throws -> JSONObject {
    let key = try JSONDecoder().decode(AgentGrant.self, from: Data(contentsOf: keyFile))
    let url = socketURL(for: keyFile.deletingLastPathComponent().deletingLastPathComponent())
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw AgentError("无法打开本机连接") }
    defer { close(fd) }
    configure(fd)
    let result = try address(url) { connect(fd, $0, $1) }
    guard result == 0 else { throw AgentError("请启动 Paste 并在设置中启用 MCP") }
    try send(
      ["id": key.id.uuidString, "secret": key.secret, "tool": name, "arguments": arguments], fd)
    let response = try receive(fd)
    if let message = response["error"] as? String { throw AgentError(message) }
    return response
  }
}

final class AgentBridge: ObservableObject {
  let library: Library
  @Published private(set) var enabled = false
  @Published private(set) var grants: [AgentGrant] = []
  @Published var error = ""
  private var server: DispatchSourceRead?
  private let queue = DispatchQueue(label: "local.shelf.agent.accept")
  private let worker = DispatchQueue(label: "local.shelf.agent.io", attributes: .concurrent)
  private let slots = DispatchSemaphore(value: 8)
  var keyDir: URL { library.root.appendingPathComponent("AgentKeys", isDirectory: true) }
  var enabledFile: URL { library.root.appendingPathComponent("agent.enabled") }
  init(library: Library) {
    self.library = library
    grants =
      ((try? FileManager.default.contentsOfDirectory(at: keyDir, includingPropertiesForKeys: nil))
      ?? []).compactMap { url in
        guard url.pathExtension == "json", let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AgentGrant.self, from: data)
      }.sorted { $0.name < $1.name }
  }
  func resumeIfEnabled() {
    if FileManager.default.fileExists(atPath: enabledFile.path) { configure(true) }
  }
  func configure(_ on: Bool) {
    guard on != enabled else { return }
    let url = AgentTransport.socketURL(for: library.root)
    if !on {
      do { try FileManager.default.removeItem(at: enabledFile) } catch {
        self.error = error.localizedDescription
        return
      }
      enabled = false
      server?.cancel()
      server = nil
      unlink(url.path)
      return
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      error = "无法创建本机连接"
      return
    }
    do {
      unlink(url.path)
      let ok = try AgentTransport.address(url) { Darwin.bind(fd, $0, $1) }
      guard ok == 0, chmod(url.path, 0o600) == 0, listen(fd, 8) == 0,
        fcntl(fd, F_SETFL, O_NONBLOCK) == 0
      else { throw AgentError("无法启动本机 MCP 连接") }
      try Data().write(to: enabledFile, options: .atomic)
      let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
      source.setEventHandler { [weak self] in
        guard let self else { return }
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        _ = fcntl(client, F_SETFL, 0)
        guard self.slots.wait(timeout: .now()) == .success else {
          close(client)
          return
        }
        self.worker.async { [weak self] in
          guard let self else {
            close(client)
            return
          }
          defer {
            close(client)
            self.slots.signal()
          }
          AgentTransport.configure(client)
          var uid: uid_t = 0
          var gid: gid_t = 0
          guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { return }
          do {
            let req = try AgentTransport.receive(client)
            let result: JSONObject = try DispatchQueue.main.sync { try self.handle(req) }
            try AgentTransport.send(result, client)
          } catch { try? AgentTransport.send(["error": error.localizedDescription], client) }
        }
      }
      source.setCancelHandler { close(fd) }
      server = source
      enabled = true
      error = ""
      source.resume()
    } catch {
      close(fd)
      unlink(url.path)
      self.error = error.localizedDescription
    }
  }
  func grant(name: String) throws -> AgentGrant {
    guard enabled else { throw AgentError("请先启用 MCP") }
    let bits = SymmetricKey(size: .bits256)
    let g = AgentGrant(
      id: UUID(), name: name, secret: bits.withUnsafeBytes { Data($0).base64EncodedString() })
    try FileManager.default.createDirectory(
      at: keyDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let url = keyFile(g)
    try JSONEncoder().encode(g).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    grants.append(g)
    return g
  }
  func keyFile(_ g: AgentGrant) -> URL { keyDir.appendingPathComponent(g.id.uuidString + ".json") }
  func revoke(_ g: AgentGrant) {
    do {
      try FileManager.default.removeItem(at: keyFile(g))
      grants.removeAll { $0.id == g.id }
    } catch { self.error = error.localizedDescription }
  }
  func copyConfig(_ g: AgentGrant) {
    let command = Bundle.main.executableURL!.path
    let obj: JSONObject = [
      "mcpServers": [
        "clipboard": ["command": command, "args": ["--mcp", "--credential", keyFile(g).path]]
      ]
    ]
    guard
      let d = try? JSONSerialization.data(
        withJSONObject: obj, options: [.prettyPrinted, .withoutEscapingSlashes]),
      let s = String(data: d, encoding: .utf8)
    else { return }
    library.copyText(s, transient: true)
  }
  func handle(_ req: JSONObject) throws -> JSONObject {
    guard enabled, let rawID = req["id"] as? String, let id = UUID(uuidString: rawID),
      let secret = req["secret"] as? String,
      grants.contains(where: { $0.id == id && $0.secret == secret })
    else { throw AgentError("连接未授权或已撤销") }
    return try AgentTools.call(
      req["tool"] as? String ?? "", args: req["arguments"] as? JSONObject ?? [:], library: library)
  }
}

struct AgentSettings: View {
  @ObservedObject var bridge: AgentBridge
  @State private var agentName = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Toggle("启用 MCP", isOn: Binding(get: { bridge.enabled }, set: { bridge.configure($0) }))
        .toggleStyle(.switch)
      Text("允许指定的 Agent 查找历史、读取项目和复制内容。连接在这台 Mac 上运行。").font(.callout).foregroundStyle(.secondary)
      if bridge.enabled {
        HStack {
          TextField("工具名称", text: $agentName)
          Button("添加连接") {
            do {
              _ = try bridge.grant(name: agentName)
              agentName = ""
            } catch { bridge.error = error.localizedDescription }
          }.disabled(agentName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        ForEach(bridge.grants) { g in
          HStack {
            Text(g.name)
            Spacer()
            Button("拷贝配置") { bridge.copyConfig(g) }
            Button("撤销") { bridge.revoke(g) }
          }
        }
      }
      if !bridge.error.isEmpty { Text(bridge.error).foregroundStyle(.red) }
    }
  }
}
