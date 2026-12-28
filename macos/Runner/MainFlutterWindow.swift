import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private static let customHeaderHeight: CGFloat = 52.0
  private static let trafficLightsContainerWidth: CGFloat = 84.0
  private static let trafficLightsStartX: CGFloat = 14.0
  private static let trafficLightsSpacing: CGFloat = 20.0

  #if AMC_MAC_STORE
  private var repositoryChannel: FlutterMethodChannel?
  private var activeRepositories: [String: URL] = [:]
  private let repositoryBookmarksKey = "repositoryBookmarks"
  #endif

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

    #if AMC_MAC_STORE
    installRepositoryChannel(flutterViewController.engine.binaryMessenger)
    #endif

    super.awakeFromNib()
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.delegate = self
      self.layoutTrafficLights()
      self.emitWindowState(force: true)
    }
    self.zoom(nil)
  }

  #if AMC_MAC_STORE
  private func installRepositoryChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "amc/repository_access", binaryMessenger: messenger)
    repositoryChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "window_closed", message: nil, details: nil))
        return
      }
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "pick":
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Chọn"
        panel.message = (arguments["title"] as? String) ?? ""
        if let path = arguments["path"] as? String, !path.isEmpty {
          panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        panel.beginSheetModal(for: self) { response in
          guard response == .OK, let url = panel.url else {
            result(nil)
            return
          }
          do {
            try self.saveRepositoryBookmark(for: url, path: url.standardizedFileURL.path)
            result(url.standardizedFileURL.path)
          } catch {
            result(FlutterError(code: "repository_access", message: error.localizedDescription, details: nil))
          }
        }
      case "restore":
        guard let path = arguments["path"] as? String else {
          result(false)
          return
        }
        let requireWrite = (arguments["requireWrite"] as? Bool) ?? false
        result(self.restoreRepositoryBookmark(path: path, requireWrite: requireWrite))
      case "checkAccess":
        guard let path = arguments["path"] as? String else {
          result(["granted": false, "writable": false])
          return
        }
        let granted = self.restoreRepositoryBookmark(path: path, requireWrite: false)
        let writable = granted && FileManager.default.isWritableFile(atPath: path)
        let worktreeMeta = granted ? StoreGitRepository.externalWorktreeMetadataPath(at: path) : nil
        let worktreeGranted = worktreeMeta == nil
          ? true
          : self.restoreRepositoryBookmark(path: worktreeMeta!, requireWrite: true)
        result([
          "granted": granted,
          "writable": writable,
          "worktreeMetadataPath": worktreeMeta as Any,
          "worktreeGranted": worktreeGranted,
        ])
      case "inspectGit":
        guard let path = arguments["path"] as? String,
              self.restoreRepositoryBookmark(path: path, requireWrite: false) else {
          result(FlutterError(code: "repository_access", message: "Hãy chọn lại thư mục repo.", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let source = try StoreGitRepository.inspect(at: path)
            DispatchQueue.main.async { result(source) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "git_inspection", message: error.localizedDescription, details: nil))
            }
          }
        }
      case "readRemoteUrl", "gitStatus", "gitDiff", "gitStage", "gitUnstage",
           "gitCommit", "gitCreateBranch", "gitCheckout", "gitDeleteBranch",
           "gitFetch", "gitPull", "gitPush", "gitStash", "gitMerge",
           "gitAbortMerge", "gitClone", "gitTrackedFiles":
        self.handleStoreGitMethod(call.method, arguments: arguments, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleStoreGitMethod(
    _ method: String,
    arguments: [String: Any],
    result: @escaping FlutterResult
  ) {
    let writeMethods: Set<String> = [
      "gitStage", "gitUnstage", "gitCommit", "gitCreateBranch", "gitCheckout",
      "gitDeleteBranch", "gitFetch", "gitPull", "gitPush", "gitStash",
      "gitMerge", "gitAbortMerge", "gitClone",
    ]
    let requireWrite = writeMethods.contains(method)

    let targetPath: String
    if method == "gitClone" {
      guard let dest = arguments["destinationPath"] as? String, !dest.isEmpty else {
        result(FlutterError(code: "invalid_args", message: "Thiếu thư mục đích để clone.", details: nil))
        return
      }
      let parent = URL(fileURLWithPath: dest).deletingLastPathComponent().standardizedFileURL.path
      if !restoreRepositoryBookmark(path: parent, requireWrite: true) &&
         !restoreRepositoryBookmark(path: dest, requireWrite: true) {
        result(FlutterError(
          code: "repository_access_readonly",
          message: "Hãy chọn thư mục đích để cấp quyền ghi cho AMC trước khi clone.",
          details: nil
        ))
        return
      }
      targetPath = dest
    } else {
      guard let path = arguments["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "invalid_args", message: "Thiếu đường dẫn repo.", details: nil))
        return
      }
      if !restoreRepositoryBookmark(path: path, requireWrite: false) {
        result(FlutterError(
          code: "repository_access",
          message: "Bookmark hết hiệu lực hoặc chưa cấp quyền. Hãy chọn lại thư mục repo.",
          details: nil
        ))
        return
      }
      if requireWrite && !FileManager.default.isWritableFile(atPath: path) {
        result(FlutterError(
          code: "repository_access_readonly",
          message: "Thư mục này đang được cấp quyền chỉ đọc (bookmark cũ). Hãy chọn lại đúng thư mục để cấp quyền đọc & ghi.",
          details: nil
        ))
        return
      }
      if let worktreeMeta = StoreGitRepository.externalWorktreeMetadataPath(at: path),
         !restoreRepositoryBookmark(path: worktreeMeta, requireWrite: requireWrite) {
        result(FlutterError(
          code: "repository_access_worktree",
          message: "Worktree có metadata Git ở thư mục khác (\(worktreeMeta)). Hãy cấp quyền cho cả thư mục metadata này.",
          details: worktreeMeta
        ))
        return
      }
      targetPath = path
    }

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let payload: Any?
        switch method {
        case "readRemoteUrl":
          payload = try StoreGitRepository.readRemoteUrl(at: targetPath)
        case "gitStatus":
          let limit = (arguments["commitLimit"] as? Int) ?? 25
          payload = try StoreGitRepository.status(at: targetPath, commitLimit: limit)
        case "gitDiff":
          let filePath = (arguments["filePath"] as? String) ?? ""
          let staged = (arguments["staged"] as? Bool) ?? false
          payload = try StoreGitRepository.diff(at: targetPath, filePath: filePath, staged: staged)
        case "gitStage":
          let paths = (arguments["paths"] as? [String]) ?? []
          let all = (arguments["all"] as? Bool) ?? false
          try StoreGitRepository.stage(at: targetPath, paths: paths, all: all)
          payload = true
        case "gitUnstage":
          let paths = (arguments["paths"] as? [String]) ?? []
          let all = (arguments["all"] as? Bool) ?? false
          try StoreGitRepository.unstage(at: targetPath, paths: paths, all: all)
          payload = true
        case "gitCommit":
          let message = (arguments["message"] as? String) ?? ""
          payload = try StoreGitRepository.commit(at: targetPath, message: message)
        case "gitCreateBranch":
          let name = (arguments["branchName"] as? String) ?? ""
          let startPoint = arguments["startPoint"] as? String
          let checkout = (arguments["checkout"] as? Bool) ?? true
          try StoreGitRepository.createBranch(at: targetPath, name: name, startPoint: startPoint, checkout: checkout)
          payload = true
        case "gitCheckout":
          let name = (arguments["branchName"] as? String) ?? ""
          try StoreGitRepository.checkout(at: targetPath, branchName: name)
          payload = true
        case "gitDeleteBranch":
          let name = (arguments["branchName"] as? String) ?? ""
          let force = (arguments["force"] as? Bool) ?? false
          try StoreGitRepository.deleteBranch(at: targetPath, name: name, force: force)
          payload = true
        case "gitFetch":
          let remote = (arguments["remote"] as? String) ?? "origin"
          let token = arguments["token"] as? String
          try StoreGitRepository.fetch(at: targetPath, remote: remote, token: token)
          payload = true
        case "gitPull":
          let remote = (arguments["remote"] as? String) ?? "origin"
          let branch = arguments["branch"] as? String
          let token = arguments["token"] as? String
          try StoreGitRepository.pull(at: targetPath, remote: remote, branch: branch, token: token)
          payload = true
        case "gitPush":
          let remote = (arguments["remote"] as? String) ?? "origin"
          let branch = arguments["branch"] as? String
          let setUpstream = (arguments["setUpstream"] as? Bool) ?? true
          let token = arguments["token"] as? String
          try StoreGitRepository.push(at: targetPath, remote: remote, branch: branch, setUpstream: setUpstream, token: token)
          payload = true
        case "gitStash":
          let action = (arguments["action"] as? String) ?? "push"
          let message = arguments["message"] as? String
          let includeUntracked = (arguments["includeUntracked"] as? Bool) ?? false
          let index = (arguments["index"] as? Int) ?? 0
          try StoreGitRepository.stash(at: targetPath, action: action, message: message, includeUntracked: includeUntracked, index: index)
          payload = true
        case "gitMerge":
          let sourceBranch = (arguments["sourceBranch"] as? String) ?? ""
          try StoreGitRepository.merge(at: targetPath, sourceBranch: sourceBranch)
          payload = true
        case "gitAbortMerge":
          try StoreGitRepository.abortMerge(at: targetPath)
          payload = true
        case "gitClone":
          let remoteUrl = (arguments["remoteUrl"] as? String) ?? ""
          let token = arguments["token"] as? String
          try StoreGitRepository.clone(remoteUrl: remoteUrl, to: targetPath, token: token)
          payload = true
        case "gitTrackedFiles":
          let relDir = (arguments["relativeDir"] as? String) ?? ""
          payload = try StoreGitRepository.trackedFiles(at: targetPath, relativeDir: relDir)
        default:
          payload = nil
        }
        DispatchQueue.main.async { result(payload) }
      } catch let gitErr as StoreGitFailure {
        DispatchQueue.main.async {
          result(FlutterError(code: gitErr.code, message: gitErr.message, details: nil))
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "git_error", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func saveRepositoryBookmark(for url: URL, path: String) throws {
    // Store read-write security-scoped bookmark for Git write & pause cleanup.
    let bookmark = try url.bookmarkData(options: [.withSecurityScope])
    var bookmarks = UserDefaults.standard.dictionary(forKey: repositoryBookmarksKey) ?? [:]
    bookmarks[path] = bookmark
    UserDefaults.standard.set(bookmarks, forKey: repositoryBookmarksKey)
  }

  private func restoreRepositoryBookmark(path: String, requireWrite: Bool = false) -> Bool {
    let key = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
    if activeRepositories[key] != nil {
      return !requireWrite || FileManager.default.isWritableFile(atPath: key)
    }
    guard let bookmarks = UserDefaults.standard.dictionary(forKey: repositoryBookmarksKey) else {
      return false
    }
    // Check exact match first, then any granted ancestor directory.
    let candidates = [key] + bookmarks.keys.filter { ancestor in
      ancestor != key && key.hasPrefix(ancestor.hasSuffix("/") ? ancestor : ancestor + "/")
    }.sorted { $0.count > $1.count }

    for candidate in candidates {
      guard let bookmark = bookmarks[candidate] as? Data else { continue }
      do {
        var stale = false
        let url = try URL(
          resolvingBookmarkData: bookmark,
          options: [.withSecurityScope, .withoutUI],
          relativeTo: nil,
          bookmarkDataIsStale: &stale
        )
        guard url.standardizedFileURL.path == candidate,
              url.startAccessingSecurityScopedResource() else {
          continue
        }
        if stale {
          try? saveRepositoryBookmark(for: url, path: candidate)
        }
        activeRepositories[candidate] = url
        if !requireWrite || FileManager.default.isWritableFile(atPath: key) {
          return true
        }
      } catch {
        continue
      }
    }
    return false
  }

  deinit {
    for url in activeRepositories.values { url.stopAccessingSecurityScopedResource() }
  }
  #endif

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
