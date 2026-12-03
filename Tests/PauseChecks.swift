import AppKit
import Combine

@main enum PauseChecks {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "local.shitie.pause-tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let pb = NSPasteboard.withUniqueName()
    defer {
      pb.releaseGlobally()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    func copy(_ value: String) {
      pb.clearContents()
      precondition(pb.setString(value, forType: .string))
    }
    do {
      let library = try Library(root: root, pasteboard: pb, preferences: defaults)
      copy("暂停前")
      library.poll(sourceApplication: nil)
      precondition(library.archive.entries.map(\.text) == ["暂停前"])
      library.pause(until: .distantFuture)
      copy("暂停期间已被轮询")
      library.poll(sourceApplication: nil)
      copy("恢复前刚刚复制")
      library.resume()
      library.poll(sourceApplication: nil)
      precondition(library.archive.entries.map(\.text) == ["暂停前"])
      copy("恢复后")
      library.poll(sourceApplication: nil)
      precondition(library.archive.entries.map(\.text) == ["恢复后", "暂停前"])
      library.pause(until: .distantFuture)
    }
    let library = try Library(root: root, pasteboard: pb, preferences: defaults)
    precondition(library.paused && library.pauseDeadline == .distantFuture)
    library.start()
    var events: [Bool] = []
    let observation = library.$pauseDeadline.dropFirst().sink { events.append($0 != nil) }
    library.pause(until: Date().addingTimeInterval(0.15))
    copy("自动恢复前")
    let timeout = Date().addingTimeInterval(2)
    while library.paused && Date() < timeout {
      RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    precondition(!library.paused && events == [true, false])
    library.poll(sourceApplication: nil)
    precondition(defaults.object(forKey: "pausedUntil") == nil)
    copy("自动恢复后")
    library.poll(sourceApplication: nil)
    precondition(library.archive.entries.map(\.text) == ["自动恢复后", "恢复后", "暂停前"])
    withExtendedLifetime(observation) {}
    print("通过：手动暂停及恢复、轮询间隔内的最后一次复制、重启保留暂停、到期通知及恢复后的首次复制。")
  }
}
