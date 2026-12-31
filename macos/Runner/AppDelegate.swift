import Cocoa
import FlutterMacOS
import ServiceManagement

@main
class AppDelegate: FlutterAppDelegate {
  var backgroundEnabled = false
  private var statusItem: NSStatusItem?
  private var backgroundChannel: FlutterMethodChannel?
  #if !AMC_MAC_STORE
  private var goldWidgetChannel: FlutterMethodChannel?
  private var goldWidgetPanel: GoldWidgetPanel?
  #endif
  private var terminating = false
  private var quitting = false
  var isQuitting: Bool { quitting }
  private var backgroundActivity: NSObjectProtocol?
  private var buildActivity: NSObjectProtocol?
  private var poweringOff = false
  private var powerOffObserver: NSObjectProtocol?
  func installBackground(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "amc/background", binaryMessenger: messenger)
    backgroundChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "configure":
        let args = call.arguments as? [String: Any] ?? [:]
        self.backgroundEnabled = args["enabled"] as? Bool == true
        if args["arf"] as? Bool == true {
          if self.buildActivity == nil {
            self.buildActivity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "AMC Remote build host")
          }
        } else if let activity = self.buildActivity {
          ProcessInfo.processInfo.endActivity(activity)
          self.buildActivity = nil
        }
        if self.backgroundEnabled {
          if self.backgroundActivity == nil { self.backgroundActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "AMC background host") }
          if self.statusItem == nil {
            self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            self.statusItem?.button?.image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: "App Management Center")
          }
          let menu = NSMenu()
          var actions = [("Mở AMC", #selector(self.restoreAMC))]
          #if !AMC_MAC_STORE
          actions.append(("Giá vàng & xăng", #selector(self.openGoldWidgetDialog)))
          #endif
          actions.append(("Thoát AMC", #selector(self.quitAMC)))
          for (title, selector) in actions {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self; menu.addItem(item)
          }
          self.statusItem?.menu = menu
        } else {
          if let activity = self.backgroundActivity { ProcessInfo.processInfo.endActivity(activity) }
          self.backgroundActivity = nil
          if let item = self.statusItem { NSStatusBar.system.removeStatusItem(item) }
          self.statusItem = nil
          if NSApp.windows.allSatisfy({ !$0.isVisible }) { self.restoreAMC() }
        }
        result(nil)
      case "restore": self.restoreAMC(); result(nil)
      case "state": result(["enabled": self.backgroundEnabled, "statusItem": self.statusItem != nil,
                            "windowClass": self.mainFlutterWindow.map { String(describing: type(of: $0)) } ?? "none"])
      case "quitNow":
        self.quitting = true
        #if !AMC_MAC_STORE
        self.goldWidgetPanel?.hide()
        #endif
        result(nil)
        if self.terminating { NSApp.reply(toApplicationShouldTerminate: true) }
        else { NSApp.terminate(nil) }
      case "autostart":
        if #available(macOS 13.0, *) { result(SMAppService.mainApp.status == .enabled) }
        else { result(false) }
      case "setAutostart":
        let path = Bundle.main.bundleURL.path
        if call.arguments as? Bool == true && !path.hasPrefix("/Applications/") && !path.hasPrefix(NSHomeDirectory() + "/Applications/") {
          result(FlutterError(code: "autostart", message: "Cài AMC vào Applications trước khi bật khởi động cùng máy.", details: nil)); return
        }
        if #available(macOS 13.0, *) {
          do {
            if call.arguments as? Bool == true { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            result(nil)
          } catch { result(FlutterError(code: "autostart", message: error.localizedDescription, details: nil)) }
        } else { result(FlutterError(code: "autostart", message: "Cần macOS 13 trở lên.", details: nil)) }
      default: result(FlutterMethodNotImplemented)
      }
    }
    #if !AMC_MAC_STORE
    installGoldWidget(messenger)
    #endif
  }

  #if !AMC_MAC_STORE
  private func installGoldWidget(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "amc/gold_widget", binaryMessenger: messenger)
    goldWidgetChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "show":
        let args = call.arguments as? [String: Any] ?? [:]
        if self.goldWidgetPanel == nil {
          let panel = GoldWidgetPanel()
          panel.onAction = { [weak self] type in
            self?.goldWidgetChannel?.invokeMethod("action", arguments: ["type": type])
          }
          self.goldWidgetPanel = panel
        }
        self.goldWidgetPanel?.show(args)
        result(nil)
      case "hide":
        self.goldWidgetPanel?.hide()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
  #endif

  @objc private func restoreAMC() {
    NSApp.activate(ignoringOtherApps: true)
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
  }
  #if !AMC_MAC_STORE
  @objc private func openGoldWidgetDialog() {
    restoreAMC()
    backgroundChannel?.invokeMethod("open", arguments: "goldWidget")
  }
  #endif
  @objc private func quitAMC() { NSApp.terminate(nil) }
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitting || backgroundChannel == nil { return .terminateNow }
    if terminating { return .terminateLater }
    terminating = true
    // A shutdown or log-out must never wait on App Guard's password prompt.
    let arguments: Any? = poweringOff ? ["force": true] : nil
    backgroundChannel?.invokeMethod("quit", arguments: arguments) { [weak self] reply in
      guard let self = self, !self.quitting else { return }
      if reply as? Bool == false {
        // App Guard's password was not given: stay running.
        self.terminating = false
        NSApp.reply(toApplicationShouldTerminate: false)
        return
      }
      self.quitting = true; NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.poweringOff = true }
    // Refresh the Dock icon even when Launch Services cached an older build.
    if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
       let icon = NSImage(contentsOf: iconURL) {
      NSApplication.shared.applicationIconImage = icon
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return !backgroundEnabled
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

#if !AMC_MAC_STORE
// MARK: - Native Floating Gold Price Widget (macOS)

final class GoldWidgetPanel: NSObject, NSWindowDelegate {
  var onAction: ((String) -> Void)?

  private let panel: NSPanel
  private let cardView = GoldWidgetCardView(frame: NSRect(x: 0, y: 0, width: 318, height: 192))
  private var positioned = false

  override init() {
    panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 318, height: 192),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    super.init()
    panel.title = "AMC · Giá vàng & xăng"
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isMovableByWindowBackground = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.delegate = self

    cardView.onAction = { [weak self] type in self?.onAction?(type) }
    panel.contentView = cardView
  }

  func show(_ snapshot: [String: Any]) {
    let topmost = (snapshot["topmost"] as? Bool) ?? true
    let level: NSWindow.Level = topmost ? .floating : .normal
    if panel.level != level { panel.level = level }
    cardView.update(snapshot)
    if !panel.isVisible {
      positionIfNeeded()
      panel.orderFrontRegardless()
    }
  }

  func hide() {
    panel.orderOut(nil)
  }

  func windowDidMove(_ notification: Notification) {
    let origin = panel.frame.origin
    let defaults = UserDefaults.standard
    defaults.set(true, forKey: "amc.goldWidget.hasOrigin")
    defaults.set(Double(origin.x), forKey: "amc.goldWidget.x")
    defaults.set(Double(origin.y), forKey: "amc.goldWidget.y")
  }

  private func positionIfNeeded() {
    let size = panel.frame.size
    let defaults = UserDefaults.standard
    var origin = panel.frame.origin
    if !positioned {
      if defaults.bool(forKey: "amc.goldWidget.hasOrigin") {
        origin = NSPoint(
          x: defaults.double(forKey: "amc.goldWidget.x"),
          y: defaults.double(forKey: "amc.goldWidget.y")
        )
      } else if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
        origin = NSPoint(
          x: visible.maxX - size.width - 20,
          y: visible.maxY - size.height - 20
        )
      }
      positioned = true
    }
    let targetScreen = NSScreen.screens.first(where: { $0.frame.intersects(NSRect(origin: origin, size: size)) })
      ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
    if let visible = targetScreen?.visibleFrame {
      let clampedX = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - size.width))
      let clampedY = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - size.height))
      panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
    }
  }
}

final class GoldWidgetCardView: NSView {
  var onAction: ((String) -> Void)?
  private var snapshot: [String: Any] = [:]

  private let productButton = NSButton(frame: .zero)
  private let assetButton = NSButton(frame: .zero)
  private let pinButton = NSButton(frame: .zero)
  private let expandButton = NSButton(frame: .zero)
  private let closeButton = NSButton(frame: .zero)
  private let periodButton = NSButton(frame: .zero)
  private let refreshButton = NSButton(frame: .zero)

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { true }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    configureButtons()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    wantsLayer = true
    configureButtons()
  }

  private func configureButtons() {
    for button in [productButton, assetButton, pinButton, expandButton, closeButton, periodButton, refreshButton] {
      button.isBordered = false
      button.bezelStyle = .regularSquare
      button.target = self
      addSubview(button)
    }
    productButton.action = #selector(tapProduct)
    productButton.toolTip = "Đổi loại vàng (Miếng / Nhẫn SJC)"
    assetButton.action = #selector(tapAsset)
    assetButton.toolTip = "Chuyển sang Giá xăng dầu"
    pinButton.action = #selector(tapPin)
    expandButton.action = #selector(tapExpand)
    expandButton.toolTip = "Mở bảng chi tiết"
    closeButton.action = #selector(tapClose)
    closeButton.toolTip = "Tắt Widget giá vàng & xăng"
    periodButton.action = #selector(tapPeriod)
    periodButton.toolTip = "Đổi kỳ xem (Ngày / Tuần / Tháng / Năm)"
    refreshButton.action = #selector(tapRefresh)
    refreshButton.toolTip = "Làm mới"
  }

  @objc private func tapProduct() { onAction?("switchProduct") }
  @objc private func tapAsset() { onAction?("switchAsset") }
  @objc private func tapPin() { onAction?("toggleTopmost") }
  @objc private func tapExpand() { onAction?("openDialog") }
  @objc private func tapClose() { onAction?("close") }
  @objc private func tapPeriod() { onAction?("switchPeriod") }
  @objc private func tapRefresh() { onAction?("refresh") }

  func update(_ next: [String: Any]) {
    snapshot = next
    let theme = (next["theme"] as? String) ?? "console"
    let light = theme == "defaultTheme"
    let topmost = (next["topmost"] as? Bool) ?? true
    let loading = (next["loading"] as? Bool) == true
    let isFuel = (next["asset"] as? String) == "fuel"
    let canSwitchAsset = (next["canSwitchAsset"] as? Bool) == true
    let muted = light
      ? NSColor(calibratedRed: 0.39, green: 0.45, blue: 0.55, alpha: 1)
      : NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 1)
    let gold = light
      ? NSColor(calibratedRed: 0.69, green: 0.44, blue: 0.02, alpha: 1)
      : NSColor(calibratedRed: 0.95, green: 0.74, blue: 0.34, alpha: 1)
    let teal = light
      ? NSColor(calibratedRed: 0.06, green: 0.46, blue: 0.43, alpha: 1)
      : NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 1)
    let accent = isFuel ? teal : gold
    let altAccent = isFuel ? gold : teal

    productButton.toolTip = isFuel
      ? "Đổi loại xăng dầu (RON 95 / E5 / DO)"
      : "Đổi loại vàng (Miếng / Nhẫn SJC)"
    assetButton.isHidden = !canSwitchAsset
    assetButton.toolTip = isFuel ? "Chuyển sang Giá vàng SJC" : "Chuyển sang Giá xăng dầu"
    setSymbol(
      assetButton,
      name: isFuel ? "dollarsign.circle" : "fuelpump",
      tint: altAccent,
      pointSize: 11.5
    )
    pinButton.toolTip = topmost ? "Đang ghim nổi trên cùng" : "Ghim nổi trên cùng"
    setSymbol(pinButton, name: topmost ? "pin.fill" : "pin", tint: topmost ? accent : muted, pointSize: 11.5)
    expandButton.toolTip = isFuel ? "Mở bảng Giá xăng chi tiết" : "Mở bảng Giá vàng chi tiết"
    setSymbol(expandButton, name: "arrow.up.left.and.arrow.down.right", tint: muted, pointSize: 11.5)
    setSymbol(closeButton, name: "xmark", tint: muted, pointSize: 12)
    setSymbol(refreshButton, name: "arrow.clockwise", tint: muted, pointSize: 11.5)
    refreshButton.isHidden = loading
    productButton.title = ""
    periodButton.title = ""

    layoutControls()
    needsDisplay = true
  }

  private func setSymbol(_ button: NSButton, name: String, tint: NSColor, pointSize: CGFloat) {
    if let base = NSImage(systemSymbolName: name, accessibilityDescription: button.toolTip) {
      let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
      let img = (base.withSymbolConfiguration(config) ?? base).copy() as? NSImage
      img?.isTemplate = true
      button.image = img
      button.contentTintColor = tint
    }
  }

  private func layoutControls() {
    let isFuel = (snapshot["asset"] as? String) == "fuel"
    let canSwitchAsset = (snapshot["canSwitchAsset"] as? Bool) == true
    let productLabel = (snapshot["productLabel"] as? String) ?? (isFuel ? "RON 95-III" : "Miếng SJC")
    let font = NSFont.systemFont(ofSize: 11, weight: .bold)
    let textWidth = (productLabel as NSString).size(withAttributes: [.font: font]).width
    let pillW = ceil(textWidth) + 22

    closeButton.frame = NSRect(x: bounds.width - 31, y: 10, width: 20, height: 22)
    expandButton.frame = NSRect(x: closeButton.frame.minX - 22, y: 10, width: 20, height: 22)
    pinButton.frame = NSRect(x: expandButton.frame.minX - 22, y: 10, width: 20, height: 22)
    if canSwitchAsset {
      assetButton.frame = NSRect(x: pinButton.frame.minX - 22, y: 10, width: 20, height: 22)
      productButton.frame = NSRect(x: assetButton.frame.minX - pillW - 3, y: 10, width: pillW, height: 22)
    } else {
      assetButton.frame = .zero
      productButton.frame = NSRect(x: pinButton.frame.minX - pillW - 4, y: 10, width: pillW, height: 22)
    }
    refreshButton.frame = NSRect(x: bounds.width - 31, y: bounds.height - 28, width: 20, height: 20)

    let footerLabel = (snapshot["footerLabel"] as? String) ?? "Chênh "
    let legacySpread = (snapshot["spread"] as? String) ?? "—"
    let footerValue = (snapshot["footerValue"] as? String) ?? (legacySpread == "—" ? "—" : "\(legacySpread) tr")
    let footerText = footerLabel + footerValue
    let footerW = (footerText as NSString).size(withAttributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
    ]).width
    let periodLabel = (snapshot["periodLabel"] as? String) ?? "Tháng"
    let periodW = ceil((periodLabel as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 10, weight: .bold),
    ]).width) + 12
    periodButton.frame = NSRect(x: 13 + ceil(footerW) + 6, y: 163, width: periodW, height: 17)
  }

  override func mouseUp(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    let sparkRect = NSRect(x: 13, y: 106, width: bounds.width - 26, height: 50)
    if sparkRect.contains(pt) && event.clickCount == 1 {
      onAction?("openDialog")
      return
    }
    super.mouseUp(with: event)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    defer { ctx.restoreGState() }

    let theme = (snapshot["theme"] as? String) ?? "console"
    let light = theme == "defaultTheme"
    let cyber = theme == "cyber"
    let isFuel = (snapshot["asset"] as? String) == "fuel"

    let bgTop: NSColor
    let bgBottom: NSColor
    let tileBg: NSColor
    let border: NSColor
    let line: NSColor
    let primary: NSColor
    let muted: NSColor
    let gold: NSColor
    let teal: NSColor
    let blue: NSColor
    let green: NSColor
    let red: NSColor

    if light {
      bgTop = NSColor(calibratedWhite: 1.0, alpha: 0.98)
      bgBottom = NSColor(calibratedRed: 0.965, green: 0.97, blue: 0.98, alpha: 0.98)
      tileBg = NSColor(calibratedWhite: 1.0, alpha: 1.0)
      border = NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.88, alpha: 1.0)
      line = NSColor(calibratedRed: 0.88, green: 0.90, blue: 0.93, alpha: 1.0)
      primary = NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.15, alpha: 1.0)
      muted = NSColor(calibratedRed: 0.39, green: 0.45, blue: 0.55, alpha: 1.0)
      gold = NSColor(calibratedRed: 0.69, green: 0.44, blue: 0.02, alpha: 1.0)
      teal = NSColor(calibratedRed: 0.06, green: 0.46, blue: 0.43, alpha: 1.0)
      blue = NSColor(calibratedRed: 0.16, green: 0.41, blue: 0.80, alpha: 1.0)
      green = NSColor(calibratedRed: 0.01, green: 0.60, blue: 0.33, alpha: 1.0)
      red = NSColor(calibratedRed: 0.71, green: 0.14, blue: 0.26, alpha: 1.0)
    } else if cyber {
      bgTop = NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.20, alpha: 0.97)
      bgBottom = NSColor(calibratedRed: 0.04, green: 0.055, blue: 0.08, alpha: 0.98)
      tileBg = NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.22, alpha: 0.92)
      gold = NSColor(calibratedRed: 0.95, green: 0.74, blue: 0.34, alpha: 1.0)
      teal = NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 1.0)
      border = (isFuel ? teal : gold).withAlphaComponent(0.50)
      line = NSColor(calibratedRed: 0.22, green: 0.96, blue: 1.0, alpha: 0.22)
      primary = NSColor(calibratedRed: 0.91, green: 0.96, blue: 1.0, alpha: 1.0)
      muted = NSColor(calibratedRed: 0.61, green: 0.69, blue: 0.77, alpha: 1.0)
      blue = NSColor(calibratedRed: 0.47, green: 0.67, blue: 1.0, alpha: 1.0)
      green = NSColor(calibratedRed: 0.22, green: 1.0, blue: 0.08, alpha: 1.0)
      red = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.53, alpha: 1.0)
    } else {
      bgTop = NSColor(calibratedRed: 0.13, green: 0.155, blue: 0.20, alpha: 0.98)
      bgBottom = NSColor(calibratedRed: 0.07, green: 0.082, blue: 0.11, alpha: 0.99)
      tileBg = NSColor(calibratedRed: 0.13, green: 0.16, blue: 0.21, alpha: 0.95)
      border = NSColor(calibratedRed: 0.23, green: 0.27, blue: 0.33, alpha: 1.0)
      line = NSColor(calibratedRed: 0.17, green: 0.20, blue: 0.25, alpha: 1.0)
      primary = NSColor(calibratedRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0)
      muted = NSColor(calibratedRed: 0.58, green: 0.63, blue: 0.71, alpha: 1.0)
      gold = NSColor(calibratedRed: 0.95, green: 0.74, blue: 0.34, alpha: 1.0)
      teal = NSColor(calibratedRed: 0.18, green: 0.83, blue: 0.75, alpha: 1.0)
      blue = NSColor(calibratedRed: 0.47, green: 0.67, blue: 1.0, alpha: 1.0)
      green = NSColor(calibratedRed: 0.24, green: 0.75, blue: 0.55, alpha: 1.0)
      red = NSColor(calibratedRed: 0.90, green: 0.33, blue: 0.43, alpha: 1.0)
    }
    let accent = isFuel ? teal : gold

    // Outer rounded card
    let cardRect = bounds.insetBy(dx: 0.75, dy: 0.75)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 16, yRadius: 16)
    if let gradient = NSGradient(starting: bgTop, ending: bgBottom) {
      gradient.draw(in: cardPath, angle: 65)
    }
    border.setStroke()
    cardPath.lineWidth = 1.1
    cardPath.stroke()

    // Header badge + title
    let badgeRect = NSRect(x: 13, y: 9, width: 24, height: 24)
    let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 7, yRadius: 7)
    accent.withAlphaComponent(0.18).setFill()
    badgePath.fill()
    accent.withAlphaComponent(0.45).setStroke()
    badgePath.lineWidth = 1
    badgePath.stroke()

    if isFuel, let sym = NSImage(systemSymbolName: "fuelpump.fill", accessibilityDescription: "Xăng dầu") {
      let sizeCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
      let colorCfg = NSImage.SymbolConfiguration(paletteColors: [accent])
      let img = sym.withSymbolConfiguration(sizeCfg.applying(colorCfg)) ?? sym
      let drawRect = NSRect(
        x: badgeRect.midX - img.size.width / 2,
        y: badgeRect.midY - img.size.height / 2,
        width: img.size.width,
        height: img.size.height
      )
      img.draw(in: drawRect)
    } else {
      let coinDot = NSBezierPath(ovalIn: badgeRect.insetBy(dx: 6.5, dy: 6.5))
      accent.setStroke()
      coinDot.lineWidth = 1.8
      coinDot.stroke()
    }

    let titleText = (snapshot["title"] as? String) ?? (isFuel ? "Xăng dầu" : "Vàng SJC")
    let titleAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
      .foregroundColor: primary,
    ]
    (titleText as NSString).draw(at: NSPoint(x: 42, y: 13), withAttributes: titleAttrs)

    // Product pill button background
    let pillRect = productButton.frame
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
    accent.withAlphaComponent(light ? 0.10 : 0.15).setFill()
    pillPath.fill()
    accent.withAlphaComponent(0.38).setStroke()
    pillPath.lineWidth = 1
    pillPath.stroke()
    let productLabel = ((snapshot["productLabel"] as? String) ?? (isFuel ? "RON 95-III" : "Miếng SJC")) + " ⇄"
    let pillAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11, weight: .bold),
      .foregroundColor: primary,
    ]
    let pillTextSize = (productLabel as NSString).size(withAttributes: pillAttrs)
    (productLabel as NSString).draw(
      at: NSPoint(
        x: pillRect.midX - pillTextSize.width / 2,
        y: pillRect.midY - pillTextSize.height / 2
      ),
      withAttributes: pillAttrs
    )

    // Quote tiles
    let tileW = (bounds.width - 26 - 8) / 2
    let leftRect = NSRect(x: 13, y: 41, width: tileW, height: 57)
    let rightRect = NSRect(x: 13 + tileW + 8, y: 41, width: tileW, height: 57)

    let leftHighlight = (snapshot["leftHighlight"] as? Bool) ?? isFuel
    let rightHighlight = (snapshot["rightHighlight"] as? Bool) ?? !isFuel
    let leftLabel = (snapshot["leftLabel"] as? String) ?? (isFuel ? "Vùng 1" : "Mua vào")
    let rightLabel = (snapshot["rightLabel"] as? String) ?? (isFuel ? "Vùng 2" : "Bán ra")
    let leftPrice = (snapshot["leftPrice"] as? String) ?? (snapshot["buy"] as? String) ?? "—"
    let rightPrice = (snapshot["rightPrice"] as? String) ?? (snapshot["sell"] as? String) ?? "—"
    let leftChange = (snapshot["leftChange"] as? String) ?? (snapshot["buyChange"] as? String) ?? "—"
    let rightChange = (snapshot["rightChange"] as? String) ?? (snapshot["sellChange"] as? String) ?? "—"
    let leftTrend = (snapshot["leftTrend"] as? Int) ?? (snapshot["buyTrend"] as? Int) ?? 0
    let rightTrend = (snapshot["rightTrend"] as? Int) ?? (snapshot["sellTrend"] as? Int) ?? 0

    drawQuoteTile(
      rect: leftRect,
      label: leftLabel,
      price: leftPrice,
      change: leftChange,
      trend: leftTrend,
      accent: leftHighlight ? accent : blue,
      highlight: leftHighlight,
      tileBg: tileBg,
      line: line,
      primary: primary,
      muted: muted,
      green: green,
      red: red,
      light: light
    )
    drawQuoteTile(
      rect: rightRect,
      label: rightLabel,
      price: rightPrice,
      change: rightChange,
      trend: rightTrend,
      accent: rightHighlight ? accent : blue,
      highlight: rightHighlight,
      tileBg: tileBg,
      line: line,
      primary: primary,
      muted: muted,
      green: green,
      red: red,
      light: light
    )

    // Sparkline box
    let sparkBox = NSRect(x: 13, y: 106, width: bounds.width - 26, height: 50)
    let sparkBg = NSBezierPath(roundedRect: sparkBox, xRadius: 9, yRadius: 9)
    (light ? NSColor(calibratedWhite: 0.96, alpha: 0.9) : NSColor.black.withAlphaComponent(0.24)).setFill()
    sparkBg.fill()
    line.setStroke()
    sparkBg.lineWidth = 1
    sparkBg.stroke()

    let primaryPoints = ((snapshot["sparklinePrimary"] ?? snapshot["sparklineSell"]) as? [NSNumber])?.map { $0.doubleValue } ?? []
    let secondaryPoints = ((snapshot["sparklineSecondary"] ?? snapshot["sparklineBuy"]) as? [NSNumber])?.map { $0.doubleValue } ?? []
    if primaryPoints.count >= 2 {
      drawSparkline(
        ctx: ctx,
        rect: sparkBox.insetBy(dx: 8, dy: 6),
        sell: primaryPoints,
        buy: secondaryPoints,
        sellColor: accent,
        buyColor: blue,
        minPad: isFuel ? 150.0 : 10000.0
      )
    } else {
      let msg = ((snapshot["error"] as? String) ?? ((snapshot["loading"] as? Bool) == true ? "Đang cập nhật…" : "Nhấn để mở biểu đồ chi tiết"))
      let msgAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: muted,
      ]
      let sz = (msg as NSString).size(withAttributes: msgAttrs)
      (msg as NSString).draw(at: NSPoint(x: sparkBox.midX - sz.width / 2, y: sparkBox.midY - sz.height / 2), withAttributes: msgAttrs)
    }

    // Footer
    let footerY: CGFloat = 165
    let footerLabel = (snapshot["footerLabel"] as? String) ?? "Chênh "
    let legacySpread = (snapshot["spread"] as? String) ?? "—"
    let footerValue = (snapshot["footerValue"] as? String) ?? (legacySpread == "—" ? "—" : "\(legacySpread) tr")
    let footerText = footerLabel + footerValue
    (footerText as NSString).draw(
      at: NSPoint(x: 13, y: footerY),
      withAttributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: primary,
      ]
    )

    // Period pill button
    let periodRect = periodButton.frame
    let periodPath = NSBezierPath(roundedRect: periodRect, xRadius: 5, yRadius: 5)
    (light ? NSColor(calibratedWhite: 0.94, alpha: 0.95) : NSColor.black.withAlphaComponent(0.28)).setFill()
    periodPath.fill()
    accent.withAlphaComponent(0.32).setStroke()
    periodPath.lineWidth = 0.9
    periodPath.stroke()
    let periodLabel = (snapshot["periodLabel"] as? String) ?? "Tháng"
    let periodAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 10, weight: .bold),
      .foregroundColor: muted,
    ]
    let periodSz = (periodLabel as NSString).size(withAttributes: periodAttrs)
    (periodLabel as NSString).draw(
      at: NSPoint(
        x: periodRect.midX - periodSz.width / 2,
        y: periodRect.midY - periodSz.height / 2
      ),
      withAttributes: periodAttrs
    )

    let updated = (snapshot["updatedAt"] as? String) ?? ""
    let timeAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10.8, weight: .regular),
      .foregroundColor: muted,
    ]
    let timeSize = (updated as NSString).size(withAttributes: timeAttrs)
    let timeX = refreshButton.frame.minX - timeSize.width - 5
    (updated as NSString).draw(at: NSPoint(x: timeX, y: footerY), withAttributes: timeAttrs)

    if let warning = snapshot["warning"] as? String, !warning.isEmpty {
      let warnAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
        .foregroundColor: gold,
      ]
      let warnSize = (warning as NSString).size(withAttributes: warnAttrs)
      let warnRect = NSRect(x: timeX - warnSize.width - 14, y: footerY - 1, width: warnSize.width + 10, height: warnSize.height + 3)
      if warnRect.minX > periodRect.maxX + 4 {
        let warnPath = NSBezierPath(roundedRect: warnRect, xRadius: 4, yRadius: 4)
        gold.withAlphaComponent(0.16).setFill()
        warnPath.fill()
        (warning as NSString).draw(at: NSPoint(x: warnRect.minX + 5, y: footerY), withAttributes: warnAttrs)
      }
    }
  }

  private func drawQuoteTile(
    rect: NSRect,
    label: String,
    price: String,
    change: String,
    trend: Int,
    accent: NSColor,
    highlight: Bool,
    tileBg: NSColor,
    line: NSColor,
    primary: NSColor,
    muted: NSColor,
    green: NSColor,
    red: NSColor,
    light: Bool
  ) {
    let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
    if highlight {
      (tileBg.blended(withFraction: light ? 0.06 : 0.10, of: accent) ?? tileBg).setFill()
    } else {
      tileBg.setFill()
    }
    path.fill()
    (highlight ? accent.withAlphaComponent(0.42) : line).setStroke()
    path.lineWidth = 1
    path.stroke()

    let dot = NSBezierPath(ovalIn: NSRect(x: rect.minX + 9, y: rect.minY + 10, width: 6, height: 6))
    accent.setFill()
    dot.fill()

    (label as NSString).draw(
      at: NSPoint(x: rect.minX + 19, y: rect.minY + 6),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 10.8, weight: .semibold),
        .foregroundColor: muted,
      ]
    )

    let trendColor = trend > 0 ? green : (trend < 0 ? red : muted)
    let changeAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold),
      .foregroundColor: trendColor,
    ]
    let changeSz = (change as NSString).size(withAttributes: changeAttrs)
    (change as NSString).draw(
      at: NSPoint(x: rect.maxX - changeSz.width - 8, y: rect.minY + 6),
      withAttributes: changeAttrs
    )

    let priceColor = (highlight && !light) ? accent : primary
    (price as NSString).draw(
      at: NSPoint(x: rect.minX + 9, y: rect.minY + 25),
      withAttributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 19, weight: .bold),
        .foregroundColor: priceColor,
      ]
    )
  }

  private func drawSparkline(
    ctx: CGContext,
    rect: NSRect,
    sell: [Double],
    buy: [Double],
    sellColor: NSColor,
    buyColor: NSColor,
    minPad: Double = 10000.0
  ) {
    let hasBuy = buy.count == sell.count
    var minV = sell.min() ?? 0
    var maxV = sell.max() ?? 1
    if hasBuy {
      minV = min(minV, buy.min() ?? minV)
      maxV = max(maxV, buy.max() ?? maxV)
    }
    let pad = max(minPad, (maxV - minV) * 0.12)
    let low = minV - pad
    let high = maxV + pad

    func point(_ idx: Int, _ val: Double) -> CGPoint {
      let x = rect.minX + CGFloat(idx) / CGFloat(sell.count - 1) * rect.width
      let y = rect.maxY - CGFloat((val - low) / (high - low)) * rect.height
      return CGPoint(x: x, y: y)
    }

    let sellPts = sell.enumerated().map { point($0.offset, $0.element) }

    if hasBuy {
      let buyPts = buy.enumerated().map { point($0.offset, $0.element) }
      ctx.saveGState()
      ctx.beginPath()
      ctx.move(to: sellPts[0])
      for p in sellPts.dropFirst() { ctx.addLine(to: p) }
      for p in buyPts.reversed() { ctx.addLine(to: p) }
      ctx.closePath()
      ctx.clip()
      let gradLocations: [CGFloat] = [0.0, 1.0]
      if let grad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [sellColor.withAlphaComponent(0.22).cgColor, buyColor.withAlphaComponent(0.06).cgColor] as CFArray,
        locations: gradLocations
      ) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
      }
      ctx.restoreGState()

      ctx.saveGState()
      ctx.setStrokeColor(buyColor.withAlphaComponent(0.75).cgColor)
      ctx.setLineWidth(1.35)
      let dashLengths: [CGFloat] = [4, 3]
      ctx.setLineDash(phase: 0, lengths: dashLengths)
      ctx.beginPath()
      ctx.move(to: buyPts[0])
      for p in buyPts.dropFirst() { ctx.addLine(to: p) }
      ctx.strokePath()
      ctx.restoreGState()
    } else {
      ctx.saveGState()
      ctx.beginPath()
      ctx.move(to: sellPts[0])
      for p in sellPts.dropFirst() { ctx.addLine(to: p) }
      ctx.addLine(to: CGPoint(x: sellPts.last!.x, y: rect.maxY))
      ctx.addLine(to: CGPoint(x: sellPts[0].x, y: rect.maxY))
      ctx.closePath()
      ctx.clip()
      let gradLocations: [CGFloat] = [0.0, 1.0]
      if let grad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [sellColor.withAlphaComponent(0.24).cgColor, sellColor.withAlphaComponent(0.0).cgColor] as CFArray,
        locations: gradLocations
      ) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
      }
      ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.setStrokeColor(sellColor.cgColor)
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.beginPath()
    ctx.move(to: sellPts[0])
    for p in sellPts.dropFirst() { ctx.addLine(to: p) }
    ctx.strokePath()

    if let tip = sellPts.last {
      ctx.setFillColor(sellColor.withAlphaComponent(0.25).cgColor)
      ctx.fillEllipse(in: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10))
      ctx.setFillColor(sellColor.cgColor)
      ctx.fillEllipse(in: CGRect(x: tip.x - 2.6, y: tip.y - 2.6, width: 5.2, height: 5.2))
    }
    ctx.restoreGState()
  }
}
#endif
