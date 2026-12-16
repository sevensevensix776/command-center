import SwiftUI
import AppKit
import Combine

@main
struct CommandCenterApp: App {
    init() {
        // `--dump [hours]` prints this Mac's telemetry rows and exits before any UI starts.
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--dump") {
            dumpTelemetry(hours: i + 1 < a.count ? Int(a[i + 1]) ?? 24 : 24)
            exit(0)
        }
    }
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene { Settings { EmptyView() } }
}

// An NSStatusItem rather than MenuBarExtra: a MenuBarExtra label cannot stack text, and drawing the title into an
// image cannot know the bar's tint. A hosting view inside the status button follows the bar's appearance, so the
// ink is right on a dark, light or wallpaper-tinted bar, as Stats' items are.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let local = Local()
    var item: NSStatusItem!
    var hosting: NSHostingView<TitleView>!
    let popover = NSPopover()
    var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let i = CommandLine.arguments.firstIndex(of: "--shot"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            Task { await shootAndExit(dir) }
            return
        }
        item = NSStatusBar.system.statusItem(withLength: 60)
        hosting = NSHostingView(rootView: TitleView(store: store, local: local))
        if let b = item.button {
            b.addSubview(hosting)
            b.target = self
            b.action = #selector(toggle)
        }
        popover.behavior = .transient
        let host = NSHostingController(rootView: PopoverView(store: store, local: local))
        host.sizingOptions = []
        popover.contentViewController = host
        store.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.layoutTitle() } }.store(in: &bag)
        store.$popoverHeight.removeDuplicates().sink { [weak self] h in
            guard let self = self, h > 50 else { return }
            DispatchQueue.main.async { self.popover.contentSize = NSSize(width: 340, height: h) }
        }.store(in: &bag)
        local.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.layoutTitle() } }.store(in: &bag)
        layoutTitle()
        store.start()
        local.start()
    }

    func layoutTitle() {
        let w = max(hosting.fittingSize.width + 6, 30)
        item.length = w
        if let b = item.button { hosting.frame = NSRect(x: 3, y: 0, width: w - 6, height: b.bounds.height) }
    }

    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil) } else {
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

// `command-center --shot DIR` fetches twice (2 s apart, real polls) and writes popover.png and title.png (the title
// on a dark bar and a light bar), then exits. For checking the look without opening the popover by hand.
@MainActor
func shootAndExit(_ dir: String) async {
    let store = Store()
    // --no-local: draw only the snapshot (no live RAM, swap or uptime of this Mac), for the README screenshot.
    let noLocal = CommandLine.arguments.contains("--no-local")
    let local = Local(record: false)
    if !noLocal { local.start() }
    await store.refresh()
    store.shot = true
    try? await Task.sleep(nanoseconds: 3_000_000_000)
    await store.refresh()
    if !noLocal { local.sample() }
    try? await Task.sleep(nanoseconds: 1_500_000_000)
    func png(_ v: some View, _ name: String) {
        let r = ImageRenderer(content: v)
        r.scale = 2
        if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t),
           let d = rep.representation(using: .png, properties: [:]) {
            try? d.write(to: URL(fileURLWithPath: dir + "/" + name))
        }
    }
    func inAppearance(_ name: NSAppearance.Name, _ scheme: ColorScheme, _ v: some View, _ file: String) {
        let old = NSAppearance.current
        NSAppearance.current = NSAppearance(named: name)
        png(v.environment(\.colorScheme, scheme), file)
        NSAppearance.current = old
    }
    for t in store.tabs.map({ $0.id }) {
        store.tab = t
        inAppearance(.aqua, .light, PopoverView(store: store, local: local), "popover-\(t)-light.png")
    }
    store.tab = "overview"
    inAppearance(.darkAqua, .dark, PopoverView(store: store, local: local), "popover-overview-dark.png")
    let dark = Color(red: 0.33, green: 0.38, blue: 0.43)
    png(TitleView(store: store, local: local).padding(.horizontal, 8).padding(.vertical, 3).background(dark).environment(\.colorScheme, .dark), "title-dark.png")
    png(TitleView(store: store, local: local).padding(.horizontal, 8).padding(.vertical, 3).background(Color(white: 0.92)).environment(\.colorScheme, .light), "title-light.png")
    FileHandle.standardError.write(Data("local ram=\(local.ram ?? -1) alt=\(local.ramAlt ?? -1) ssd=\(local.ssd ?? -1) cpu=\(local.cpu ?? -1) up=\(local.upKBs) down=\(local.downKBs)\n".utf8))
    exit(0)
}
