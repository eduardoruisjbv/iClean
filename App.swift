import CoreServices
import ServiceManagement
import SwiftUI

struct CleanApp: App {
  var body: some Scene {
    Window("iClean", id: "main") {
      Dashboard().frame(minWidth: 850, minHeight: 540)
    }.defaultSize(width: 980, height: 640)
  }
}

func size(_ n: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func status(_ path: String, _ argument: String) -> String {
  let process = Process()
  let output = Pipe()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = [argument]
  process.standardOutput = output
  process.standardError = output
  do {
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  } catch { return "Unavailable" }
}

struct Dashboard: View {
  @State private var area: Area = .overview
  @State private var report = Report()
  @State private var selected = Set<URL>()
  @State private var job: Task<Report, Error>?
  @State private var moving = false
  @State private var note = "Select files to review before moving them to Trash."
  @State private var query = ""
  @State private var review = false
  @AppStorage("weeklyCleanup") private var weekly = false
  @AppStorage("lastCleanup") private var lastCleanup = 0.0
  private let agent = SMAppService.agent(
    plistName: "io.github.eduardoruisjbv.iClean.maintenance.plist")
  @State private var registered = false
  @State private var confirmAuto = false
  @State private var started = false
  @State private var eligibleLogin = [String]()
  @State private var confirmLogin = false
  @State private var loginSummary = ""
  @State private var revision = 0
  @State private var picked = Set<String>()
  @State private var pending = [String]()
  @State private var confirmBackground = false
  @State private var backgroundNote = ""
  @State private var running = false
  @State private var waitingForAccess = false
  @State private var permissionTask: Task<Void, Never>?
  @State private var trusted = AXIsProcessTrusted()
  @State private var logins: [String]?
  @State private var dates = [URL: Date]()
  @State private var refresh = 0
  @State private var apps = [URL]()
  @State private var checks = [String]()
  let sections: [Area] = [.cleanup, .duplicates, .installers, .files]
  var entries: [Entry] { report.rows[area] ?? [] }
  var chosen: [Entry] { entries.filter { selected.contains($0.url) } }

  var body: some View {
    NavigationSplitView {
      List(Area.allCases, selection: $area) { item in
        Label(item.rawValue, systemImage: item.symbol).tag(item)
      }.navigationSplitViewColumnWidth(200)
    } detail: {
      VStack(alignment: .leading, spacing: 16) {
        if area != .overview { Text(area.rawValue).font(.title.bold()) }
        switch area {
        case .overview: overview.navigationTitle("Storage")
        case .organize: Organizer { reset() }
        case .cloud: CloudReview()
        case .apps: applications
        case .performance: performance
        case .protection: protection
        default: results
        }
        Spacer(minLength: 0)
        Divider()
        Text(note).font(.callout).foregroundStyle(.secondary)
      }.padding(24)
    }
    .disabled(moving)
    .task {
      guard !started else { return }
      started = true
      registered = agent.status == .enabled || agent.status == .requiresApproval
      guard weekly, Date().timeIntervalSince1970 - lastCleanup >= 7 * 86400 else { return }
      moving = true
      note = "Checking old cache and log files…"
      defer { moving = false }
      do {
        let (count, skipped) = try await Task.detached(priority: .utility) {
          try Advice.automatic()
        }.value
        lastCleanup = Date().timeIntervalSince1970
        note =
          "Automatic cleanup · " + String(count) + " moved to Trash · " + String(skipped)
          + " skipped"
      } catch { note = error.localizedDescription }
    }
    .alert("Enable automatic cleanup?", isPresented: $confirmAuto) {
      Button("Cancel", role: .cancel) {}
      Button("Enable") {
        weekly = true
        lastCleanup = 0
      }
    } message: {
      Text(
        "On the next launch and at most once a week after that, move .tmp and .cache files in your user caches and .log files in your user logs to Trash without review. Only files at least 90 days old and 64 KB qualify. Trash is never emptied."
      )
    }
    .onChange(of: area) {
      selected.removeAll()
      query = ""
    }
    .sheet(isPresented: $review) {
      VStack(alignment: .leading) {
        Text("Move \(chosen.count) files to Trash?").font(.title2.bold())
        Text("Check each path. Close affected apps first. The Trash will not be emptied.")
        List(chosen) { item in Text(item.url.path).textSelection(.enabled) }
        HStack {
          Button("Cancel") { review = false }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Move to Trash", role: .destructive) { move(chosen) }
        }
      }.padding().frame(width: 580, height: 390)
    }
  }

  var overview: some View {
    let disk = try? URL.homeDirectory.resourceValues(forKeys: [
      .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeNameKey,
    ])
    let total = Int64(disk?.volumeTotalCapacity ?? 0)
    let free = Int64(disk?.volumeAvailableCapacity ?? 0)
    return Form {
      Section {
        HStack(spacing: 16) {
          Image(nsImage: NSWorkspace.shared.icon(forFile: "/"))
            .resizable().frame(width: 56, height: 56)
          VStack(alignment: .leading, spacing: 6) {
            Text(disk?.volumeName ?? "Mac storage").font(.headline)
            if total > 0 {
              ProgressView(value: Double(max(0, total - free)), total: Double(total))
              Text(size(free) + " available of " + size(total)).font(.callout).foregroundStyle(
                .secondary)
            }
          }
          Spacer(minLength: 16)
          if let job {
            ProgressView().controlSize(.small)
            Button("Cancel") { job.cancel() }
          } else {
            Button(report.root == nil ? "Scan Mac" : "Scan Again") { scan() }
              .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
          }
        }.padding(.vertical, 10)
      } footer: {
        Text(
          "Checks local files in your home and Shared folders, plus caches and logs. System files, other accounts and cloud storage are excluded."
        )
      }
      Section(report.root == nil ? "What gets checked" : "Review findings") {
        ForEach(sections) { section in
          let rows = report.rows[section] ?? []
          Button {
            area = section
          } label: {
            HStack(spacing: 12) {
              Image(systemName: section.symbol).frame(width: 26).foregroundStyle(Color.accentColor)
                .font(.title2)
              VStack(alignment: .leading, spacing: 3) {
                Text(section.rawValue).font(.headline)
                Text(
                  section == .cleanup
                    ? "Caches 7+ days old · Logs 30+ days old"
                    : section == .duplicates
                      ? "Identical content · One copy protected"
                      : section == .installers
                        ? "DMG and PKG files · Manual review only"
                        : "Personal files over 100 MB or at least 180 days old"
                )
                .font(.callout).foregroundStyle(.secondary)
              }
              Spacer()
              if report.root != nil {
                Text(
                  rows.isEmpty
                    ? "None" : String(rows.count) + " · " + size(rows.reduce(0) { $0 + $1.bytes })
                ).monospacedDigit()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
              }
            }.padding(.vertical, 6).contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(report.root == nil)
        }
      }
    }.formStyle(.grouped)
  }

  var results: some View {
    VStack(alignment: .leading) {
      if area == .cleanup {
        Toggle(
          "Check automatic cleanup at login, then quit",
          isOn: Binding(
            get: { registered },
            set: { enabled in
              do {
                if enabled { try agent.register() } else { try agent.unregister() }
                registered = agent.status == .enabled || agent.status == .requiresApproval
                note =
                  agent.status == .requiresApproval
                  ? "Approve iClean in Login Items." : "Login preference updated."
              } catch { note = error.localizedDescription }
            })
        ).disabled(!weekly && !registered)
        if agent.status == .requiresApproval {
          Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
        }
        Toggle(
          "Automatic cleanup on launch · Once a week",
          isOn: Binding(
            get: { weekly }, set: { if $0 { confirmAuto = true } else { weekly = false } }))
        Text("Only old cache and log files · 90 days or older · Moves to Trash").font(.caption)
          .foregroundStyle(.secondary)
      }
      let visible = entries.filter {
        query.isEmpty || $0.url.path.localizedCaseInsensitiveContains(query)
      }
      HStack {
        TextField("Filter by path", text: $query).onChange(of: query) { selected.removeAll() }
        Button(query.isEmpty ? "Select All" : "Select Matches") {
          selected = Set(visible.map(\.url))
        }.disabled(visible.isEmpty)
        Button("Deselect All") { selected.removeAll() }.disabled(selected.isEmpty)
      }
      if area == .installers {
        Text(
          "DMG files may contain personal data. Installation status is unknown. Review before moving to Trash, or use Organize to keep installers. Identical copies appear in Duplicates."
        ).font(.callout).foregroundStyle(.secondary)
      }
      if area == .files {
        Text("Size and age alone do not make a file disposable. Review personal files carefully.")
          .font(.caption)
      }
      List(visible) { item in
        HStack {
          Toggle(
            item.url.lastPathComponent,
            isOn: Binding(
              get: { selected.contains(item.url) },
              set: {
                if $0 { selected.insert(item.url) } else { selected.remove(item.url) }
              })
          ).labelsHidden()
          VStack(alignment: .leading) {
            Text(item.url.lastPathComponent).bold()
            Text(item.url.path).font(.caption).foregroundStyle(.secondary)
            if let keep = item.keeper {
              Text("Keeping " + keep.path).font(.caption).foregroundStyle(.teal)
            }
          }
          Spacer()
          VStack {
            Text(size(item.bytes))
            Text(item.type).font(.caption)
          }
          reveal(item.url)
        }.padding(.vertical, 5)
      }.overlay {
        if entries.isEmpty {
          Button(
            report.root == nil
              ? "Back to Overview" : "No matches · Back to Overview"
          ) { area = .overview }
        }
      }
      Button("Review \(selected.count) selected · " + size(chosen.reduce(0) { $0 + $1.bytes })) {
        review = true
      }
      .disabled(selected.isEmpty)
    }
  }

  func reveal(_ url: URL) -> some View {
    Button {
      NSWorkspace.shared.activateFileViewerSelecting([url])
    } label: {
      Image(systemName: "magnifyingglass")
    }.help("Reveal in Finder").buttonStyle(.borderless)
  }

  func recommend(_ u: URL) -> Bool {
    Advice.unused(u.lastPathComponent, last: dates[u])
      && !NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == u.path }
  }
  var applications: some View {
    VStack {
      Text("Review apps last opened 90+ days ago. Use the magnifier to manage them in Finder.")
        .foregroundStyle(.secondary)
      if !apps.isEmpty {
        let count = apps.filter { recommend($0) }.count
        Text(
          String(count) + " removal suggestions · " + String(apps.filter { dates[$0] == nil }.count)
            + " apps without usage history"
        ).font(.caption).foregroundStyle(.secondary)
      }
      TextField("Find an application", text: $query)
      List(
        apps.filter {
          query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query)
        }, id: \.self
      ) { url in
        HStack {
          Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
            width: 32, height: 32)
          VStack(alignment: .leading) {
            Text(url.deletingPathExtension().lastPathComponent)
            Text(
              dates[url].map { "Last opened " + $0.formatted(date: .abbreviated, time: .omitted) }
                ?? "Last opened unknown"
            ).font(.caption).foregroundStyle(.secondary)
          }
          if recommend(url) { Text("Review for removal").foregroundStyle(.orange) }
          Spacer()
          Text(
            Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
              ?? "")
          reveal(url)
        }
      }
    }.task {
      let inventory = await Task.detached {
        let urls =
          [
            URL(fileURLWithPath: "/Applications"),
            URL.homeDirectory.appending(path: "Applications"),
          ]
          .flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil))
              ?? []
          }
          .filter { $0.pathExtension == "app" }.sorted {
            $0.lastPathComponent < $1.lastPathComponent
          }
        var history = [URL: Date]()
        for url in urls {
          if let item = MDItemCreate(nil, url.path as CFString),
            let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
          {
            history[url] = date
          }
        }
        return (urls, history)
      }.value
      dates = inventory.1
      apps = inventory.0.sorted { recommend($0) && !recommend($1) }
    }
  }

  func performBackground(_ requested: [String]) {
    guard !running, !requested.isEmpty else { return }
    running = true
    permissionTask = Task { @MainActor in
      defer {
        running = false
        waitingForAccess = false
        permissionTask = nil
      }
      trusted = AXIsProcessTrusted()
      if !trusted {
        waitingForAccess = true
        backgroundNote =
          "Waiting for Accessibility. Enable iClean in System Settings. If access is already on, remove the older entry and add this copy."
        let options =
          [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let deadline = Date().addingTimeInterval(120)
        while !Task.isCancelled && Date() < deadline && !AXIsProcessTrusted() {
          try? await Task.sleep(for: .milliseconds(600))
        }
        trusted = AXIsProcessTrusted()
        waitingForAccess = false
        guard !Task.isCancelled, trusted, Date() < deadline, area == .performance else {
          backgroundNote = "No switches changed. Retry after granting Accessibility."
          return
        }
      }
      backgroundNote = "Checking switches in System Settings…"
      SMAppService.openSystemSettingsLoginItems()
      let changed = await Task.detached { await Background.disable(requested) }.value
      let remaining = requested.filter { !changed.contains($0) }
      backgroundNote =
        String(changed.count) + " verified off."
        + (remaining.isEmpty
          ? "" : " Review manually in Login Items: " + remaining.joined(separator: ", "))
      picked = []
      revision += 1
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  var performance: some View {
    Form {
      LabeledContent("Logical CPUs", value: String(ProcessInfo.processInfo.activeProcessorCount))
      LabeledContent(
        "Installed memory", value: "\(ProcessInfo.processInfo.physicalMemory >> 30) GB")
      LabeledContent(
        "Thermal state",
        value: ["Nominal", "Fair", "Serious", "Critical"][
          ProcessInfo.processInfo.thermalState.rawValue])
      LabeledContent(
        "Open apps",
        value: String(
          NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.count))
      Button("Open Activity Monitor") {
        NSWorkspace.shared.open(
          URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
      }
      Section("Open at Login") {
        Button("Check Open at Login…") {
          do {
            eligibleLogin = try LoginReview.read()
            loginSummary = eligibleLogin.isEmpty ? "No supported apps open at login." : ""
          } catch {
            eligibleLogin = []
            loginSummary = error.localizedDescription
          }
        }
        if !eligibleLogin.isEmpty {
          Text(eligibleLogin.joined(separator: ", "))
          Button("Remove listed apps from login…") { confirmLogin = true }
            .alert("Remove from Open at Login?", isPresented: $confirmLogin) {
              Button("Cancel", role: .cancel) {}
              Button("Remove from Login") {
                do {
                  let n = try LoginReview.apply(eligibleLogin)
                  eligibleLogin = try LoginReview.read()
                  loginSummary = String(n) + " removed from Open at Login."
                } catch {
                  eligibleLogin = []
                  loginSummary = error.localizedDescription
                }
              }
            } message: {
              Text(eligibleLogin.joined(separator: ", ") + ". Apps remain installed.")
            }
        }
        if !loginSummary.isEmpty { Text(loginSummary).font(.callout) }
      }
      Section("Background activity") {
        if !trusted {
          Label(
            "Accessibility required · Enable this copy of iClean when prompted.",
            systemImage: "lock"
          ).foregroundStyle(.orange)
        }
        Text(
          "These apps can work without a window. Turning them off may interrupt updates and notifications."
        ).font(.callout)
        if let logins {
          let names = StartupPolicy.background(logins)
          if names.isEmpty { Text("No supported background apps found in available records.") }
          ForEach(names, id: \.self) { name in
            Toggle(
              name,
              isOn: Binding(
                get: { picked.contains(name) },
                set: { if $0 { picked.insert(name) } else { picked.remove(name) } }))
          }
          if !names.isEmpty {
            HStack {
              Button("Select All") { picked = Set(names) }
              Button("Clear") { picked = [] }
              Button("Turn off selected…") {
                pending = names.filter { picked.contains($0) }
                confirmBackground = true
              }.disabled(picked.isEmpty)
            }
            .alert("Turn off background activity?", isPresented: $confirmBackground) {
              Button("Cancel", role: .cancel) {}
              Button(AXIsProcessTrusted() ? "Turn Off" : "Request Access and Continue") {
                performBackground(pending)
              }
            } message: {
              Text(
                pending.joined(separator: ", ")
                  + ". If you grant Accessibility within two minutes, iClean will continue automatically. Keep Login Items in front. Only exact matches are changed. Restore switches in System Settings."
              )
            }
          }
        } else {
          ProgressView()
        }
        if !backgroundNote.isEmpty { Text(backgroundNote).font(.callout) }
        HStack {
          Button("Manage Login Items") { SMAppService.openSystemSettingsLoginItems() }
          Button("Refresh") { revision += 1 }
        }
      }.disabled(running)
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in trusted = AXIsProcessTrusted() }
        .onDisappear { if waitingForAccess { permissionTask?.cancel() } }
      if waitingForAccess {
        HStack {
          Button("Open Accessibility") {
            NSWorkspace.shared.open(
              URL(
                string:
                  "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
          }
          Button("Show iClean in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
          }
          Button("Cancel request") { permissionTask?.cancel() }
        }
      }
      Section("More tools for Mac") {
        Link(
          "iGameMode · Game profiles",
          destination: URL(
            string: "https://github.com/eduardoruisjbv/iGameMode/releases/tag/v0.1.0-beta.1")!)
        Link(
          "iFan Control · Fan curves",
          destination: URL(
            string: "https://github.com/eduardoruisjbv/iFan-Control/releases/tag/v0.1.0-beta.1")!)
      }
    }.formStyle(.grouped).task(id: revision) {
      picked = []
      logins = nil
      logins = await Task.detached { Advice.startup(status("/usr/bin/sfltool", "dumpbtm")) }.value
    }
  }

  var protection: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("System settings only. This does not scan for malware.")
        Spacer()
        Button("Refresh") { refresh += 1 }
      }
      ScrollView {
        if checks.isEmpty { ProgressView() }
        ForEach(checks.indices, id: \.self) { index in
          GroupBox {
            VStack(alignment: .leading, spacing: 6) {
              Text(checks[index]).textSelection(.enabled)
              Text(
                [
                  "Checks downloaded apps before they run.",
                  "Protects your startup disk if your Mac is lost.",
                  "Protects critical macOS files from changes.",
                ][index]
              ).foregroundStyle(.secondary)
              if index == 2 {
                Link(
                  "About System Integrity Protection",
                  destination: URL(string: "https://support.apple.com/102149")!)
              } else {
                Link(
                  index == 0 ? "Open Privacy & Security" : "Open FileVault settings",
                  destination: URL(
                    string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
                      + (index == 1 ? "?FileVault" : ""))!)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
          } label: {
            Text(["Gatekeeper", "FileVault", "System Integrity Protection"][index])
          }
        }
      }
    }.task(id: refresh) {
      checks = []
      checks = await Task.detached {
        [
          status("/usr/sbin/spctl", "--status"), status("/usr/bin/fdesetup", "status"),
          status("/usr/bin/csrutil", "status"),
        ]
      }.value
    }
  }

  func reset() {
    report = Report()
    selected.removeAll()
    note = "Ready to scan."
  }

  func scan() {
    reset()
    note = "Checking files and comparing contents…"
    let worker = Task.detached(priority: .utility) {
      try Scan.mac { count in
        Task { @MainActor in
          if job != nil { note = "Checking files… " + count.formatted() }
        }
      }
    }
    job = worker
    Task {
      defer { job = nil }
      do {
        report = try await worker.value
        note =
          "\(report.scanned) files checked · \(size(report.volume)) in personal files · \(report.skipped) skipped"
      } catch { note = error is CancellationError ? "Scan cancelled." : error.localizedDescription }
    }
  }

  func move(_ items: [Entry]) {
    review = false
    moving = true
    let keep = report.protected
    note = "Rechecking selected files…"
    Task {
      let moved = await Task.detached {
        var completed = Set<URL>()
        _ = try? Scan.move(items, protected: keep) { url in
          try FileManager.default.trashItem(at: url, resultingItemURL: nil)
          completed.insert(url)
        }
        return completed
      }.value
      report.removeTrashed(moved)
      selected.removeAll()
      moving = false
      note =
        "\(moved.count) moved to Trash · \(items.count - moved.count) skipped · \(entries.count) remaining in this category"
    }
  }
}

@MainActor enum LoginReview {
  static let supported = StartupPolicy.supported
  static func execute(_ source: String) throws -> NSAppleEventDescriptor {
    var failure: NSDictionary?
    guard let script = NSAppleScript(source: source) else { throw CocoaError(.executableLoad) }
    let result = script.executeAndReturnError(&failure)
    if let failure {
      throw NSError(
        domain: "LoginReview", code: 1,
        userInfo: [
          NSLocalizedDescriptionKey: failure[NSAppleScript.errorMessage] as? String
            ?? "Check Automation permissions."
        ])
    }
    return result
  }
  static func read() throws -> [String] {
    let list = try execute("tell application \"System Events\" to get path of every login item")
    let paths = (0..<list.numberOfItems).compactMap { list.atIndex($0 + 1)?.stringValue }
    return supported.filter { paths.contains("/Applications/" + $0 + ".app") }
  }
  static func apply(_ names: [String]) throws -> Int {
    let current = try read()
    let targets = current.filter { names.contains($0) }
    for app in targets {
      _ = try execute(
        """
        tell application "System Events"
        repeat with candidate in (get every login item)
        if path of candidate is "/Applications/\(app).app" then
        delete candidate
        exit repeat
        end if
        end repeat
        end tell
        """)
    }
    let remaining = try read()
    return targets.filter { !remaining.contains($0) }.count
  }
}
