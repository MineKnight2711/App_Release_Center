import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private static let customHeaderHeight: CGFloat = 52.0
  private static let trafficLightsContainerWidth: CGFloat = 84.0
  private static let trafficLightsStartX: CGFloat = 14.0
  private static let trafficLightsSpacing: CGFloat = 20.0

  private var windowChromeChannel: FlutterMethodChannel?
  private var lastReportedMaximized: Bool?
  private var lastReportedFullScreen: Bool?
  private var lastReportedFocused: Bool?

  override func awakeFromNib() {
    #if !DEBUG
    let diagnostic = CommandLine.arguments.contains { $0 == "web_view_title_bar" }
    if !diagnostic, let identifier = Bundle.main.bundleIdentifier,
       let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
      existing.activate(options: [.activateAllWindows])
      NSApp.terminate(nil)
      return
    }
    #endif
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    configureCustomWindowChrome()

    RegisterGeneratedPlugins(registry: flutterViewController)
    (NSApp.delegate as? AppDelegate)?.installBackground(flutterViewController.engine.binaryMessenger)
    installWindowChromeChannel(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.delegate = self
      self.layoutTrafficLights()
      self.emitWindowState(force: true)
    }
    self.zoom(nil)
  }

  private func configureCustomWindowChrome() {
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.isMovable = true
    self.isMovableByWindowBackground = false
    if #available(macOS 11.0, *) {
      self.titlebarSeparatorStyle = .none
    }
    // Match default Console dark surface before Flutter renders frame 1.
    self.appearance = NSAppearance(named: .darkAqua)
    self.backgroundColor = NSColor(
      srgbRed: 12.0 / 255.0,
      green: 16.0 / 255.0,
      blue: 28.0 / 255.0,
      alpha: 1.0
    )
    layoutTrafficLights()
  }

  private func installWindowChromeChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "amc/window_chrome",
      binaryMessenger: messenger
    )
    windowChromeChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "initialize":
        if let args = call.arguments as? [String: Any] {
          self.applyTheme(args)
        }
        self.layoutTrafficLights()
        result([
          "supported": true,
          "maximized": self.isZoomed,
          "fullScreen": self.isWindowFullScreen,
          "focused": self.isKeyWindow,
        ])
      case "applyTheme":
        if let args = call.arguments as? [String: Any] {
          self.applyTheme(args)
        }
        result(nil)
      case "startDrag":
        if let event = NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(nil)
      case "minimize":
        self.miniaturize(nil)
        result(nil)
      case "toggleMaximize":
        self.performZoom(nil)
        self.emitWindowState()
        result(nil)
      case "close":
        self.performClose(nil)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private var isWindowFullScreen: Bool {
    styleMask.contains(.fullScreen)
  }

  private func applyTheme(_ args: [String: Any]) {
    let isDark = (args["isDark"] as? Bool) ?? true
    self.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    if let rawColor = args["backgroundColor"] as? NSNumber {
      self.backgroundColor = Self.colorFromArgb(rawColor.uint32Value)
    }
    layoutTrafficLights()
  }

  private static func colorFromArgb(_ argb: UInt32) -> NSColor {
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
  }

  /// Centers the 3 native macOS traffic lights inside the 52pt unified AMC top
  /// bar and scopes `NSTitlebarContainerView` to the traffic-light zone so
  /// Flutter buttons across the rest of the header never lose clicks or hovers.
  private func layoutTrafficLights() {
    guard !isWindowFullScreen else { return }
    guard let closeBtn = standardWindowButton(.closeButton),
          let miniBtn = standardWindowButton(.miniaturizeButton),
          let zoomBtn = standardWindowButton(.zoomButton),
          let titlebarView = closeBtn.superview,
          let titlebarContainer = titlebarView.superview,
          let themeFrame = titlebarContainer.superview else {
      return
    }

    let headerHeight = Self.customHeaderHeight
    let containerWidth = min(Self.trafficLightsContainerWidth, themeFrame.bounds.width)
    let containerY = max(0.0, themeFrame.bounds.height - headerHeight)
    let targetContainerFrame = NSRect(
      x: 0.0,
      y: containerY,
      width: containerWidth,
      height: headerHeight
    )
    if titlebarContainer.frame != targetContainerFrame {
      titlebarContainer.frame = targetContainerFrame
    }
    let targetTitlebarFrame = NSRect(
      x: 0.0,
      y: 0.0,
      width: containerWidth,
      height: headerHeight
    )
    if titlebarView.frame != targetTitlebarFrame {
      titlebarView.frame = targetTitlebarFrame
    }

    let buttons = [closeBtn, miniBtn, zoomBtn]
    for (index, button) in buttons.enumerated() {
      let x = Self.trafficLightsStartX + CGFloat(index) * Self.trafficLightsSpacing
      let y = round((headerHeight - button.frame.height) / 2.0)
      let origin = NSPoint(x: x, y: y)
      if button.frame.origin != origin {
        button.setFrameOrigin(origin)
      }
    }
  }

  private func restoreNativeTitlebarWidthForFullScreen() {
    guard let closeBtn = standardWindowButton(.closeButton),
          let titlebarView = closeBtn.superview,
          let titlebarContainer = titlebarView.superview,
          let themeFrame = titlebarContainer.superview else {
      return
    }
    let defaultHeight: CGFloat = 28.0
    titlebarContainer.frame = NSRect(
      x: 0.0,
      y: max(0.0, themeFrame.bounds.height - defaultHeight),
      width: themeFrame.bounds.width,
      height: defaultHeight
    )
    titlebarView.frame = NSRect(
      x: 0.0,
      y: 0.0,
      width: themeFrame.bounds.width,
      height: defaultHeight
    )
  }

  private func emitWindowState(force: Bool = false) {
    let maximized = isZoomed
    let fullScreen = isWindowFullScreen
    let focused = isKeyWindow
    if !force &&
       lastReportedMaximized == maximized &&
       lastReportedFullScreen == fullScreen &&
       lastReportedFocused == focused {
      return
    }
    lastReportedMaximized = maximized
    lastReportedFullScreen = fullScreen
    lastReportedFocused = focused
    windowChromeChannel?.invokeMethod("stateChanged", arguments: [
      "maximized": maximized,
      "fullScreen": fullScreen,
      "focused": focused,
    ])
  }

  override func setFrame(_ frameRect: NSRect, display flag: Bool) {
    super.setFrame(frameRect, display: flag)
    layoutTrafficLights()
  }

  override func layoutIfNeeded() {
    super.layoutIfNeeded()
    layoutTrafficLights()
  }

  func windowDidResize(_ notification: Notification) {
    layoutTrafficLights()
    emitWindowState()
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    layoutTrafficLights()
    emitWindowState()
  }

  func windowWillEnterFullScreen(_ notification: Notification) {
    restoreNativeTitlebarWidthForFullScreen()
  }

  func windowDidEnterFullScreen(_ notification: Notification) {
    emitWindowState(force: true)
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.layoutTrafficLights()
      self.emitWindowState(force: true)
    }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    layoutTrafficLights()
    emitWindowState()
  }

  func windowDidResignKey(_ notification: Notification) {
    layoutTrafficLights()
    emitWindowState()
  }

  func windowDidDeminiaturize(_ notification: Notification) {
    layoutTrafficLights()
    emitWindowState()
  }

  // Flutter's window controller can replace the delegate after nib loading.
  // Own close itself so the policy remains effective in a packaged app.
  override func performClose(_ sender: Any?) { close() }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    close()
    return false
  }
  override func close() {
    guard let owner = NSApp.delegate as? AppDelegate else { super.close(); return }
    if owner.isQuitting { super.close() }
    else if owner.backgroundEnabled { orderOut(nil) }
    else { NSApp.terminate(nil) }
  }
}
