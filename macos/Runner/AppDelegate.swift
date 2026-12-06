import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // 按視窗的 X 不結束 App（跟一般 Mac App 一樣留在 Dock，傳輸在背景繼續）；要結束按 ⌘Q。
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // 視窗收起來之後點 Dock 的圖示：把視窗打開。
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows {
        window.makeKeyAndOrderFront(self)
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
