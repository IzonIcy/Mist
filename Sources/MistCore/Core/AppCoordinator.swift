import Foundation
import Combine
import CoreGraphics
import Carbon.HIToolbox

/// Glues the Core modules into a running system.
///
/// This is the only place that knows how the pieces fit together, so wiring a
/// change stays a single file. It is pure `MistCore` logic (no AppKit), which
/// keeps the app target a thin shell and lets this be reasoned about (and later
/// tested) in isolation.
public final class AppCoordinator {
    public let eventBus: EventPublishing
    private let logger: Logger
    private let configLoader: ConfigLoader

    private let windowManager = WindowManager()
    private let displayManager = DisplayManager()
    private let workspaceManager = WorkspaceManager()
    /// Layout selected by a `.layout` rule. Nil means use the config default.
    private var activeLayout: LayoutName?
    private var hotkeyManager: HotkeyManager?
    private var accessibilityMonitor: AccessibilityMonitor?
    /// Live handle for the CGEventTap; nil until permission is granted.
    private var eventTap: CFMachPort?

    // Accessibility stack. Discovered lazily so permission state and this wiring
    // stay coherent: discovery caches live AX elements, control applies them.
    private let trust: any AccessibilityTrustChecking
    private let discovery: AccessibilityWindowDiscovery
    private let windowControl: any WindowControling
    private let displayFrames: any DisplayFrameProviding

    private var currentConfig = MistConfig()
    private var hasAppliedConfig = false
    private var permissionGranted = false
    private var subscriptions: Set<AnyCancellable> = []
    private var lastMouseFocusAt: ContinuousClock.Instant?
    private var lastMouseFocusedWindowID: String?
    private var configWatcher: DispatchSourceFileSystemObject?
    private var ipcServer: MistSocketServer?
    /// The live arrangement. Only used when the active layout is `.tree`, but
    /// kept in sync either way so switching layouts does not start from empty.
    private var tilingTree = TilingTree()
    private var focusedTreeID: LayoutItemID?

    public init(eventBus: EventPublishing,
                logger: Logger = .shared,
                configLoader: ConfigLoader = ConfigLoader(),
                trust: any AccessibilityTrustChecking = SystemAccessibilityTrust(),
                displayFrames: any DisplayFrameProviding = CGDisplayFrameProvider()) {
        self.eventBus = eventBus
        self.logger = logger
        self.configLoader = configLoader
        self.trust = trust
        self.discovery = AccessibilityWindowDiscovery(trust: trust, logger: logger)
        self.windowControl = AccessibilityWindowControl(resolver: discovery, logger: logger)
        self.displayFrames = displayFrames
    }

    /// Brings the system up: load config, verify accessibility, start monitors,
    /// and wire events.
    public func bootstrap() {
        loadConfiguration()
        ensureActiveWorkspace()
        monitorAccessibility()
        wireEvents()
        if permissionGranted {
            refreshWindows() // already trusted (e.g. relaunch) → reconcile pro-actively
            startHotkeyTap()
        } else {
            trust.requestPermission()
        }
        watchConfigFile()
        startIPC()
        logger.info("Mist booted")
        logger.info("Windows reconciled after launch")
    }

    public func shutdown() {
        accessibilityMonitor?.stop()
        ipcServer?.stop()
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
        configWatcher?.cancel()
    }

    // MARK: command socket

    /// Starts the unix socket the `mist` CLI talks to. A failure here is
    /// logged, never fatal: the app still tiles and binds hotkeys without it.
    private func startIPC() {
        let router = MistCommandRouter(handler: self)
        let server = MistSocketServer(logger: logger) { router.route($0) }
        do {
            try server.start()
            ipcServer = server
        } catch {
            logger.error("Command socket did not start", error: error)
        }
    }

    /// Workspaces are the app's spine once they exist, so exactly one is always
    /// active. Without this a moved window is still "visible" because nothing is
    /// active, and switching workspaces would do nothing at all.
    private func ensureActiveWorkspace() {
        guard workspaceManager.activeWorkspaceID == nil else { return }
        let id = "1"
        if workspaceManager.workspace(id: id) == nil {
            workspaceManager.add(Workspace(id: id, name: id))
        }
        workspaceManager.switchTo(id)
    }

    // MARK: configuration

    private func loadConfiguration() {
        do {
            let config: MistConfig
            if let url = configLoader.defaultConfigURL() {
                config = try configLoader.load(from: url)
            } else {
                config = MistConfig()
            }
            apply(config)
        } catch {
            // Bad/missing config must never crash launch, and a *failed
            // reload* must never wipe the user's settings. First load falls
            // back to defaults; afterwards we keep the last-good config.
            logger.error("Failed to load config: \(String(describing: error))")
            if !hasAppliedConfig {
                logger.error("No previous config available, using defaults")
                apply(MistConfig())
            }
        }
    }

    private func apply(_ config: MistConfig) {
        currentConfig = config
        hasAppliedConfig = true
        let manager = HotkeyManager()
        do {
            try manager.setBindings(config.hotkeyBindings)
            hotkeyManager = manager
        } catch {
            logger.error("Hotkey conflict detected: \(String(describing: error))")
        }
    }

    /// Watches the config file so edits apply live. A parse failure keeps the
    /// last-good config (the watcher just waits for the next edit).
    private func watchConfigFile() {
        guard let url = configLoader.defaultConfigURL(), FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        // Re-arm on every change: DispatchSource consumes its descriptor's
        // interest after one fire when the file is replaced by an editor.
        let armWatcher: () -> Void = { [weak self] in
            guard let self else { return }
            self.configWatcher?.cancel()
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.loadConfiguration()
                self?.refreshWindows()
                self?.watchConfigFile()
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            self.configWatcher = source
        }
        armWatcher()
    }

    // MARK: accessibility

    private func monitorAccessibility() {
        let monitor = AccessibilityMonitor(trust: trust, eventBus: eventBus)
        accessibilityMonitor = monitor
        monitor.start()
        permissionGranted = monitor.isGranted
    }

    // MARK: focus-follows-mouse seam

    /// Whether the feature is switched on in config (the App layer checks
    /// this before installing its global event monitor).
    public var focusFollowsMouseEnabled: Bool {
        currentConfig.general.focusFollowsMouse
    }

    /// Current accessibility permission state.
    public var isAccessibilityGranted: Bool {
        permissionGranted
    }

    /// Focuses the managed window under `point` (top-left-origin CG coords),
    /// honoring the pure FocusFollowsMouse guards. Called by the App layer's
    /// global mouse monitor when the feature is enabled in config.
    public func focusWindow(at point: CGPoint) {
        guard currentConfig.general.focusFollowsMouse else { return }
        let windows = windowManager.windows
        let candidate = FocusFollowsMouse.window(at: point, in: windows)?.id
        let now = ContinuousClock.now
        guard FocusFollowsMouse.shouldFocus(
            candidateID: candidate,
            currentlyFocusedID: lastMouseFocusedWindowID,
            lastFocusedAt: lastMouseFocusAt,
            now: now
        ) else { return }

        lastMouseFocusAt = now
        if let candidate {
            lastMouseFocusedWindowID = candidate
            windowControl.focus(windowID: candidate)
        }
    }

    // MARK: event wiring

    private func wireEvents() {
        eventBus.events
            .sink { [weak self] event in self?.handle(event) }
            .store(in: &subscriptions)
    }

    private func handle(_ event: Event) {
        switch event {
        case .accessibilityPermissionChanged(let granted):
            logger.info("Accessibility permission \(granted ? "granted" : "revoked")")
            permissionGranted = granted
            if granted {
                refreshWindows()
                startHotkeyTap()
            } else {
                // Permission revoked mid-run: no AX calls until it flips back.
                windowManager.reconcile(with: [])
            }
        }
    }

    // MARK: reconcile + tile

    /// The core gesture: snapshot windows, apply config rules, reconcile the
    /// manager, compute a frame plan, and apply it. Called on boot, any time
    /// permission returns, and after a config edit.
    private func refreshWindows() {
        guard permissionGranted else { return }
        do {
            var windows = try discovery.scanWindows()
            applyRules(to: &windows)
            windowManager.reconcile(with: windows)
            syncTree(with: windows)
            applyWorkspaceVisibility(to: windows)
            retile(windows: windows)
        } catch {
            // Missing/changed permission mid-scan: not fatal, log and wait.
            logger.error("Window scan failed: \(String(describing: error))")
        }
    }

    /// Bakes matched-rule actions into the scanned windows before reconcile.
    /// Rules re-evaluate every scan, so the config stays the single source of
    /// truth for float/always-on-top state. Monitor/workspace/layout actions
    /// are now wired to the display and workspace managers.
    private func applyRules(to windows: inout [Window]) {
        guard !currentConfig.rules.isEmpty else { return }
        let engine = RuleEngine(rules: currentConfig.rules)
        let displays = displayManager.displays
        for index in windows.indices {
            for action in engine.actions(for: windows[index].snapshot) {
                switch action {
                case .float(let value):
                    windows[index].isFloating = value
                case .alwaysOnTop(let value):
                    windows[index].isAlwaysOnTop = value
                case .monitor(let displayIndex):
                    // Display index in config is 1-based; map to actual display.
                    let targetIndex = displayIndex - 1
                    if targetIndex >= 0 && targetIndex < displays.count {
                        let targetDisplay = displays[targetIndex]
                        // Move window to this display's workspace (or create one)
                        let workspaceID = "display-\(targetDisplay.id)"
                        if workspaceManager.workspace(id: workspaceID) == nil {
                            workspaceManager.add(Workspace(id: workspaceID, name: workspaceID, layout: .bsp, displayID: targetDisplay.id))
                        }
                        workspaceManager.move(windowID: windows[index].id, to: workspaceID)
                        displayManager.assign(workspace: workspaceID, to: targetDisplay.id)
                    }
                case .workspace(let workspaceID):
                    // Ensure workspace exists with a default layout
                    if workspaceManager.workspace(id: workspaceID) == nil {
                        workspaceManager.add(Workspace(id: workspaceID, name: workspaceID, layout: .bsp))
                    }
                    workspaceManager.move(windowID: windows[index].id, to: workspaceID)
                case .layout(let layoutName):
                    // Set layout on the window's current workspace (or active)
                    let windowID = windows[index].id
                    var targetWorkspaceID: String?
                    for ws in workspaceManager.workspaces where ws.windowIDs.contains(windowID) {
                        targetWorkspaceID = ws.id
                        break
                    }
                    targetWorkspaceID = targetWorkspaceID ?? workspaceManager.activeWorkspaceID
                    if let wsID = targetWorkspaceID,
                       var ws = workspaceManager.workspace(id: wsID) {
                        ws.layout = layoutName
                        workspaceManager.add(ws) // update
                    }
                    // A rule that matches the windows on screen should be visible
                    // in the tiling, not just recorded in a store.
                    activeLayout = layoutName
                }
            }
        }
    }

    /// Brings the tree in line with the windows the scan found: forget the ones
    /// that closed, add the new ones beside the focused window, and adopt the
    /// system's focused window when it is one of ours.
    private func syncTree(with windows: [Window]) {
        let present = Set(windows.map { LayoutItemID($0.id) })
        for id in tilingTree.leafIDs where !present.contains(id) {
            tilingTree.remove(id)
            if focusedTreeID == id { focusedTreeID = nil }
        }
        for window in windows {
            let id = LayoutItemID(window.id)
            guard !tilingTree.contains(id) else { continue }
            tilingTree.insert(id, nextTo: focusedTreeID, orientation: .horizontal)
            if focusedTreeID == nil { focusedTreeID = id }
        }
        if let focused = focusedWindowID().map(LayoutItemID.init), present.contains(focused) {
            focusedTreeID = focused
        }
        if let focusedTreeID, !tilingTree.contains(focusedTreeID) {
            self.focusedTreeID = tilingTree.leafIDs.first
        }
    }

    private var activeTreeID: LayoutItemID? {
        if let focusedTreeID, tilingTree.contains(focusedTreeID) { return focusedTreeID }
        return focusedWindowID().map(LayoutItemID.init)
    }

    /// The display rect the tree lays out into.
    private var treeFrame: CGRect? {
        displayFrames.displayFrame
    }

    private func retile(windows: [Window]) {
        guard let display = displayFrames.displayFrame else {
            logger.info("No display to tile onto yet")
            return
        }
        let visible = windows.filter { workspaceManager.windowIsVisible($0.id) }
        let layoutName = activeLayout ?? currentConfig.general.defaultLayout
        if layoutName == .tree {
            let frames = tilingTree.frames(in: display, config: layoutConfig)
                .filter { frame in visible.contains(where: { LayoutItemID($0.id) == frame.key }) }
            var plan: WindowPlan = [:]
            for (id, frame) in frames { plan[id.rawValue] = frame }
            windowControl.apply(plan)
            for (id, frame) in frames { windowManager.setFrame(frame, for: id.rawValue) }
            logger.debug("Applied \(plan.count) tree frames on \(windows.count) windows")
            return
        }
        let tiler = WindowTiler(
            display: display,
            layout: makeLayout(for: activeLayout ?? currentConfig.general.defaultLayout),
            config: layoutConfig
        )
        // Windows assigned to another workspace keep their current frame and
        // stop being re-tiled here.
        let plan = tiler.plan(for: visible)
        windowControl.apply(plan)
        for (id, frame) in plan { windowManager.setFrame(frame, for: id) }
        logger.debug("Applied \(plan.count) frames on \(windows.count) windows")
    }

    private var layoutConfig: LayoutConfig {
        LayoutConfig(gap: CGFloat(currentConfig.general.gap),
                     outerGap: CGFloat(currentConfig.general.outerGap))
    }

    // MARK: hotkeys

    // The tap callback runs on the main run loop only, so this handoff is
    // single-threaded in practice; unsafe-static keeps Swift 6 happy.
    nonisolated(unsafe) private static var activeCoordinator: AppCoordinator?

    /// Installs a HID-level key tap so configured bindings fire system-wide.
    /// Matched events are consumed; everything else passes through untouched.
    private func startHotkeyTap() {
        guard eventTap == nil else { return }
        Self.activeCoordinator = self
        let callback: CGEventTapCallBack = { _, type, event, _ in
            guard type == .keyDown,
                  AppCoordinator.activeCoordinator?.handleKeyEvent(event) == true else {
                return Unmanaged.passUnretained(event)
            }
            return nil // swallow the key we acted on
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            logger.error("Could not create hotkey event tap (input monitoring permission missing?)")
            return
        }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Returns true when the event matched a binding and was handled.
    private func handleKeyEvent(_ event: CGEvent) -> Bool {
        guard let hotkeyManager else { return false }
        var modifiers: ModifierMask = []
        if event.flags.contains(.maskCommand) { modifiers.insert(.command) }
        if event.flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if event.flags.contains(.maskControl) { modifiers.insert(.control) }
        if event.flags.contains(.maskShift) { modifiers.insert(.shift) }
        let key = Hotkey(keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)), modifiers: modifiers)
        guard let action = hotkeyManager.action(for: key) else { return false }
        performAction(action)
        return true
    }

    /// Dispatches a bound hotkey name to its behavior. The names are the
    /// binding keys from `[hotkeys]`, documented in the example config, plus
    /// one `preset:<name>` action per preset that declares a hotkey.
    private func performAction(_ action: String) {
        if let presetName = Preset.name(fromAction: action) {
            applyPreset(named: presetName)
            return
        }
        guard let hotkeyAction = HotkeyAction(rawValue: action) else {
            logger.debug("No behavior bound to hotkey action '\(action)'")
            return
        }
        switch hotkeyAction {
        case .focusLeft: focusDirectional(.left)
        case .focusRight: focusDirectional(.right)
        case .focusUp: focusDirectional(.up)
        case .focusDown: focusDirectional(.down)
        case .toggleFloat: toggleFloatFocused()
        case .workspace1: switchWorkspace("1")
        case .workspace2: switchWorkspace("2")
        case .workspace3: switchWorkspace("3")
        case .workspace4: switchWorkspace("4")
        case .workspace5: switchWorkspace("5")
        case .workspace6: switchWorkspace("6")
        case .workspace7: switchWorkspace("7")
        case .workspace8: switchWorkspace("8")
        case .workspace9: switchWorkspace("9")
        }
    }

    /// Tiles the windows a preset names and raises them, in the order the
    /// preset lists the apps. The report at info level names the bundle ids
    /// that had no window, which is the only place that outcome surfaces.
    private func applyPreset(named name: String) {
        guard let preset = currentConfig.presets.first(where: { $0.name == name }) else {
            logger.warning("Preset '\(name)' is not in the loaded config")
            return
        }
        guard permissionGranted else {
            logger.warning("Preset '\(name)' skipped: accessibility permission missing")
            return
        }
        guard let display = displayFrames.displayFrame else {
            logger.warning("Preset '\(name)' skipped: no display to tile onto")
            return
        }
        do {
            var windows = try discovery.scanWindows()
            applyRules(to: &windows)
            windowManager.reconcile(with: windows)
            let plan = PresetTiler(preset: preset, display: display, config: layoutConfig).plan(for: windows)
            // A window the workspace switch minimized is still in the plan, so
            // restore it before moving it or the frame lands on nothing.
            for windowID in plan.windowIDs {
                windowControl.setHidden(false, windowID: windowID)
            }
            windowControl.apply(plan.frames)
            for windowID in plan.windowIDs.reversed() {
                windowControl.focus(windowID: windowID)
            }
            var report = "Preset '\(name)' tiled \(plan.frames.count) window(s)"
            if !plan.missingBundleIDs.isEmpty {
                report += "; no window for \(plan.missingBundleIDs.joined(separator: ", "))"
            }
            logger.info(report)
        } catch {
            logger.error("Preset '\(name)' scan failed", error: error)
        }
    }

    /// Switches to `id`, creating the workspace the first time it is used.
    /// Visibility and tiling are re-derived from the new active workspace.
    private func switchWorkspace(_ id: String) {
        if workspaceManager.workspace(id: id) == nil {
            workspaceManager.add(Workspace(id: id, name: id))
        }
        workspaceManager.switchTo(id)
        refreshWindows()
    }

    /// Moves windows that belong to a workspace other than the active one past
    /// the bottom edge, and restores the ones that belong to it. Windows no
    /// workspace claims stay visible everywhere, so a config without workspace
    /// rules is unchanged.
    ///
    /// Parking replaced minimizing because a minimized window has to be animated
    /// back and can lose the frame it had, while a parked one keeps its size and
    /// comes back with a single frame set.
    private func applyWorkspaceVisibility(to windows: [Window]) {
        guard let display = displayFrames.displayFrame else { return }
        for window in windows {
            if workspaceManager.windowIsVisible(window.id) {
                windowControl.setHidden(false, windowID: window.id)
                continue
            }
            let parked = WindowParking.frame(for: window.frame, on: display)
            if WindowParking.isParked(window.frame, on: display) { continue }
            windowControl.apply([window.id: parked])
            windowManager.setFrame(parked, for: window.id)
        }
    }

    /// Focused-window lookup goes through the system-wide AX element, then is
    /// translated into a managed id via the discovery cache.
    private func focusedWindowID() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value else { return nil }
        // Type-check before downcasting. AX hands back whatever the focused app
        // felt like publishing, and a forced cast on a mismatch is a fatal error
        // that takes the event tap and the scan timer with it.
        guard let focusedElement = asAXUIElement(value) else {
            logger.debug("Focused window attribute was not an AXUIElement")
            return nil
        }
        return discovery.windowID(for: focusedElement)
    }

    private func focusDirectional(_ direction: FocusDirection) {
        if !focusNeighbor(direction) {
            logger.debug("No window to focus \(String(describing: direction))")
        }
    }

    private func focusNeighbor(_ direction: FocusDirection) -> Bool {
        let windows = windowManager.windows
        guard let target = WindowNavigation.nextWindow(from: focusedWindowID(), in: windows, direction: direction) else {
            return false
        }
        windowControl.focus(windowID: target.id)
        focusedTreeID = LayoutItemID(target.id)
        return true
    }

    private func toggleFloatFocused() {
        _ = toggleFloatingWindow()
    }

    private func toggleFloatingWindow() -> Bool {
        guard let id = focusedWindowID() ?? lastMouseFocusedWindowID ?? focusedTreeID?.rawValue else {
            logger.debug("toggle_float: no focused window")
            return false
        }
        let windows = windowManager.windows
        guard let current = windows.first(where: { $0.id == id }) else { return false }
        windowManager.setFloating(!current.isFloating, for: id)
        retile(windows: windowManager.windows)
        return true
    }
}

// MARK: - command socket

extension AppCoordinator: MistCommandHandling {
    /// Runs one parsed command on the main thread, where every piece of state it
    /// touches lives. The socket reads on a background queue, so the hop is
    /// explicit rather than assumed.
    public func handle(_ command: MistCommand) -> MistResponse {
        if Thread.isMainThread {
            return run(command)
        }
        // The coordinator is not Sendable, and every caller of this method hops
        // here through the box below, which is what makes the main-thread sync
        // safe rather than hopeful.
        let box = MainThreadBox(self)
        return DispatchQueue.main.sync { box.coordinator.run(command) }
    }

    private func run(_ command: MistCommand) -> MistResponse {
        switch command {
        case .focus(let direction):
            let moved = focusNeighbor(direction)
            return MistResponse(ok: moved,
                                message: moved ? "focused \(direction)" : "no window to focus \(direction)")
        case .split:
            guard let id = activeTreeID else {
                return .failure("no focused window to split")
            }
            tilingTree.split(id)
            retile(windows: windowManager.windows)
            return MistResponse(ok: true, message: "split \(id.rawValue)")

        case .resize(let direction, let points):
            guard let id = activeTreeID, let frame = treeFrame else {
                return .failure("no focused window to resize")
            }
            guard tilingTree.adjustWeight(id, direction: direction, points: points, in: frame, config: layoutConfig) else {
                return .failure("nothing to resize \(direction.rawValue) beside \(id.rawValue)")
            }
            retile(windows: windowManager.windows)
            return MistResponse(ok: true, message: "resized \(id.rawValue) \(direction.rawValue) by \(Int(points))")

        case .toggleFloat:
            let changed = toggleFloatingWindow()
            return MistResponse(ok: changed,
                                message: changed ? "toggled float" : "no focused window to toggle")
        case .workspaceFocus(let id):
            switchWorkspace(id)
            return MistResponse(ok: true, message: "workspace \(id)", state: commandState())
        case .workspaceMove(let id):
            guard let target = activeTreeID else {
                return .failure("no focused window to move")
            }
            let windowID = target.rawValue
            if workspaceManager.workspace(id: id) == nil {
                workspaceManager.add(Workspace(id: id, name: id))
            }
            workspaceManager.move(windowID: windowID, to: id)
            refreshWindows()
            return MistResponse(ok: true, message: "moved \(windowID) to \(id)", state: commandState())
        case .query:
            return MistResponse(ok: true, message: "state", state: commandState())
        case .reloadConfig:
            loadConfiguration()
            refreshWindows()
            return MistResponse(ok: true, message: "config reloaded")
        }
    }

    /// The snapshot `mist query` prints, in id order so two runs on the same
    /// desktop produce the same text.
    private func commandState() -> MistState {
        let workspaces = workspaceManager.workspaces.sorted { $0.id < $1.id }
        let active = workspaceManager.activeWorkspaceID
        var assignment: [String: String] = [:]
        for workspace in workspaces {
            for windowID in workspace.windowIDs {
                assignment[windowID] = workspace.id
            }
        }
        let windows = windowManager.windows
            .sorted { $0.id < $1.id }
            .map {
                MistWindowState(id: $0.id,
                                app: $0.appName,
                                title: $0.title,
                                floating: $0.isFloating,
                                workspace: assignment[$0.id],
                                frame: MistRect(x: $0.frame.minX,
                                                y: $0.frame.minY,
                                                width: $0.frame.width,
                                                height: $0.frame.height))
            }
        let workspaceStates = workspaces.map {
            MistWorkspaceState(id: $0.id,
                               active: $0.id == active,
                               layout: $0.layout.rawValue,
                               windows: $0.windowIDs.count)
        }
        return MistState(activeWorkspace: active, windows: windows, workspaces: workspaceStates)
    }
}

/// Carries the coordinator across the hop to the main queue.
///
/// The coordinator owns AX handles and mutable window state, so it is not
/// `Sendable`. This box is only ever constructed on the IPC queue and read
/// inside `DispatchQueue.main.sync`, which is the handoff, not a shared channel.
private final class MainThreadBox: @unchecked Sendable {
    let coordinator: AppCoordinator

    init(_ coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }
}
