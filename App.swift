import SwiftUI

@main struct CleanApp: App {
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
  @State private var note = "Nothing moves to Trash without your review."
  @State private var query = ""
  @State private var review = false
  @State private var apps = [URL]()
  @State private var checks = [String]()
  let sections: [Area] = [.cleanup, .duplicates, .files]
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
                    ? "Caches and logs at least 30 days old"
                    : section == .duplicates
                      ? "Identical content · One copy protected"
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
      TextField("Filter by path", text: $query)
      List(entries.filter { query.isEmpty || $0.url.path.localizedCaseInsensitiveContains(query) })
      { item in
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

  var applications: some View {
    VStack {
      TextField("Find an application", text: $query)
      List(
        apps.filter {
          query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query)
        }, id: \.self
      ) { url in
        HStack {
          Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
            width: 32, height: 32)
          Text(url.deletingPathExtension().lastPathComponent)
          Spacer()
          Text(
            Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
              ?? "")
          reveal(url)
        }
      }
    }.task {
      apps = await Task.detached {
        [URL(fileURLWithPath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
          .flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil))
              ?? []
          }
          .filter { $0.pathExtension == "app" }.sorted {
            $0.lastPathComponent < $1.lastPathComponent
          }
      }.value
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
      Link(
        "Manage login items",
        destination: URL(
          string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
    }.formStyle(.grouped)
  }

  var protection: some View {
    VStack(alignment: .leading) {
      Text("System settings only. This does not scan for malware.")
      if checks.isEmpty { ProgressView() }
      ForEach(checks.indices, id: \.self) { index in
        GroupBox {
          Text(checks[index]).frame(maxWidth: .infinity, alignment: .leading).padding()
        } label: {
          Text(["Gatekeeper", "FileVault", "System Integrity Protection"][index])
        }
      }
    }.task {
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
      let count = await Task.detached {
        (try? Scan.move(items, protected: keep) { url in
          try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }) ?? 0
      }.value
      reset()
      area = .overview
      moving = false
      note = "\(count) moved to Trash · \(items.count - count) skipped. Scan again to refresh."
    }
  }
}
