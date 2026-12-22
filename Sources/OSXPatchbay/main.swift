import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: PatchModel!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var changes: AnyCancellable?
    private var clock: Timer?
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        TapEngine.removeLeftovers()
        model = PatchModel()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        item.button?.setAccessibilityLabel("OSX Patchbay")
        let host = NSHostingController(rootView: PatchbayView(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        changes = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateItem() }
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.updateItem() }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
        updateItem()
        if UserDefaults.standard.object(forKey: "opened") == nil {
            UserDefaults.standard.set(true, forKey: "opened")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.toggle() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model?.shutdown() }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateItem() {
        guard let button = item.button else { return }
        if let start = model.recordingSince {
            let seconds = Int(Date().timeIntervalSince(start))
            button.image = Self.dot
            button.title = String(format: " %02d:%02d", seconds / 60, seconds % 60)
        } else {
            let count = model.patch.enabled ? model.cables.count : 0
            button.image = Self.glyph(active: count > 0)
            button.title = count > 0 ? " \(count)" : ""
        }
    }

    private static let dot: NSImage = {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) {
            NSColor.systemRed.setFill(); NSBezierPath(ovalIn: $0).fill(); return true
        }
        image.isTemplate = false
        return image
    }()

    private static func glyph(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 2, y: 5)); path.line(to: NSPoint(x: 5, y: 5))
            path.curve(to: NSPoint(x: 13, y: 13), controlPoint1: NSPoint(x: 9.5, y: 5), controlPoint2: NSPoint(x: 8.5, y: 13))
            path.line(to: NSPoint(x: 16, y: 13))
            path.move(to: NSPoint(x: 2, y: 13)); path.line(to: NSPoint(x: 5, y: 13))
            path.curve(to: NSPoint(x: 7.8, y: 11), controlPoint1: NSPoint(x: 6.3, y: 13), controlPoint2: NSPoint(x: 7.1, y: 12.2))
            path.move(to: NSPoint(x: 10.2, y: 7))
            path.curve(to: NSPoint(x: 13, y: 5), controlPoint1: NSPoint(x: 10.9, y: 5.8), controlPoint2: NSPoint(x: 11.7, y: 5))
            path.line(to: NSPoint(x: 16, y: 5))
            path.lineWidth = 1.6; path.lineCapStyle = .round
            (active ? NSColor(red: 0.96, green: 0.65, blue: 0.14, alpha: 1) : .black).setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = !active
        return image
    }
}

let app = NSApplication.shared
if let index = CommandLine.arguments.firstIndex(of: "--screenshot") {
    SelfCheck.screenshot(to: CommandLine.arguments[index + 1])
    exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--check") {
    exit(SelfCheck.run(folder: CommandLine.arguments.dropFirst(index + 1).first ?? "."))
}
// `--autostart on|off` changes launch at login without the UI.
if let index = CommandLine.arguments.firstIndex(of: "--autostart") {
    let message = LoginItem.set(CommandLine.arguments.dropFirst(index + 1).first != "off")
    print(message ?? "Launch at login: \(LoginItem.isOn ? "on" : "off")")
    exit(message == nil ? 0 : 1)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
