import AppKit
import ApplicationServices
import ServiceManagement

enum Background {
  static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &out) == .success else { return nil }
    return out
  }
  static func text(_ node: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute].compactMap {
      value(node, $0) as? String
    }
  }
  static func element(_ item: CFTypeRef?) -> AXUIElement? {
    guard let item, CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
    return (item as! AXUIElement)
  }
  static func switches(_ pid: pid_t, app: String) -> [AXUIElement] {
    let settings = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(settings, 0.6)
    guard let window = element(value(settings, kAXFocusedWindowAttribute)) else { return [] }
    var stack = [window]
    var matches = [AXUIElement]()
    var limit = 1200
    var section = false
    while let node = stack.popLast(), limit > 0 {
      limit -= 1
      let role = value(node, kAXRoleAttribute) as? String
      let labels = text(node)
      if (role == "AXStaticText" || role == "AXHeading")
        && labels.contains(where: {
          [
            "Atividade de Apps em 2º Plano", "Allow in the Background", "App Background Activity",
            "Permitir em Segundo Plano",
            "Atividade de Apps em Segundo Plano", "Atividade dos Apps em Segundo Plano",
          ].contains($0)
        })
      {
        section = true
      }
      if role == "AXSwitch" || role == "AXCheckBox" {
        let linked = element(value(node, kAXTitleUIElementAttribute)).map(text) ?? []
        if StartupPolicy.exact(labels + linked, app: app) { matches.append(node) }
      }
      stack.append(contentsOf: value(node, kAXChildrenAttribute) as? [AXUIElement] ?? [])
    }
    return section && stack.isEmpty ? matches : []
  }
  static func disable(_ names: [String]) async -> Set<String> {
    guard AXIsProcessTrusted() else { return [] }
    var ready: NSRunningApplication?
    let deadline = Date().addingTimeInterval(12)
    while Date() < deadline && !Task.isCancelled {
      try? await Task.sleep(for: .milliseconds(400))
      if let app = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.systempreferences"
      ).first, app.isActive,
        names.contains(where: { !switches(app.processIdentifier, app: $0).isEmpty })
      {
        ready = app
        break
      }
    }
    guard let settings = ready else { return [] }
    var changed = Set<String>()
    for name in names {
      guard !Task.isCancelled, settings.isActive else { break }
      let found = switches(settings.processIdentifier, app: name)
      guard found.count == 1, let node = found.first, settings.isActive,
        value(node, kAXEnabledAttribute) as? Bool == true,
        (value(node, kAXValueAttribute) as? NSNumber)?.intValue == 1,
        AXUIElementPerformAction(node, kAXPressAction as CFString) == .success
      else { continue }
      try? await Task.sleep(for: .milliseconds(450))
      if (value(node, kAXValueAttribute) as? NSNumber)?.intValue == 0 { changed.insert(name) }
    }
    return changed
  }
}
