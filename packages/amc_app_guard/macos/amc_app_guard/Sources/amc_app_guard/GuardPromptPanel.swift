import Cocoa
import FlutterMacOS

/// The password prompt for a frozen app, drawn natively so it appears even
/// while AMC's own window is hidden in the menu bar.
///
/// It only collects the password. Dart checks it, counts failures and decides
/// what happens to the app; this panel shows what Dart answers.
final class GuardPromptPanel: NSObject, NSWindowDelegate, NSTextFieldDelegate {
  var onSubmit: ((Int64, String) -> Void)?
  var onCancel: ((Int64) -> Void)?

  private let panel: NSPanel
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let messageLabel = NSTextField(wrappingLabelWithString: "")
  private let field = NSSecureTextField()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private let unlockButton = NSButton(title: "Mở khoá", target: nil, action: nil)
  private let cancelButton = NSButton(title: "Huỷ và đóng app", target: nil, action: nil)
  private var holdId: Int64 = 0
  private var lockedUntil: Date?
  private var ticker: Timer?
  private var busy = false

  override init() {
    panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
      styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    super.init()
    panel.title = "AMC · Khoá ứng dụng"
    panel.level = .modalPanel
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.delegate = self

    iconView.imageScaling = .scaleProportionallyUpOrDown
    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.widthAnchor.constraint(equalToConstant: 48).isActive = true
    iconView.heightAnchor.constraint(equalToConstant: 48).isActive = true
    titleLabel.font = .boldSystemFont(ofSize: 15)
    titleLabel.lineBreakMode = .byTruncatingTail
    messageLabel.textColor = .secondaryLabelColor
    field.placeholderString = "Mật khẩu khoá ứng dụng"
    field.delegate = self
    errorLabel.textColor = .systemRed
    errorLabel.isHidden = true
    unlockButton.target = self
    unlockButton.action = #selector(submit)
    unlockButton.keyEquivalent = "\r"
    unlockButton.bezelStyle = .rounded
    cancelButton.target = self
    cancelButton.action = #selector(cancel)
    cancelButton.keyEquivalent = "\u{1b}"
    cancelButton.bezelStyle = .rounded

    let header = NSStackView(views: [iconView, NSStackView(views: [titleLabel, messageLabel])])
    (header.views[1] as? NSStackView)?.orientation = .vertical
    (header.views[1] as? NSStackView)?.alignment = .leading
    header.orientation = .horizontal
    header.alignment = .centerY
    header.spacing = 12
    let buttons = NSStackView(views: [NSView(), cancelButton, unlockButton])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    let stack = NSStackView(views: [header, field, errorLabel, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      field.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
      buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
      errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
      messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
    ])
    panel.contentView = content
  }

  /// Shows or refreshes the prompt for one hold.
  func show(_ args: [String: Any]) {
    let id = (args["holdId"] as? NSNumber)?.int64Value ?? 0
    let fresh = id != holdId || !panel.isVisible
    holdId = id
    let name = args["appName"] as? String ?? "Ứng dụng"
    titleLabel.stringValue = "\(name) đang bị khoá"
    messageLabel.stringValue = "Nhập mật khẩu để mở. Huỷ sẽ đóng ứng dụng."
    if let data = args["icon"] as? FlutterStandardTypedData, let image = NSImage(data: data.data) {
      iconView.image = image
    } else if let path = args["appPath"] as? String, !path.isEmpty {
      iconView.image = NSWorkspace.shared.icon(forFile: path)
    } else {
      iconView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
    }
    if let ms = (args["lockedUntilMs"] as? NSNumber)?.doubleValue, ms > 0 {
      lockedUntil = Date(timeIntervalSince1970: ms / 1000)
    } else {
      lockedUntil = nil
    }
    setError(args["error"] as? String)
    busy = false
    if fresh {
      field.stringValue = ""
      panel.center()
    }
    refreshLockout()
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
  }

  func hide() {
    ticker?.invalidate()
    ticker = nil
    holdId = 0
    field.stringValue = ""
    panel.orderOut(nil)
  }

  /// Dart's answer to a submit that did not unlock.
  func reject(error: String?, lockedUntilMs: Double?) {
    busy = false
    field.stringValue = ""
    if let ms = lockedUntilMs, ms > 0 { lockedUntil = Date(timeIntervalSince1970: ms / 1000) }
    setError(error)
    refreshLockout()
    panel.makeFirstResponder(field)
  }

  private func setError(_ text: String?) {
    errorLabel.stringValue = text ?? ""
    errorLabel.isHidden = (text ?? "").isEmpty
  }

  private func refreshLockout() {
    ticker?.invalidate()
    ticker = nil
    let remaining = lockedUntil.map { Int(ceil($0.timeIntervalSinceNow)) } ?? 0
    let locked = remaining > 0
    field.isEnabled = !locked && !busy
    unlockButton.isEnabled = !locked && !busy
    if locked {
      setError("Sai quá nhiều lần. Thử lại sau \(remaining) giây.")
      ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
        guard let self = self else { return }
        if (self.lockedUntil?.timeIntervalSinceNow ?? 0) <= 0 {
          self.lockedUntil = nil
          self.setError(nil)
        }
        self.refreshLockout()
        if self.field.isEnabled { self.panel.makeFirstResponder(self.field) }
      }
    }
  }

  @objc private func submit() {
    guard !busy, holdId != 0, field.isEnabled else { return }
    let password = field.stringValue
    guard !password.isEmpty else { return }
    busy = true
    field.isEnabled = false
    unlockButton.isEnabled = false
    setError(nil)
    onSubmit?(holdId, password)
  }

  @objc private func cancel() {
    let id = holdId
    hide()
    if id != 0 { onCancel?(id) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    cancel()
    return false
  }
}
