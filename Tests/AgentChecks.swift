import AppKit

@main
enum AgentChecks {
  @MainActor static func main() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
      "shelf-test-" + UUID().uuidString.prefix(8))
    defer { try? FileManager.default.removeItem(at: root) }
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let library = try Library(root: root, pasteboard: pb)
    let bridge = AgentBridge(library: library)
    let needle = "拾贴MCP-测试-" + UUID().uuidString
    let format = NSPasteboard.PasteboardType.string.rawValue
    let clip = library.add([[format: Data(needle.utf8)]], appID: "fixture", name: "样本")!
    bridge.configure(true)
    precondition(bridge.enabled, bridge.error)
    let grant = try bridge.grant(name: "验收客户端")
    let key = bridge.keyFile(grant)
    let appPath = CommandLine.arguments[1]
    func invoke(_ requests: [JSONObject]) async throws -> [JSONObject] {
      let process = Process()
      let input = Pipe()
      let output = Pipe()
      process.executableURL = URL(fileURLWithPath: appPath)
      process.arguments = ["--mcp", "--credential", key.path]
      process.standardInput = input
      process.standardOutput = output
      let lines = try requests.map { try AgentTools.json($0) }.joined(separator: "\n") + "\n"
      try process.run()
      input.fileHandleForWriting.write(Data(lines.utf8))
      try input.fileHandleForWriting.close()
      let bytes = await Task.detached { output.fileHandleForReading.readDataToEndOfFile() }.value
      return try String(decoding: bytes, as: UTF8.self).split(separator: "\n").map {
        try JSONSerialization.jsonObject(with: Data($0.utf8)) as! JSONObject
      }
    }
    let initReq: JSONObject = [
      "jsonrpc": "2.0", "id": 1, "method": "initialize",
      "params": [
        "protocolVersion": "2025-11-25", "capabilities": [:],
        "clientInfo": ["name": "fixture", "version": "1"],
      ] as JSONObject,
    ]
    func call(_ id: Int, _ name: String, _ args: JSONObject) -> JSONObject {
      [
        "jsonrpc": "2.0", "id": id, "method": "tools/call",
        "params": ["name": name, "arguments": args] as JSONObject,
      ]
    }
    let rows = try await invoke([
      initReq, ["jsonrpc": "2.0", "method": "notifications/initialized"],
      ["jsonrpc": "2.0", "id": 2, "method": "tools/list"],
      call(3, "search_clipboard", ["query": needle, "app": "样本"]),
      call(4, "get_clipboard_item", ["id": clip.id.uuidString]),
      call(5, "copy_clipboard_item", ["id": clip.id.uuidString]),
    ])
    precondition(rows.count == 5)
    let result = rows.compactMap { $0["result"] as? JSONObject }
    precondition(result.count == 5 && (result[1]["tools"] as? [JSONObject])?.count == 4)
    for i in [2, 3] {
      precondition((result[i]["content"] as? [JSONObject])?.first?["text"] as? String != nil)
      let desc = try AgentTools.json(result[i])
      precondition(desc.contains(needle) && desc.contains(clip.id.uuidString))
    }
    precondition(pb.string(forType: .string) == needle)
    _ = try await invoke([initReq, call(6, "copy_text", ["text": needle + " B"])])
    precondition(pb.string(forType: .string) == needle + " B")
    bridge.configure(false)
    let off = try await invoke([initReq, call(7, "search_clipboard", ["query": needle])])
    precondition((off.last?["result"] as? JSONObject)?["isError"] as? Bool == true)
    bridge.configure(true)
    bridge.revoke(grant)
    let revoked = try await invoke([initReq, call(8, "search_clipboard", ["query": needle])])
    precondition((revoked.last?["result"] as? JSONObject)?["isError"] as? Bool == true)
    bridge.configure(false)
    print("通过：独立 MCP 进程握手、工具发现、关键词和来源搜索、按 ID 读取、原格式回写、复制新文本、关闭接口及撤销授权。")
  }
}
