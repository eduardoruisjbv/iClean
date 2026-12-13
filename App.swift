import SwiftUI

@main struct CleanApp: App {
  var body: some Scene {
    Window("iClean", id: "main") {
      Dashboard().frame(minWidth: 850, minHeight: 540).tint(.teal)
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
  @State private var root = URL.downloadsDirectory
  @State private var maintenance = false
  @State private var report = Report()
  @State private var selected = Set<URL>()
  @State private var job: Task<Report, Error>?
  @State private var moving = false
  @State private var note = "Choose a folder to get started."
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
        Text(area.rawValue).font(.largeTitle.bold())
        switch area {
        case .overview: overview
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
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Image(systemName: "sparkles").font(.system(size: 48))
        VStack(alignment: .leading) {
          Text(root.lastPathComponent).font(.title.bold())
          Text(root.path).lineLimit(2).truncationMode(.middle)
        }
        Spacer()
        Button("Choose folder…") {
          let panel = NSOpenPanel()
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          if panel.runModal() == .OK, let url = panel.url {
            root = url
            reset()
          }
        }.disabled(job != nil)
      }.padding(26).foregroundStyle(.white).background(
        LinearGradient(
          colors: [.indigo, Color(red: 0, green: 0.42, blue: 0.43)], startPoint: .leading,
          endPoint: .trailing),
        in: RoundedRectangle(cornerRadius: 22))
      Toggle("Also check user caches and logs older than 30 days", isOn: $maintenance)
        .disabled(job != nil).onChange(of: maintenance) { reset() }
      HStack {
        if let job {
          ProgressView().controlSize(.small)
          Button("Cancel scan") { job.cancel() }
        } else {
          Button("Scan folder") { scan() }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        Text("Local scan · You choose what goes to Trash").foregroundStyle(.secondary)
      }
      ForEach(sections) { section in
        let rows = report.rows[section] ?? []
        Button {
          area = section
        } label: {
          HStack {
            Label(section.rawValue, systemImage: section.symbol)
            Spacer()
            Text(
              report.root == nil
                ? "—" : "\(rows.count) items · " + size(rows.reduce(0) { $0 + $1.bytes }))
            Image(systemName: "chevron.right")
          }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
      }
    }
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
            report.root == nil || (area == .cleanup && !maintenance)
              ? "Set up scan in Overview" : "No matches · Back to Overview"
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
    let folder = root
    let extra =
      maintenance
      ? ["Caches", "Logs"].map { URL.homeDirectory.appending(path: "Library/" + $0) } : []
    let worker = Task.detached(priority: .utility) { try Scan.run(folder, maintenance: extra) }
    job = worker
    Task {
      defer { job = nil }
      do {
        report = try await worker.value
        note =
          "\(report.scanned) files checked · \(size(report.volume)) in folder · \(report.skipped) skipped"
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
