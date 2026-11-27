import Cocoa
import FlutterMacOS

/// The .app bundles the picker offers. Safe to call off the main thread.
enum AppCatalog {
  static func describe(_ url: URL, withIcon: Bool = true) -> [String: Any]? {
    guard url.pathExtension.lowercased() == "app",
          let bundle = Bundle(url: url),
          let identifier = bundle.bundleIdentifier, !identifier.isEmpty,
          identifier != Bundle.main.bundleIdentifier,
          !AppWatcher.protectedBundles.contains(identifier) else { return nil }
    let info = bundle.infoDictionary ?? [:]
    let display = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
      ?? (info["CFBundleDisplayName"] as? String)
      ?? (info["CFBundleName"] as? String)
      ?? url.deletingPathExtension().lastPathComponent
    var result: [String: Any] = [
      "name": display,
      "path": url.path,
      "bundleId": identifier,
    ]
    if withIcon, let png = icon(url.path) {
      result["icon"] = FlutterStandardTypedData(bytes: png)
    }
    return result
  }

  static func icon(_ path: String, size: Int = 64) -> Data? {
    let image = NSWorkspace.shared.icon(forFile: path)
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero,
               operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }

  static func installed() -> [[String: Any]] {
    let manager = FileManager.default
    let roots = [
      "/Applications", "/Applications/Utilities", "/System/Applications",
      "/System/Applications/Utilities", NSHomeDirectory() + "/Applications",
    ]
    var seen = Set<String>()
    var apps: [[String: Any]] = []
    func visit(_ directory: URL, depth: Int) {
      guard let items = try? manager.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
      else { return }
      for item in items {
        if item.pathExtension.lowercased() == "app" {
          guard let app = describe(item), let id = app["bundleId"] as? String,
                !seen.contains(id) else { continue }
          seen.insert(id)
          apps.append(app)
        } else if depth < 1,
                  (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
          visit(item, depth: depth + 1)
        }
      }
    }
    for root in roots { visit(URL(fileURLWithPath: root), depth: 0) }
    return apps.sorted {
      ($0["name"] as? String ?? "").localizedCaseInsensitiveCompare($1["name"] as? String ?? "")
        == .orderedAscending
    }
  }

  static func running() -> [[String: Any]] {
    var seen = Set<String>()
    var apps: [[String: Any]] = []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      guard let url = app.bundleURL, let described = describe(url),
            let id = described["bundleId"] as? String, !seen.contains(id) else { continue }
      seen.insert(id)
      apps.append(described)
    }
    return apps
  }
}
