import AppKit
import Carbon.HIToolbox

@main
enum StackHotKeyChecks {
  // Dispatch to this test process's installed Carbon handler. Nothing is posted
  // to the system keyboard or to the unrelated apps used as destination IDs.
  static func press(_ id: UInt32, signature: OSType = Shelf.hotkeySignature) -> OSStatus {
    var raw: EventRef?
    precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                             GetCurrentEventTime(), 0, &raw) == noErr)
    let event = raw!
    defer { ReleaseEvent(event) }
    var key = EventHotKeyID(signature: signature, id: id)
    precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                  EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key) == noErr)
    return SendEventToEventTarget(event, GetApplicationEventTarget())
  }

  static func drain(_ shelf: Shelf) {
    let limit = Date().addingTimeInterval(3)
    while shelf.stackBusy && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    precondition(!shelf.stackBusy && shelf.stackRequests.isEmpty)
  }

  static func main() throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root, pasteboard: board)
    let apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.processIdentifier != getpid() }
    let first = apps[0], second = apps[1]
    var front = first
    var pasted: [String] = []
    var targets: [pid_t] = []
    let shelf = Shelf(library, frontmostApplication: { front }, sendCommandKey: { code, destination in
      precondition(code == kVK_ANSI_V)
      pasted.append(board.string(forType: .string)!)
      targets.append(destination.processIdentifier)
    })
    shelf.installHotkeyHandler()
    let clips = ["甲", "乙", "丙"].map { text in
      library.add([[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                  appID: "fixture", name: "Fixture")!.id
    }
    shelf.queue.add(clips)
    precondition(press(5, signature: 0x5445_5354) == OSStatus(eventNotHandledErr))
    precondition(press(100) == OSStatus(eventNotHandledErr) && pasted.isEmpty)
    precondition(press(5) == noErr && press(5) == noErr)
    front = second
    precondition(press(5) == noErr && press(5) == noErr && press(5) == noErr)
    drain(shelf)
    precondition(pasted == ["甲", "乙", "丙", "丙"])
    precondition(targets == [first, second, second, second].map(\.processIdentifier))
    precondition(shelf.queue.entries.isEmpty)
    shelf.queue.add(clips)
    precondition(press(6) == noErr)
    drain(shelf)
    precondition(pasted.last == "甲\n乙\n丙" && shelf.queue.entries.isEmpty)
    shelf.queue.add(clips)
    precondition(press(5) == noErr && press(5) == noErr)
    let beforeClosing = pasted.count
    shelf.endStack()
    shelf.queue.add([clips[2]])
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    precondition(pasted.count == beforeClosing && shelf.queue.entries.map(\.clipID) == [clips[2]])
    print("通过：Carbon 热键分发、忽略其他注册方、快速连按、目标切换、队列耗尽后的普通粘贴、整组换行粘贴。")
    withExtendedLifetime(shelf) {}
  }
}
