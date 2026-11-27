import Cocoa
import Darwin

/// Freezes locked apps the moment LaunchServices reports them, until the
/// person answers. Every method runs on the main thread.
///
/// An app, once released, stays unlocked until its last instance quits; the
/// next launch after that asks again.
final class AppWatcher {
  struct Rule {
    let id: String
    let bundleId: String
  }

  struct Key: Hashable {
    let pid: pid_t
    let created: Int64
  }

  private enum State { case ignored, allowed, held, unprotected }

  private struct Tracked {
    var created: Int64
    var state: State
    var rule: String
    var hold: Int64
  }

  private struct Hold {
    let id: Int64
    let rule: String
    var name: String
    var path: String
    var processes: [Key]
  }

  /// Sends an event to Dart: method name and arguments.
  var onEvent: ((String, [String: Any]) -> Void)?

  private var rules: [Rule] = []
  private var enabled = false
  private var trustProcesses = Set<Key>()
  private var tracked: [pid_t: Tracked] = [:]
  private var holds: [Int64: Hold] = [:]
  private var unlocked = Set<String>()
  private var nextHold: Int64 = 1
  private var observation: NSKeyValueObservation?
  private var tokens: [NSObjectProtocol] = []
  private let ownPid = ProcessInfo.processInfo.processIdentifier
  private let ownBundle = Bundle.main.bundleIdentifier ?? ""

  /// Freezing any of these stops the desktop or the dialog meant to unlock.
  static let protectedBundles: Set<String> = [
    "com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
    "com.apple.systemuiserver", "com.apple.SecurityAgent", "com.apple.controlcenter",
    "com.apple.notificationcenterui", "com.apple.WindowManager", "com.apple.Spotlight",
  ]

  deinit {
    stop()
    // Nobody answered for these; ending them is the safe way out.
    for hold in holds.values { for key in hold.processes { kill(key.pid, SIGKILL) } }
  }

  var isRunning: Bool { observation != nil }

  static func created(_ app: NSRunningApplication) -> Int64 {
    guard let date = app.launchDate else { return 0 }
    return Int64(date.timeIntervalSince1970 * 1000)
  }

  func configure(enabled: Bool, rules: [Rule], trustRules: Set<String>, trustProcesses: Set<Key>) {
    let active = enabled && !rules.isEmpty
    let ids = Set(rules.map(\.id))
    for (id, hold) in holds where !(active && ids.contains(hold.rule)) {
      for key in hold.processes { kill(key.pid, SIGCONT) }
      holds.removeValue(forKey: id)
    }
    unlocked = unlocked.intersection(ids).union(trustRules.intersection(ids))
    tracked = tracked.filter { _, entry in
      (entry.state == .held && holds[entry.hold] != nil) ||
        (entry.state == .allowed && ids.contains(entry.rule))
    }
    self.rules = rules
    self.enabled = enabled
    self.trustProcesses = trustProcesses
    if active {
      start()
      scan()
    } else {
      stop()
      tracked.removeAll()
      unlocked.removeAll()
    }
  }

  private func start() {
    guard observation == nil else { return }
    observation = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) {
      [weak self] _, _ in
      DispatchQueue.main.async { self?.scan() }
    }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didLaunchApplicationNotification,
                 NSWorkspace.didTerminateApplicationNotification] {
      tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.scan()
      })
    }
  }

  private func stop() {
    observation?.invalidate()
    observation = nil
    let center = NSWorkspace.shared.notificationCenter
    for token in tokens { center.removeObserver(token) }
    tokens.removeAll()
  }

  private func matchingRule(for app: NSRunningApplication) -> Rule? {
    guard let bundle = app.bundleIdentifier, !bundle.isEmpty,
          bundle != ownBundle, !AppWatcher.protectedBundles.contains(bundle) else { return nil }
    return rules.first { $0.bundleId == bundle }
  }

  func scan() {
    guard enabled, !rules.isEmpty else { return }
    let apps = NSWorkspace.shared.runningApplications
    var current: [pid_t: NSRunningApplication] = [:]
    for app in apps { current[app.processIdentifier] = app }

    for (pid, entry) in tracked {
      if let app = current[pid], AppWatcher.created(app) == entry.created { continue }
      if entry.state == .held, var hold = holds[entry.hold] {
        hold.processes.removeAll { $0.pid == pid }
        holds[entry.hold] = hold
      }
      tracked.removeValue(forKey: pid)
    }

    let fresh = apps
      .filter { tracked[$0.processIdentifier] == nil }
      .sorted { AppWatcher.created($0) < AppWatcher.created($1) }
    for app in fresh { classify(app) }

    for (id, hold) in holds where hold.processes.isEmpty {
      holds.removeValue(forKey: id)
      onEvent?("holdEnded", ["holdId": id, "reason": "exited"])
    }
    let alive = Set(tracked.values.filter { $0.state == .allowed }.map(\.rule))
    for id in unlocked where !alive.contains(id) {
      unlocked.remove(id)
      onEvent?("relocked", ["ruleId": id])
    }
  }

  private func classify(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    let key = Key(pid: pid, created: AppWatcher.created(app))
    var entry = Tracked(created: key.created, state: .ignored, rule: "", hold: 0)
    guard pid != ownPid, let rule = matchingRule(for: app) else {
      tracked[pid] = entry
      return
    }
    entry.rule = rule.id
    if trustProcesses.contains(key) { unlocked.insert(rule.id) }
    if unlocked.contains(rule.id) {
      entry.state = .allowed
      tracked[pid] = entry
      return
    }
    guard kill(pid, SIGSTOP) == 0 else {
      entry.state = .unprotected
      tracked[pid] = entry
      onEvent?("unprotected", ["ruleId": rule.id, "pid": Int(pid),
                               "path": app.bundleURL?.path ?? "", "reason": "suspend_failed"])
      return
    }
    if let existing = holds.values.first(where: { $0.rule == rule.id }) {
      holds[existing.id]?.processes.append(key)
      entry.state = .held
      entry.hold = existing.id
      tracked[pid] = entry
      return
    }
    let id = nextHold
    nextHold += 1
    let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? rule.bundleId
    let path = app.bundleURL?.path ?? ""
    holds[id] = Hold(id: id, rule: rule.id, name: name, path: path, processes: [key])
    entry.state = .held
    entry.hold = id
    tracked[pid] = entry
    onEvent?("held", ["holdId": id, "ruleId": rule.id, "pid": Int(pid), "name": name, "path": path])
  }

  func release(_ id: Int64) -> Bool {
    guard let hold = holds.removeValue(forKey: id) else { return false }
    for key in hold.processes {
      kill(key.pid, SIGCONT)
      tracked[key.pid]?.state = .allowed
      tracked[key.pid]?.hold = 0
    }
    unlocked.insert(hold.rule)
    if let first = hold.processes.first,
       let app = NSRunningApplication(processIdentifier: first.pid) {
      if #available(macOS 14.0, *) {
        NSApp.yieldActivation(to: app)
        app.activate(options: [.activateAllWindows])
      } else {
        app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
      }
    }
    return true
  }

  /// Freezes the running instances of unlocked apps in [ids] (all when
  /// empty), one hold per app. Returns the number of holds.
  func relock(_ ids: Set<String>) -> Int {
    var fresh: [String: Int64] = [:]
    for (pid, entry) in tracked where entry.state == .allowed && (ids.isEmpty || ids.contains(entry.rule)) {
      guard kill(pid, SIGSTOP) == 0 else { continue }
      let key = Key(pid: pid, created: entry.created)
      if let id = fresh[entry.rule] {
        holds[id]?.processes.append(key)
        tracked[pid]?.state = .held
        tracked[pid]?.hold = id
        continue
      }
      let id = nextHold
      nextHold += 1
      let app = NSRunningApplication(processIdentifier: pid)
      let name = app?.localizedName ?? entry.rule
      let path = app?.bundleURL?.path ?? ""
      holds[id] = Hold(id: id, rule: entry.rule, name: name, path: path, processes: [key])
      tracked[pid]?.state = .held
      tracked[pid]?.hold = id
      fresh[entry.rule] = id
      onEvent?("held", ["holdId": id, "ruleId": entry.rule, "pid": Int(pid), "name": name,
                        "path": path, "reason": "relock"])
    }
    for rule in fresh.keys { unlocked.remove(rule) }
    return fresh.count
  }

  func terminate(_ id: Int64) -> Bool {
    guard let hold = holds.removeValue(forKey: id) else { return false }
    for key in hold.processes {
      kill(key.pid, SIGKILL)
      tracked[key.pid]?.state = .ignored
      tracked[key.pid]?.hold = 0
    }
    return true
  }

  private static func isStopped(_ pid: pid_t) -> Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return false }
    return Int32(info.kp_proc.p_stat) == SSTOP
  }

  func status() -> [String: Any] {
    let heldList: [[String: Any]] = holds.values.map { hold in
      [
        "holdId": hold.id,
        "ruleId": hold.rule,
        "pids": hold.processes.map { Int($0.pid) },
        "suspended": !hold.processes.isEmpty && hold.processes.allSatisfy { AppWatcher.isStopped($0.pid) },
      ]
    }
    let allowed: [[String: Any]] = tracked.compactMap { pid, entry in
      entry.state == .allowed ? ["pid": Int(pid), "created": entry.created, "ruleId": entry.rule] : nil
    }
    return [
      "running": isRunning,
      "holds": heldList,
      "unlocked": Array(unlocked),
      "allowed": allowed,
    ]
  }
}
