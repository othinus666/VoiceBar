import AppKit
import SwiftUI

@main @MainActor
final class VoiceBarApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  static func main() {
    let app = NSApplication.shared
    let delegate = VoiceBarApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let pop = NSPopover()
  let model = Controller()
  func applicationDidFinishLaunching(_ notification: Notification) {
    pop.behavior = .transient
    pop.delegate = self
    item.button?.target = self
    item.button?.action = #selector(toggle)
    model.changed = { [weak self] in self?.icon() }
    model.reopen = { [weak self] in
      DispatchQueue.main.async { self?.show(reset: false) }
    }
    icon()
  }
  func icon() {
    let original = Bundle.main.url(forResource: "VoiceBarTemplate", withExtension: "svg").flatMap {
      NSImage(contentsOf: $0)
    }
    let muted = model.policy.paused || model.policy.presenting || model.meeting
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
      (original ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil))?.draw(
        in: rect)
      if muted {
        let path = NSBezierPath()
        path.move(to: .init(x: 1, y: 17))
        path.line(to: .init(x: 17, y: 1))
        path.lineWidth = 2
        NSColor.black.setStroke()
        path.stroke()
      }
      return true
    }
    image.isTemplate = true
    item.button?.image = image
    item.button?.setAccessibilityLabel("VoiceBar · " + model.status)
    item.button?.toolTip = "VoiceBar · " + model.status
  }
  @objc func toggle() {
    if pop.isShown {
      pop.performClose(nil)
      return
    }
    show(reset: true)
  }
  private func show(reset: Bool) {
    guard let button = item.button else { return }
    NSApp.activate(ignoringOtherApps: true)
    if pop.isShown {
      pop.contentViewController?.view.window?.makeKey()
      return
    }
    if reset {
      model.page = -1
      model.editing = nil
    }
    model.retryAccess()
    if model.pack == nil { model.output = Output.current() }
    pop.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let screen = button.window?.screen ?? NSScreen.main
    let host = NSHostingController(
      rootView: Panel(c: model, availableHeight: screen?.visibleFrame.height ?? 800))
    host.sizingOptions = [.preferredContentSize]
    pop.contentViewController = host
    pop.contentSize = host.view.fittingSize
    pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    // Status-item clicks need not activate an accessory application on their own.
    host.view.window?.makeKey()
  }
  func applicationDidResignActive(_ notification: Notification) {
    guard pop.isShown, NSApp.modalWindow == nil,
      pop.contentViewController?.view.window?.attachedSheet == nil
    else { return }
    pop.performClose(nil)
  }
  func popoverDidClose(_ notification: Notification) {
    guard !pop.isShown else { return }
    pop.contentViewController = nil
    model.persistVolumeIfNeeded()
  }
  func applicationWillTerminate(_ notification: Notification) {
    model.persistVolumeIfNeeded()
    model.stop()
  }
}
