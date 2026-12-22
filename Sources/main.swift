import AppKit
import ApplicationServices
import ServiceManagement
import Carbon.HIToolbox

// MARK: - Settings (kept in the app's preferences, changed from the gear menu)

let chromeBundleID = "com.google.Chrome"
let chromeDataDir = NSHomeDirectory() + "/Library/Application Support/Google/Chrome"
let logURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/ChromeSidebar.log")
let photoSettingsURL = "https://myaccount.google.com/personal-info"

let themes: [(name: String, hex: String)] = [
    ("Graphite", "#232326"), ("Black", "#111111"), ("Navy", "#1B2130"), ("Forest", "#1D2A24"), ("Light", "#ECECEE"),
]
let sizes: [(name: String, width: CGFloat)] = [("Small", 46), ("Medium", 56), ("Large", 72)]

enum Settings {
    static let d = UserDefaults.standard
    /// Chrome profile folders shown in the sidebar, top to bottom. Every profile until the user picks.
    static var profileDirs: [String] {
        get { d.stringArray(forKey: "profiles") ?? allChromeProfiles().map(\.dir) }
        set { d.set(newValue, forKey: "profiles") }
    }
    static var colorHex: String {
        get { d.string(forKey: "color") ?? themes[0].hex }
        set { d.set(newValue, forKey: "color") }
    }
    static var width: CGFloat {
        get { let w = d.double(forKey: "width"); return w > 0 ? CGFloat(w) : 56 }
        set { d.set(Double(newValue), forKey: "width") }
    }
}

extension NSColor {
    convenience init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x232326
        self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
    /// White on dark colours, near-black on light ones.
    var foreground: NSColor {
        let c = usingColorSpace(.sRGB) ?? self
        let luminance = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return luminance > 0.6 ? NSColor(white: 0.1, alpha: 1) : .white
    }
}

func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - Profiles

struct Profile {
    let dir: String
    let name: String   // Chrome's own name for the profile, as it appears in window titles
    let photo: NSImage?
    let photoDate: Date?
}

func photoPath(_ dir: String) -> String { "\(chromeDataDir)/\(dir)/Google Profile Picture.png" }
func photoDate(_ dir: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: photoPath(dir)))?[.modificationDate] as? Date
}

/// Every profile Chrome knows, folder and name, in Chrome's folder order.
func allChromeProfiles() -> [(dir: String, name: String)] {
    guard let data = FileManager.default.contents(atPath: chromeDataDir + "/Local State"),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [] }
    return cache.compactMap { dir, info in ((info as? [String: Any])?["name"] as? String).map { (dir, $0) } }
        .sorted { $0.dir.localizedStandardCompare($1.dir) == .orderedAscending }
}

func loadProfiles() -> [Profile] {
    let names = Dictionary(uniqueKeysWithValues: allChromeProfiles().map { ($0.dir, $0.name) })
    return Settings.profileDirs.compactMap { dir in
        names[dir].map { Profile(dir: dir, name: $0, photo: NSImage(contentsOfFile: photoPath(dir)), photoDate: photoDate(dir)) }
    }
}

/// Chrome ends every browser window's accessible title with " - Google Chrome - <profile>",
/// where <profile> is either the profile name or "Given name (profile name)".
func profileIndex(forTitle title: String, in profiles: [Profile]) -> Int? {
    guard let r = title.range(of: " - Google Chrome - ", options: .backwards) else { return nil }
    let suffix = String(title[r.upperBound...])
    return profiles.firstIndex { suffix == $0.name || suffix.hasSuffix("(\($0.name))") }
}

// MARK: - Accessibility helpers

extension AXUIElement {
    func attr<T>(_ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &v) == .success else { return nil }
        return v as? T
    }
    var frame: CGRect? {
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(self, kAXSizeAttribute as CFString, &sv) == .success else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
    func setFrame(_ f: CGRect) {
        var p = f.origin, s = f.size
        let pv = AXValueCreate(.cgPoint, &p)!, sv = AXValueCreate(.cgSize, &s)!
        // Position, size, position: the size can be clamped by the screen the window starts on.
        AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, sv)
        AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, pv)
    }
    /// A normal browser window has a tab strip; sign-in popups and similar do not.
    /// Chrome keeps it seven levels down, so this is a bounded breadth-first search.
    var hasTabStrip: Bool {
        var queue: [(AXUIElement, Int)] = [(self, 0)], scanned = 0
        while !queue.isEmpty && scanned < 400 {
            let (e, depth) = queue.removeFirst(); scanned += 1
            if (e.attr(kAXRoleAttribute) as String?) == (kAXTabGroupRole as String) { return true }
            if depth < 7 { for k in (e.attr(kAXChildrenAttribute) as [AXUIElement]?) ?? [] { queue.append((k, depth + 1)) } }
        }
        return false
    }
}

func near(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
}

// MARK: - Sidebar views

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class AvatarButton: NSView {
    let index: Int
    let photo: NSImage?
    let initial: String
    var tint: NSColor = .white { didSet { needsDisplay = true } }
    var active = false { didSet { if active != oldValue { needsDisplay = true } } }
    var onClick: ((Int) -> Void)?
    var onMenu: ((Int, String) -> Void)?

    init(index: Int, profile: Profile, side: CGFloat) {
        self.index = index
        self.photo = profile.photo
        self.initial = String(profile.name.prefix(1)).uppercased()
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        toolTip = index < 9 ? "\(profile.name)  ⌃⌥\(index + 1)" : profile.name
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // A press that moves is a reorder; one that doesn't is a click.
    var pressY: CGFloat?
    var dragging = false
    var onDrag: ((Int, CGFloat) -> Void)?
    var onDrop: ((Int) -> Void)?
    override func mouseDown(with event: NSEvent) { pressY = event.locationInWindow.y; dragging = false }
    override func mouseDragged(with event: NSEvent) {
        guard let pressY, let parent = superview else { return }
        if abs(event.locationInWindow.y - pressY) > 4 { dragging = true }
        if dragging { onDrag?(index, parent.convert(event.locationInWindow, from: nil).y) }
    }
    override func mouseUp(with event: NSEvent) {
        if dragging { onDrop?(index) } else if pressY != nil { onClick?(index) }
        pressY = nil; dragging = false
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (n, title) in ["New window", "Change photo", "", "Remove from sidebar"].enumerated() {
            if title.isEmpty { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: title, action: #selector(menuPicked(_:)), keyEquivalent: "")
            item.target = self; item.tag = n
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc func menuPicked(_ item: NSMenuItem) { onMenu?(index, item.title) }

    override func draw(_ dirtyRect: NSRect) {
        // The active profile sits on a lighter tile.
        if active {
            tint.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 3), xRadius: 10, yRadius: 10).fill()
        }
        let d = bounds.width - 22
        let circle = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: circle).addClip()
        if let photo {
            photo.draw(in: circle, from: .zero, operation: .sourceOver, fraction: active ? 1 : 0.7)
        } else {
            NSColor(white: 0.4, alpha: 1).setFill()
            circle.fill()
            let s = NSAttributedString(string: initial, attributes: [
                .font: NSFont.systemFont(ofSize: d * 0.45, weight: .semibold), .foregroundColor: NSColor.white])
            let sz = s.size()
            s.draw(at: NSPoint(x: circle.midX - sz.width / 2, y: circle.midY - sz.height / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class GearButton: NSImageView {
    var onClick: ((NSView) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?(self) }
}

// MARK: - Controller

final class Controller: NSObject, NSApplicationDelegate {
    var profiles: [Profile] = []
    var panel: NSPanel!
    var buttons: [AvatarButton] = []
    let gear = GearButton()
    var color: NSColor { NSColor(hex: Settings.colorHex) }
    var sidebarWidth: CGFloat { Settings.width }
    /// Windows last seen on another monitor. One of these coming back joins its profile's main window.
    var released: Set<AXUIElement> = []
    var merging = false

    var chrome: NSRunningApplication?
    var chromeAX: AXUIElement?
    var observer: AXObserver?

    /// Windows already seen as one of the shown profiles. A window not yet in here is new and gets pulled in.
    var seen: Set<AXUIElement> = []
    /// Windows confirmed to be normal browser windows (checked once each).
    var browserWindows: Set<AXUIElement> = []
    /// Windows whose title changes we listen to.
    var titled: Set<AXUIElement> = []
    /// The frame Chrome settled on after a snap, in case it would not take the exact one asked for.
    var settled: [AXUIElement: CGRect] = [:]
    /// Snap tries per window since it last sat in place.
    var attempts: [AXUIElement: Int] = [:]
    /// Where a window was at the last look, while it is on its way to the target.
    var moving: [AXUIElement: CGRect] = [:]
    var recheckQueued = false
    var refreshQueued = false
    var trustTimer: Timer?
    let selfTest = CommandLine.arguments.contains("--selftest")
    let debug = CommandLine.arguments.contains("--debug")

    // Main display, where the sidebar and Chrome live.
    var screen: NSScreen { NSScreen.screens[0] }
    /// Where Chrome goes, in the top-left coordinates the Accessibility API uses.
    var chromeFrame: CGRect {
        let vf = screen.visibleFrame
        return CGRect(x: vf.minX + sidebarWidth, y: screen.frame.height - vf.maxY,
                      width: vf.width - sidebarWidth, height: vf.height)
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        profiles = loadProfiles()
        buildPanel()
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        log("launched, accessibility \(trusted ? "granted" : "not granted yet")")
        if trusted { start() } else {
            trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
                guard AXIsProcessTrusted() else { return }
                t.invalidate()
                log("accessibility granted")
                self?.start()
            }
        }
    }

    func start() {
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        wc.addObserver(self, selector: #selector(appQuit(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        wc.addObserver(self, selector: #selector(queueRefresh), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        wc.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // A drag ends on mouse up: that is when a moved window is judged.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.settled.removeAll(); self?.attempts.removeAll(); self?.moving.removeAll(); self?.queueRefresh()
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: chromeBundleID).first { attach(app) }
        installHotKeys()
        refresh()
        if selfTest { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.runSelfTest() } }
    }

    // MARK: Panel

    /// One window the size of the screen: the profile strip on the left, and the same colour behind Chrome
    /// so its rounded corners sit in a frame. It belongs to Chrome's desktop and slides with it.
    func buildPanel() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.contentView = FlippedView()
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        gear.toolTip = "Settings"
        gear.onClick = { [weak self] v in self?.showSettings(from: v) }
        applySettings()
    }

    /// Rebuilds the strip from the current settings.
    func applySettings() {
        profiles = loadProfiles()
        panel.backgroundColor = color
        buttons.forEach { $0.removeFromSuperview() }
        buttons = profiles.enumerated().map { i, p in
            let b = AvatarButton(index: i, profile: p, side: sidebarWidth)
            b.tint = color.foreground
            b.onClick = { [weak self] i in self?.clicked(i) }
            b.onMenu = { [weak self] i, choice in self?.profileMenu(i, choice) }
            b.onDrag = { [weak self] i, y in self?.dragged(i, toY: y) }
            b.onDrop = { [weak self] _ in self?.dropped() }
            panel.contentView!.addSubview(b)
            return b
        }
        gear.contentTintColor = color.foreground.withAlphaComponent(0.6)
        gear.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: sidebarWidth * 0.3, weight: .regular)
        if gear.superview == nil { panel.contentView!.addSubview(gear) }
        layoutPanel()
        settled.removeAll(); attempts.removeAll(); moving.removeAll()
        queueRefresh()
    }

    func layoutPanel() {
        let vf = screen.visibleFrame
        panel.setFrame(vf, display: true)
        for (i, b) in buttons.enumerated() { b.frame.origin = NSPoint(x: 0, y: 8 + CGFloat(i) * sidebarWidth) }
        gear.frame = NSRect(x: 0, y: vf.height - sidebarWidth, width: sidebarWidth, height: sidebarWidth)
    }

    func profileMenu(_ index: Int, _ choice: String) {
        switch choice {
        case "New window": open(url: nil, inProfile: index)
        case "Change photo": open(url: photoSettingsURL, inProfile: index)
        default:
            Settings.profileDirs.removeAll { $0 == profiles[index].dir }
            applySettings()
        }
    }

    // MARK: Keyboard: Control-Option-1 to 9 switch to the profile in that position, from any app

    func installHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, refcon in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let c = Unmanaged<Controller>.fromOpaque(refcon!).takeUnretainedValue()
            if Int(id.id) < c.profiles.count { c.clicked(Int(id.id)) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, key) in keys.enumerated() {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x43534442, id: UInt32(i)),
                                             GetApplicationEventTarget(), 0, &ref)
            if status != noErr { log("shortcut \(i + 1) not available (\(status))") }
        }
    }

    // MARK: Reordering (drag a photo up or down)

    var dragOrder: [Int]?

    func dragged(_ index: Int, toY y: CGFloat) {
        let slot = max(0, min(buttons.count - 1, Int((y - 8) / sidebarWidth)))
        var order = Array(buttons.indices).filter { $0 != index }
        order.insert(index, at: slot)
        dragOrder = order
        for (pos, i) in order.enumerated() where i != index { buttons[i].frame.origin.y = 8 + CGFloat(pos) * sidebarWidth }
        buttons[index].frame.origin.y = y - sidebarWidth / 2
    }

    func dropped() {
        if let order = dragOrder { Settings.profileDirs = order.map { profiles[$0].dir } }
        dragOrder = nil
        applySettings()
    }

    // MARK: Settings menu

    func showSettings(from view: NSView) {
        let menu = NSMenu()
        func sub(_ title: String) -> NSMenu {
            let m = NSMenu()
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
            return m
        }
        func add(_ m: NSMenu, _ title: String, _ action: Selector, _ value: Any?, on: Bool) {
            let it = m.addItem(withTitle: title, action: action, keyEquivalent: "")
            it.target = self; it.representedObject = value; it.state = on ? .on : .off
        }
        let colors = sub("Color")
        for t in themes { add(colors, t.name, #selector(pickColor(_:)), t.hex, on: t.hex == Settings.colorHex) }
        colors.addItem(.separator())
        add(colors, "Custom…", #selector(pickCustomColor), nil, on: !themes.contains { $0.hex == Settings.colorHex })
        let size = sub("Size")
        for z in sizes { add(size, z.name, #selector(pickSize(_:)), z.width, on: z.width == sidebarWidth) }
        let shown = sub("Profiles")
        for p in allChromeProfiles() { add(shown, p.name, #selector(toggleProfile(_:)), p.dir, on: Settings.profileDirs.contains(p.dir)) }
        add(menu, "Start at login", #selector(toggleLogin), nil, on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add(menu, "Quit Chrome Sidebar", #selector(quit), nil, on: false)
        menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.maxX, y: view.bounds.midY), in: view)
    }

    @objc func pickColor(_ item: NSMenuItem) { Settings.colorHex = item.representedObject as! String; applySettings() }
    @objc func pickCustomColor() {
        let cp = NSColorPanel.shared
        cp.color = color
        cp.showsAlpha = false
        cp.setTarget(self); cp.setAction(#selector(customColorChanged(_:)))
        NSApp.activate(ignoringOtherApps: true)
        cp.makeKeyAndOrderFront(nil)
    }
    @objc func customColorChanged(_ cp: NSColorPanel) { Settings.colorHex = cp.color.hex; applySettings() }
    @objc func pickSize(_ item: NSMenuItem) { Settings.width = item.representedObject as! CGFloat; applySettings() }
    @objc func toggleProfile(_ item: NSMenuItem) {
        let dir = item.representedObject as! String
        var dirs = Settings.profileDirs
        if let i = dirs.firstIndex(of: dir) { dirs.remove(at: i) } else { dirs.append(dir) }
        Settings.profileDirs = dirs
        seen.removeAll()
        applySettings()
    }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { log("start at login: \(error.localizedDescription)") }
    }
    @objc func quit() { NSApp.terminate(nil) }

    /// Chrome coming forward is a good moment to pick up a changed photo, or a profile added or removed.
    @objc func appActivated(_ n: Notification) {
        let known = allChromeProfiles().map(\.dir)
        if profiles.map(\.dir) != Settings.profileDirs.filter(known.contains) || profiles.contains(where: { photoDate($0.dir) != $0.photoDate }) { applySettings() }
        queueRefresh()
    }

    @objc func screensChanged() { layoutPanel(); queueRefresh() }

    // MARK: Chrome process

    @objc func appLaunched(_ n: Notification) {
        // Opening a page in a profile starts a short-lived second Chrome that hands off and exits: not ours.
        guard chrome == nil || chrome!.isTerminated else { return }
        if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == chromeBundleID { attach(app) }
    }

    @objc func appQuit(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier == chrome?.processIdentifier else { return }
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observer = nil; chrome = nil; chromeAX = nil
        seen.removeAll(); titled.removeAll(); browserWindows.removeAll(); released.removeAll(); settled.removeAll(); attempts.removeAll(); moving.removeAll()
        refresh()
    }

    func attach(_ app: NSRunningApplication) {
        chrome = app
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        chromeAX = ax
        var o: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            Unmanaged<Controller>.fromOpaque(refcon!).takeUnretainedValue().queueRefresh()
        }
        guard AXObserverCreate(app.processIdentifier, callback, &o) == .success, let o else { log("could not observe Chrome"); return }
        observer = o
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
                  kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
                  kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification,
                  kAXApplicationHiddenNotification, kAXApplicationShownNotification] {
            AXObserverAddNotification(o, ax, n as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
        queueRefresh()
    }

    // MARK: Reconcile

    /// Every trigger lands here; refresh() then makes the screen match the rules, however many triggers arrived.
    @objc func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { self.refreshQueued = false; self.refresh() }
    }

    /// When a screen reader or automation tool has switched on Chrome's "enhanced" accessibility mode,
    /// Chrome animates every frame change slowly. Window managers switch it off for the move, then put it back.
    func snap(_ w: AXUIElement, to frame: CGRect) {
        let enhanced: Bool = chromeAX?.attr("AXEnhancedUserInterface") ?? false
        if enhanced, let chromeAX { AXUIElementSetAttributeValue(chromeAX, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        w.setFrame(frame)
        if enhanced, let chromeAX { AXUIElementSetAttributeValue(chromeAX, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    /// One more look shortly after a snap, for a window that stops without saying so.
    func recheckSoon() {
        guard !recheckQueued else { return }
        recheckQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.recheckQueued = false; self.refresh() }
    }

    struct Win { let ax: AXUIElement; let profile: Int; let frame: CGRect; let minimized: Bool }

    /// Chrome's windows that belong to the shown profiles, front to back.
    func managedWindows() -> [Win] {
        guard let chromeAX, let all: [AXUIElement] = chromeAX.attr(kAXWindowsAttribute) else { return [] }
        var out: [Win] = []
        for w in all {
            if !titled.contains(w), let o = observer {
                titled.insert(w)
                AXObserverAddNotification(o, w, kAXTitleChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
            }
            guard let title: String = w.attr(kAXTitleAttribute), let p = profileIndex(forTitle: title, in: profiles),
                  let frame = w.frame, isBrowserWindow(w) else { continue }
            out.append(Win(ax: w, profile: p, frame: frame, minimized: w.attr(kAXMinimizedAttribute) ?? false))
        }
        let alive = Set(all)
        seen.formIntersection(alive); titled.formIntersection(alive); browserWindows.formIntersection(alive); released.formIntersection(alive)
        settled = settled.filter { alive.contains($0.key) }
        attempts = attempts.filter { alive.contains($0.key) }
        moving = moving.filter { alive.contains($0.key) }
        return out
    }

    func isBrowserWindow(_ w: AXUIElement) -> Bool {
        if browserWindows.contains(w) { return true }
        guard w.hasTabStrip else { return false }
        browserWindows.insert(w)
        return true
    }

    func isSnapped(_ w: Win) -> Bool {
        near(w.frame, chromeFrame) || settled[w.ax].map { near(w.frame, $0) } == true
    }

    func refresh() {
        guard AXIsProcessTrusted() else { return }
        let target = chromeFrame
        let dragging = NSEvent.pressedMouseButtons & 1 == 1
        var wins = managedWindows()
        for (i, w) in wins.enumerated() {
            let isNew = seen.insert(w.ax).inserted
            if dragging || w.minimized || (w.ax.attr("AXFullScreen") ?? false) { continue }
            // New windows are pulled in from anywhere. Known ones only while they sit on the main display,
            // so a window dragged to another monitor stays there.
            let onMain = isOnMain(w.frame)
            if !onMain && !isNew { released.insert(w.ax); continue }
            if onMain, released.remove(w.ax) != nil, !merging,
               let home = wins.first(where: { $0.profile == w.profile && $0.ax != w.ax && !$0.minimized && isOnMain($0.frame) && !released.contains($0.ax) }) {
                merge(w, into: home)
                continue
            }
            guard !isSnapped(w) else { continue }
            // macOS can animate a move, so a window is only judged once it has stopped:
            // still moving since the last look means wait; stopped short means ask again.
            defer { recheckSoon() }
            if let last = moving[w.ax], last != w.frame { moving[w.ax] = w.frame; continue }
            attempts[w.ax, default: 0] += 1
            if attempts[w.ax]! > 5 { settled[w.ax] = w.frame; log("window would not take the frame, left at \(w.frame)"); continue }
            snap(w.ax, to: target)
            if let f = w.ax.frame {
                moving[w.ax] = f
                wins[i] = Win(ax: w.ax, profile: w.profile, frame: f, minimized: false)
            }
        }
        for w in wins where near(w.frame, target) { attempts[w.ax] = nil; moving[w.ax] = nil }
        // The profile on top beside the sidebar is the active one.
        let front = wins.first { !$0.minimized && isSnapped($0) }
        if debug, let f = front, !buttons[f.profile].active { log("front is \(profiles[f.profile].name)") }
        for b in buttons { b.active = b.index == front?.profile }
        // The panel stays on Chrome's desktop. It is only touched when Chrome is on the desktop in view
        // and the panel is not, or when the panel is in view and Chrome has gone.
        let chromeHere = snappedWindowOnThisDesktop()
        let panelHere = panel.isVisible && panel.isOnActiveSpace
        if chromeHere && !panelHere { panel.orderOut(nil); panel.orderFrontRegardless() }
        if !chromeHere && panelHere { panel.orderOut(nil) }
    }

    func isOnMain(_ f: CGRect) -> Bool {
        CGRect(x: 0, y: 0, width: screen.frame.width, height: screen.frame.height).contains(CGPoint(x: f.midX, y: f.midY))
    }

    // MARK: Merging

    /// Reopens every tab of `w` in `home` (same profile), then closes `w` once all of them are there.
    /// Chrome's scripting cannot truly move a tab (its "move" makes a blank tab and destroys the original),
    /// so the pages reload. Chrome's script windows are in front-to-back order, so the two are raised to be
    /// first and second.
    func merge(_ w: Win, into home: Win) {
        guard let wTitle: String = w.ax.attr(kAXTitleAttribute), let homeTitle: String = home.ax.attr(kAXTitleAttribute) else { return }
        merging = true
        AXUIElementPerformAction(home.ax, kAXRaiseAction as CFString)
        AXUIElementPerformAction(w.ax, kAXRaiseAction as CFString)
        let script = """
        on run argv
          tell application "Google Chrome"
            set s to window 1
            set t to window 2
            if (item 1 of argv) does not start with (name of s) or (item 2 of argv) does not start with (name of t) then return "skipped: windows not in the expected order"
            set sid to id of s
            set tid to id of t
            set urls to URL of every tab of s
            set n to count of urls
            set had to count tabs of t
            set keep to had + (active tab index of s)
            repeat with u in urls
              make new tab at end of tabs of window id tid with properties {URL:(u as text)}
            end repeat
            if (count tabs of window id tid) is not had + n then return "stopped: not every tab arrived, nothing closed"
            repeat with i from 1 to n
              if (URL of tab (had + i) of window id tid) is not (item i of urls as text) then return "stopped: a tab did not match, nothing closed"
            end repeat
            set active tab index of window id tid to keep
            close window id sid
            return "merged " & n & " tabs"
          end tell
        end run
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script, wTitle, homeTitle]
        p.standardOutput = out; p.standardError = out
        p.terminationHandler = { [weak self] _ in
            let result = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                log("merge: \(result)")
                self?.merging = false
                self?.queueRefresh()
            }
        }
        do { try p.run() } catch { merging = false; log("merge: \(error.localizedDescription)") }
    }

    /// True when a snapped Chrome window is on the desktop currently showing (other desktops don't count).
    func snappedWindowOnThisDesktop() -> Bool {
        guard let pid = chrome?.processIdentifier, chrome?.isHidden == false,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let targets = [chromeFrame] + Array(settled.values)
        return list.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            return targets.contains { near(r, $0) }
        }
    }

    // MARK: Switching

    func clicked(_ index: Int) {
        if debug { log("clicked \(profiles[index].name)") }
        let wins = managedWindows()
        let mine = wins.filter { $0.profile == index }
        guard !mine.isEmpty else {
            for b in buttons { b.active = b.index == index }
            openProfile(index)
            return
        }
        // Clicking the profile already in front steps to its next window.
        let front = wins.first { !$0.minimized && isSnapped($0) }
        let alreadyFront = front?.profile == index && chrome?.isActive == true
        let pick = (alreadyFront && mine.count > 1) ? mine.last! : mine.first!
        for b in buttons { b.active = b.index == index }
        if pick.minimized { AXUIElementSetAttributeValue(pick.ax, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementPerformAction(pick.ax, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(pick.ax, kAXMainAttribute as CFString, kCFBooleanTrue)
        chrome?.activate()
        queueRefresh()
    }

    /// Chrome's own Profiles menu: goes to the profile's window wherever it is (another desktop included),
    /// or opens one if it has none.
    func pressProfilesMenuItem(_ index: Int) -> Bool {
        guard let bar: AXUIElement = chromeAX?.attr(kAXMenuBarAttribute),
              let titles: [AXUIElement] = bar.attr(kAXChildrenAttribute),
              let menuTitle = titles.first(where: { ($0.attr(kAXTitleAttribute) as String?) == "Profiles" }),
              let menu = (menuTitle.attr(kAXChildrenAttribute) as [AXUIElement]?)?.first,
              let items: [AXUIElement] = menu.attr(kAXChildrenAttribute) else { return false }
        let name = profiles[index].name
        guard let item = items.first(where: {
            let t: String = $0.attr(kAXTitleAttribute) ?? ""
            return t == name || t.hasSuffix("(\(name))")
        }) else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    /// Called when the profile has no window on this desktop.
    func openProfile(_ index: Int) {
        if chrome != nil, pressProfilesMenuItem(index) { chrome?.activate(); return }
        open(url: nil, inProfile: index)
    }

    /// Opens a window (or the given page) in a profile by launching Chrome with that profile named.
    func open(url: String?, inProfile index: Int) {
        let args = ["--profile-directory=\(profiles[index].dir)"] + (url.map { [$0] } ?? [])
        if let chrome, let exe = chrome.executableURL {
            // Chrome is running: a second launch hands the request to it and exits.
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            do { try p.run() } catch { log("open profile: \(error.localizedDescription)") }
            chrome.activate()
        } else if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeBundleID) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.arguments = args
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg)
        }
    }

    // MARK: Self test (run with --selftest; writes to the log)

    func runSelfTest() {
        var t = Date()
        if managedWindows().isEmpty {
            // Chrome is on another desktop: go there first.
            chrome?.activate()
            while managedWindows().isEmpty && Date().timeIntervalSince(t) < 4 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            log("selftest: went to Chrome's desktop in \(ms(t)) ms")
            refresh()
            t = Date()
        }
        let wins = managedWindows()
        log("selftest: enhanced mode \((chromeAX?.attr("AXEnhancedUserInterface") as Bool?) ?? false)")
        log("selftest: read \(wins.count) windows in \(ms(t)) ms; target \(chromeFrame)")
        for w in wins {
            log("selftest: \(profiles[w.profile].name) frame \(w.frame) snapped \(isSnapped(w)) minimized \(w.minimized)")
        }
        if let chromeAX {
            var v: CFTypeRef?
            let e = AXUIElementCopyAttributeValue(chromeAX, kAXWindowsAttribute as CFString, &v)
            log("selftest: windows call result \(e.rawValue), count \((v as? [AXUIElement])?.count ?? -1), chrome pid \(chrome?.processIdentifier ?? 0)")
        }
        if let all: [AXUIElement] = chromeAX?.attr(kAXWindowsAttribute) {
            for w in all {
                let title: String = w.attr(kAXTitleAttribute) ?? ""
                let suffix = title.range(of: " - Google Chrome - ", options: .backwards).map { String(title[$0.upperBound...]) } ?? "(none)"
                log("selftest: window suffix '\(suffix)' subrole \((w.attr(kAXSubroleAttribute) as String?) ?? "?") tab strip \(w.hasTabStrip)")
            }
        }
        if CommandLine.arguments.contains("--mergetest") {
            // Two throwaway windows in the profile in front; merge one into the other; expect one window, two tabs.
            func osa(_ src: String) -> String {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", src]
                p.standardOutput = out; p.standardError = out
                try? p.run(); p.waitUntilExit()
                return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            _ = osa("tell application \"Google Chrome\"\nset a to make new window\nset URL of active tab of a to \"https://example.com/?sidebar-test-a\"\nset b to make new window\nset URL of active tab of b to \"https://example.org/?sidebar-test-b1\"\nmake new tab at end of tabs of b with properties {URL:\"https://example.net/?sidebar-test-b2\"}\nend tell")
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            // b was made last, so it is in front: window 1 is b, window 2 is a.
            let ws = managedWindows()
            if ws.count >= 2 {
                merge(ws[0], into: ws[1])
                RunLoop.current.run(until: Date().addingTimeInterval(4))
            } else { log("selftest: merge test windows not found among \(ws.count)") }
            log("selftest: after merge " + osa("tell application \"Google Chrome\"\nset r to \"\"\nset doomed to {}\nrepeat with w in windows\nset us to URL of every tab of w\nset AppleScript's text item delimiters to \" \"\nset j to us as text\nif j contains \"sidebar-test\" then\nset r to r & \"test window: \" & j & \"; \"\nset end of doomed to id of w\nend if\nend repeat\nrepeat with i in doomed\nclose window id i\nend repeat\nreturn r\nend tell"))
            log("selftest: done"); return
        }
        // Time a switch to each open profile and back.
        let open = Array(profiles.indices)
        for i in open + open.prefix(1) {
            t = Date()
            clicked(i)
            var front: Int?
            while Date().timeIntervalSince(t) < 4 {
                front = managedWindows().first { !$0.minimized && isSnapped($0) }?.profile
                if front == i { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            }
            log("selftest: switch to \(profiles[i].name) \(front == i ? "took \(ms(t)) ms" : "FAILED")")
        }
        // Time a snap: nudge the front window, then watch refresh pull it back.
        settled.removeAll(); attempts.removeAll(); moving.removeAll()
        t = Date()
        refresh()
        var settleMs = -1
        while Date().timeIntervalSince(t) < 4 {
            if managedWindows().allSatisfy({ near($0.frame, chromeFrame) }) { settleMs = ms(t); break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        log("selftest: all windows in place \(settleMs >= 0 ? "after \(settleMs) ms" : "FAILED")")
        for w in managedWindows() { log("selftest: after settle \(profiles[w.profile].name) \(w.frame) in place \(near(w.frame, chromeFrame))") }
        if let w = managedWindows().first {
            snap(w.ax, to: chromeFrame.insetBy(dx: 120, dy: 90))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            settled.removeAll(); attempts.removeAll(); moving.removeAll()
            t = Date()
            refresh()
            var took = -1
            while Date().timeIntervalSince(t) < 3 {
                if let f = w.ax.frame, near(f, chromeFrame) { took = ms(t); break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            }
            log("selftest: snap back \(took >= 0 ? "took \(took) ms" : "FAILED") tries \(attempts[w.ax] ?? 0) frame \(String(describing: w.ax.frame))")
        }
        log("selftest: sidebar visible \(panel.isVisible); login item \(SMAppService.mainApp.status == .enabled)")
        log("selftest: done")
    }

    func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
}

extension AXUIElement: @retroactive Hashable {
    public static func == (a: AXUIElement, b: AXUIElement) -> Bool { CFEqual(a, b) }
    public func hash(into h: inout Hasher) { h.combine(CFHash(self)) }
}

let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
