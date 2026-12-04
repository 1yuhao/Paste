import AppKit

enum AgentTools {
  private static func tool(
    _ name: String, _ description: String, _ properties: JSONObject, _ required: [String],
    readOnly: Bool
  ) -> JSONObject {
    [
      "name": name, "description": description,
      "inputSchema": [
        "type": "object", "properties": properties, "required": required,
        "additionalProperties": false,
      ] as JSONObject,
      "annotations": ["readOnlyHint": readOnly, "openWorldHint": false] as JSONObject,
    ]
  }
  static var definitions: [JSONObject] {
    let string: JSONObject = ["type": "string"]
    let id: JSONObject = [
      "type": "string", "description": "An item ID returned by search_clipboard.",
    ]
    return [
      tool(
        "search_clipboard",
        "Search local history and pinned items. Keywords match titles, text, source, and recognized image text. Returns short previews and IDs.",
        [
          "query": string, "app": string, "board": string,
          "limit": ["type": "integer", "minimum": 1, "maximum": 50],
        ], ["query"], readOnly: true),
      tool(
        "get_clipboard_item",
        "Read a local item by ID. Text is paginated by character. Images include a reduced PNG preview. File items return paths.",
        ["id": id, "offset": ["type": "integer", "minimum": 0]], ["id"], readOnly: true),
      tool(
        "copy_clipboard_item",
        "Copy the selected history item onto the Mac system clipboard in its original formats or as plain text.",
        ["id": id, "plain_text": ["type": "boolean"]], ["id"], readOnly: false),
      tool(
        "copy_text", "Place supplied text on the Mac system clipboard for the user to paste.",
        ["text": ["type": "string", "maxLength": 262144]], ["text"], readOnly: false),
    ]
  }
  static func result(_ text: String) -> JSONObject {
    ["content": [["type": "text", "text": text]]]
  }
  static func json(_ object: Any) throws -> String {
    String(
      decoding: try JSONSerialization.data(
        withJSONObject: object, options: [.withoutEscapingSlashes]), as: UTF8.self)
  }
  static func call(_ name: String, args: JSONObject, library: Library) throws -> JSONObject {
    guard let definition = definitions.first(where: { $0["name"] as? String == name }),
      let schema = definition["inputSchema"] as? JSONObject,
      let props = schema["properties"] as? JSONObject, Set(args.keys).isSubset(of: Set(props.keys))
    else { throw AgentError("未知工具或参数") }
    let boards = Dictionary(uniqueKeysWithValues: library.archive.boards.map { ($0.id, $0.name) })
    switch name {
    case "search_clipboard":
      guard let query = args["query"] as? String, query.count <= 1024 else {
        throw AgentError("需要 query，最多 1024 个字符")
      }
      let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
      let limit = args["limit"] as? Int ?? 12
      guard (1...50).contains(limit) else { throw AgentError("limit 必须在 1 到 50 之间") }
      let app = args["app"] as? String ?? ""
      let board = args["board"] as? String ?? ""
      let matches = library.archive.entries.lazy.filter { c in
        let boardName = c.board.flatMap { boards[$0] } ?? ""
        return (app.isEmpty || c.appName.localizedCaseInsensitiveContains(app) || c.appID == app)
          && (board.isEmpty || boardName.localizedCaseInsensitiveCompare(board) == .orderedSame)
          && words.allSatisfy {
            (c.searchable + " " + boardName).localizedCaseInsensitiveContains($0)
          }
      }.prefix(limit).map { c -> JSONObject in
        [
          "id": c.id.uuidString, "title": c.label, "type": c.kind.rawValue, "app": c.appName,
          "board": c.board.flatMap { boards[$0] } ?? "",
          "copied_at": ISO8601DateFormatter().string(from: c.time),
          "preview": String((c.text.isEmpty ? c.recognized : c.text).prefix(180)),
        ]
      }
      return result(try json(Array(matches)))
    case "copy_text":
      guard let text = args["text"] as? String, text.count <= 262144 else {
        throw AgentError("需要 text，最多 262144 个字符")
      }
      guard library.copyText(text) else { throw AgentError("未能写入系统剪贴板") }
      return result("已复制文本")
    default:
      guard let s = args["id"] as? String, let id = UUID(uuidString: s),
        let c = library.archive.entries.first(where: { $0.id == id })
      else { throw AgentError("项目不存在") }
      if name == "copy_clipboard_item" {
        guard library.write([c], plain: args["plain_text"] as? Bool ?? false) else {
          throw AgentError("未能写入系统剪贴板")
        }
        return result("已复制所选项目")
      }
      let body = c.text.isEmpty ? c.recognized : c.text
      let offset = args["offset"] as? Int ?? 0
      guard (0...body.count).contains(offset) else { throw AgentError("offset 超出范围") }
      let chunk = String(body.dropFirst(offset).prefix(16000))
      var meta: JSONObject = [
        "id": s, "title": c.label, "type": c.kind.rawValue, "text": chunk,
        "total_characters": body.count,
      ]
      if offset + chunk.count < body.count { meta["next_offset"] = offset + chunk.count }
      var parts: [JSONObject] = [["type": "text", "text": try json(meta)]]
      if c.kind == .image, offset == 0, let im = library.image(c), im.size.width > 0,
        im.size.height > 0
      {
        let scale = min(1, 768 / max(im.size.width, im.size.height))
        let size = NSSize(
          width: max(1, im.size.width * scale), height: max(1, im.size.height * scale))
        let out = NSImage(size: size, flipped: false) { r in
          im.draw(in: r)
          return true
        }
        if let tiff = out.tiffRepresentation,
          let bytes = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        {
          parts.append([
            "type": "image", "mimeType": "image/png", "data": bytes.base64EncodedString(),
          ])
        }
      }
      return ["content": parts]
    }
  }
}

enum MCP {
  static func run(credential: URL?) {
    var initialized = false
    while let line = readLine() {
      var id: Any = NSNull()
      func reply(_ body: JSONObject) {
        var message = body
        message["jsonrpc"] = "2.0"
        message["id"] = id
        if let data = try? JSONSerialization.data(
          withJSONObject: message, options: [.withoutEscapingSlashes])
        {
          FileHandle.standardOutput.write(data)
          FileHandle.standardOutput.write(Data([10]))
        }
      }
      guard line.utf8.count <= 2 * 1024 * 1024, let data = line.data(using: .utf8),
        let request = try? JSONSerialization.jsonObject(with: data) as? JSONObject
      else {
        reply(["error": ["code": -32700, "message": "Invalid JSON"]])
        continue
      }
      if let requestID = request["id"] { id = requestID }
      guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
        reply(["error": ["code": -32600, "message": "Invalid Request"]])
        continue
      }
      if request["id"] == nil { continue }
      let params = request["params"] as? JSONObject ?? [:]
      if method == "initialize" {
        initialized = true
        let version = params["protocolVersion"] as? String ?? ""
        let supported = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        reply([
          "result": [
            "protocolVersion": supported.contains(version) ? version : supported[0],
            "capabilities": ["tools": [:]] as JSONObject,
            "serverInfo": ["name": "clipboard-shelf", "version": "0.1.4"],
          ] as JSONObject
        ])
        continue
      }
      if method == "ping" {
        reply(["result": JSONObject()])
        continue
      }
      guard initialized else {
        reply(["error": ["code": -32002, "message": "Initialize first"]])
        continue
      }
      switch method {
      case "tools/list": reply(["result": ["tools": AgentTools.definitions]])
      case "tools/call":
        guard let name = params["name"] as? String else {
          reply(["error": ["code": -32602, "message": "Tool name required"]])
          continue
        }
        do {
          guard let credential else { throw AgentError("请使用 Paste 设置中生成的连接配置") }
          let result = try AgentTransport.call(
            keyFile: credential, name: name, arguments: params["arguments"] as? JSONObject ?? [:])
          reply(["result": result])
        } catch {
          var res = AgentTools.result(error.localizedDescription)
          res["isError"] = true
          reply(["result": res])
        }
      default: reply(["error": ["code": -32601, "message": "Method not found"]])
      }
    }
  }
}
