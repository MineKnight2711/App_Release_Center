import Cocoa
import FlutterMacOS

/// `amc/app_guard` drives the watcher; `amc/app_guard_prompt` is the prompt,
/// speaking the same protocol the Windows runner's popup speaks so that Dart
/// has one prompt host for both.
public class AmcAppGuardPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let promptChannel: FlutterMethodChannel
  private let watcher = AppWatcher()
  private lazy var prompt: GuardPromptPanel = {
    let panel = GuardPromptPanel()
    panel.onSubmit = { [weak self] id, password in self?.submit(id, password) }
    panel.onCancel = { [weak self] id in
      self?.promptChannel.invokeMethod("cancel", arguments: ["holdId": id])
    }
    return panel
  }()

  init(channel: FlutterMethodChannel, promptChannel: FlutterMethodChannel) {
    self.channel = channel
    self.promptChannel = promptChannel
    super.init()
    watcher.onEvent = { [weak self] method, args in
      self?.channel.invokeMethod(method, arguments: args)
    }
    let center = DistributedNotificationCenter.default()
    for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
      screenTokens.append(center.addObserver(
        forName: Notification.Name(name), object: nil, queue: .main
      ) { [weak self] _ in
        self?.channel.invokeMethod("session", arguments: ["locked": locked])
      })
    }
  }

  private var screenTokens: [NSObjectProtocol] = []

  deinit {
    for token in screenTokens { DistributedNotificationCenter.default().removeObserver(token) }
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "amc/app_guard", binaryMessenger: registrar.messenger)
    let prompt = FlutterMethodChannel(
      name: "amc/app_guard_prompt", binaryMessenger: registrar.messenger)
    let instance = AmcAppGuardPlugin(channel: channel, promptChannel: prompt)
    registrar.addMethodCallDelegate(instance, channel: channel)
    prompt.setMethodCallHandler { [weak instance] call, result in
      guard let instance = instance else {
        result(nil)
        return
      }
      instance.handlePrompt(call, result: result)
    }
  }

  private func submit(_ id: Int64, _ password: String) {
    promptChannel.invokeMethod("submit", arguments: ["holdId": id, "password": password]) {
      [weak self] reply in
      guard let self = self else { return }
      let map = reply as? [String: Any] ?? [:]
      if map["ok"] as? Bool == true { return }  // Dart hides the panel.
      self.prompt.reject(
        error: map["error"] as? String ?? "Không kiểm tra được mật khẩu.",
        lockedUntilMs: (map["lockedUntilMs"] as? NSNumber)?.doubleValue)
    }
  }

  private func handlePrompt(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "show":
      prompt.show(call.arguments as? [String: Any] ?? [:])
      result(nil)
    case "hide":
      prompt.hide()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "configure":
      let rules = (args["rules"] as? [[String: Any]] ?? []).compactMap { raw -> AppWatcher.Rule? in
        guard let id = raw["id"] as? String, !id.isEmpty,
              let bundle = raw["bundleId"] as? String, !bundle.isEmpty else { return nil }
        return AppWatcher.Rule(id: id, bundleId: bundle)
      }
      let trustRules = Set(args["trustRules"] as? [String] ?? [])
      let trustProcesses = Set((args["trustProcesses"] as? [[String: Any]] ?? []).compactMap {
        raw -> AppWatcher.Key? in
        guard let pid = (raw["pid"] as? NSNumber)?.int32Value,
              let created = (raw["created"] as? NSNumber)?.int64Value else { return nil }
        return AppWatcher.Key(pid: pid, created: created)
      })
      watcher.configure(
        enabled: args["enabled"] as? Bool == true, rules: rules,
        trustRules: trustRules, trustProcesses: trustProcesses)
      result(nil)
    case "release":
      result(watcher.release((args["holdId"] as? NSNumber)?.int64Value ?? 0))
    case "kill":
      result(watcher.terminate((args["holdId"] as? NSNumber)?.int64Value ?? 0))
    case "relock":
      result(watcher.relock(Set(args["ruleIds"] as? [String] ?? [])))
    case "status":
      result(watcher.status())
    case "installedApps":
      DispatchQueue.global(qos: .userInitiated).async {
        let apps = AppCatalog.installed()
        DispatchQueue.main.async { result(apps) }
      }
    case "runningApps":
      result(AppCatalog.running())
    case "describe":
      let path = args["path"] as? String ?? ""
      DispatchQueue.global(qos: .userInitiated).async {
        let app = path.isEmpty ? nil : AppCatalog.describe(URL(fileURLWithPath: path))
        DispatchQueue.main.async { result(app) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
