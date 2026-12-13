import SwiftUI

struct Organizer: View {
  let changed: () -> Void
  @State private var detailed = false
  @State private var location = 0
  @State private var moves = [SortMove]()
  @State private var copies = [Entry]()
  @State private var selected = Set<URL>()
  @State private var message = ""
  @State private var busy = false
  @State private var confirm = false
  @State private var worker: Task<Void, Never>?
  var base: URL {
    [
      URL.downloadsDirectory, URL.documentsDirectory,
      URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs"),
    ][location]
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("Folder", selection: $location) {
        Text("Downloads").tag(0)
        Text("Documents").tag(1)
        Text("iCloud Drive").tag(2)
      }.pickerStyle(.segmented).disabled(busy).onChange(of: location) { clear() }
      Picker("Group by", selection: $detailed) {
        Text("Type").tag(false)
        Text("Type and format").tag(true)
      }.pickerStyle(.segmented).disabled(busy).onChange(of: detailed) { clear() }
      Text(
        detailed
          ? "Images / JPEG   ·   Documents / Word   ·   Videos / MP4"
          : "Images   ·   Documents   ·   Videos   ·   Audio   ·   Archives   ·   Installers"
      ).foregroundStyle(.secondary)
      HStack {
        Button("Preview organization") { preview(false) }.disabled(busy)
        if location == 2 { Button("Find local duplicates") { preview(true) }.disabled(busy) }
        if busy {
          ProgressView().controlSize(.small)
          if worker != nil { Button("Cancel") { worker?.cancel() } }
        }
      }
      Text(message).font(.callout)
      if !copies.isEmpty {
        List(copies) { item in
          VStack(alignment: .leading) {
            Button(item.url.path) { show(item.url) }.buttonStyle(.link)
            if let keep = item.keeper {
              Button("Matches " + keep.path) { show(keep) }.buttonStyle(.link)
            }
          }
        }
      } else {
        let groups = Dictionary(grouping: moves, by: { $0.folder })
        List {
          ForEach(groups.keys.sorted(), id: \.self) { folder in
            let files = groups[folder] ?? []
            Section {
              ForEach(files) { item in
                Toggle(
                  item.id.lastPathComponent,
                  isOn: Binding(
                    get: { selected.contains(item.id) },
                    set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })
                ).padding(.leading, detailed ? 32 : 16)
              }
            } header: {
              HStack {
                Label(
                  folder.replacingOccurrences(of: "/", with: "  ›  "), systemImage: "folder.fill"
                ).foregroundStyle(Color.accentColor)
                Spacer()
                let ids = Set(files.map(\.id))
                let all = ids.isSubset(of: selected)
                Button(all ? "Deselect folder" : "Select folder") {
                  if all { selected.subtract(ids) } else { selected.formUnion(ids) }
                }.buttonStyle(.link)
              }
            }
          }
        }.overlay {
          if moves.isEmpty && !busy && message.isEmpty {
            Text("Preview the top-level files here. Folders are created only when you move files.")
              .foregroundStyle(.secondary)
          }
        }
        HStack {
          Button("Select All") { selected = Set(moves.map(\.id)) }
          Button("Deselect All") { selected.removeAll() }
          Spacer()
          Button("Move selected (" + String(selected.count) + ")…") { confirm = true }.disabled(
            selected.isEmpty)
        }.disabled(busy || moves.isEmpty)
      }
    }.alert("Move selected files into the displayed folders?", isPresented: $confirm) {
      Button("Cancel", role: .cancel) {}
      Button("Move") { apply() }
    } message: {
      Text(
        (moves.first?.id.deletingLastPathComponent() ?? base).path
          + " · Synced changes affect all devices. Existing files are never replaced.")
    }
    .onDisappear { worker?.cancel() }
  }
  func show(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  func clear() {
    moves = []
    copies = []
    message = ""
    selected.removeAll()
  }
  func preview(_ duplicates: Bool) {
    clear()
    busy = true
    var root = base
    if location == 2 {
      do {
        guard let approved = try CloudProvider.apple.request() else {
          busy = false
          return
        }
        root = approved
      } catch {
        message = error.localizedDescription
        busy = false
        return
      }
    }
    let nested = detailed
    worker = Task {
      defer {
        busy = false
        worker = nil
      }
      do {
        guard FileManager.default.isReadableFile(atPath: root.path) else {
          throw CocoaError(.fileReadNoPermission)
        }
        if duplicates {
          let task = Task.detached(priority: .utility) {
            try Scan.run(root, maintenance: [], cloud: true)
          }
          let r = try await withTaskCancellationHandler(
            operation: { try await task.value }, onCancel: { task.cancel() })
          copies = r.rows[.duplicates] ?? []
          message =
            "Read only · " + String(copies.count) + " exact copies · " + String(r.skipped)
            + " skipped. Cloud-only files excluded."
        } else {
          moves = try await Task.detached(priority: .utility) {
            try SortMove.plan(root, detailed: nested)
          }.value
          message =
            String(moves.count)
            + " eligible files · Existing destinations and unknown formats skipped"
        }
      } catch { message = error is CancellationError ? "Cancelled" : error.localizedDescription }
    }
  }
  func apply() {
    let items = moves.filter { selected.contains($0.id) }
    busy = true
    Task {
      let n = await Task.detached(priority: .utility) {
        var count = 0
        for item in items {
          do {
            try item.apply()
            count += 1
          } catch { continue }
        }
        return count
      }.value
      clear()
      busy = false
      changed()
      message = String(n) + " moved · " + String(items.count - n) + " skipped"
    }
  }
}

extension CloudProvider {
  @MainActor func request() throws -> URL? {
    let p = NSOpenPanel()
    p.title = "Allow access to " + rawValue
    p.message =
      "Choose the synced folder to review. Only downloaded files are checked. Nothing moves without confirmation."
    p.prompt = "Allow selected folder"
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.allowsMultipleSelection = false
    p.directoryURL = root()
    guard p.runModal() == .OK, let url = p.url else { return nil }
    guard allows(url), FileManager.default.isReadableFile(atPath: url.path) else {
      throw CocoaError(.fileReadNoPermission)
    }
    return url.resolvingSymlinksInPath()
  }
}

struct CloudReview: View {
  @State private var provider = CloudProvider.apple
  @State private var folder: URL?
  @State private var report = Report()
  @State private var area = Area.duplicates
  @State private var chosen = Set<URL>()
  @State private var task: Task<Report, Error>?
  @State private var moving = false
  @State private var confirm = false
  @State private var message = ""
  var rows: [Entry] { report.rows[area] ?? [] }
  var selection: [Entry] { rows.filter { chosen.contains($0.url) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("Service", selection: $provider) {
        ForEach(CloudProvider.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
      }.pickerStyle(.segmented).disabled(task != nil).onChange(of: provider) { forget() }
      Text(
        provider == .apple
          ? "Choose a folder in iCloud Drive. Only files stored on this Mac are scanned."
          : "Requires Google Drive for desktop in Finder. Choose a synced folder under Library/CloudStorage. Online-only files are skipped."
      ).foregroundStyle(.secondary)
      HStack {
        if let task {
          ProgressView().controlSize(.small)
          Button("Cancel") { task.cancel() }
        } else if let folder {
          Text(folder.path).lineLimit(1).truncationMode(.middle)
          Spacer()
          Button("Scan again") { scan(folder) }
          Button("Forget folder") { forget() }
        } else {
          Button("Choose folder and allow scan…") {
            do {
              if let u = try provider.request() {
                folder = u
                scan(u)
              }
            } catch {
              message = "Select a readable folder inside " + provider.rawValue + " in Finder."
            }
          }.buttonStyle(.borderedProminent)
        }
      }
      Text(message).font(.callout)
      if report.root != nil {
        Picker("Review", selection: $area) {
          Text("Duplicates").tag(Area.duplicates)
          Text("Large & old files").tag(Area.files)
        }.pickerStyle(.segmented).onChange(of: area) { chosen = [] }
        List(rows) { item in
          HStack {
            Toggle(
              isOn: Binding(
                get: { chosen.contains(item.url) },
                set: { if $0 { chosen.insert(item.url) } else { chosen.remove(item.url) } })
            ) {
              VStack(alignment: .leading) {
                Text(item.url.lastPathComponent).bold()
                Text(item.url.path).font(.caption)
                if let keep = item.keeper {
                  Text("Keeping " + keep.path).font(.caption).foregroundStyle(.secondary)
                }
              }
            }
            Spacer()
            Text(size(item.bytes))
            Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
              .buttonStyle(.link)
          }
        }.overlay { if rows.isEmpty { Text("No matching downloaded files") } }
        HStack {
          Button("Select All") { chosen = Set(rows.map(\.url)) }
          Button("Deselect All") { chosen = [] }
          Spacer()
          Button("Review selected (" + String(chosen.count) + ")…") { confirm = true }.disabled(
            chosen.isEmpty)
        }
      }
    }.disabled(moving).onDisappear { task?.cancel() }
      .sheet(isPresented: $confirm) {
        VStack(alignment: .leading) {
          Text("Remove from " + provider.rawValue + "?").font(.title2.bold())
          Text(
            "Moving these files to Trash may remove them from other devices and shared folders for everyone. This is not local disk optimization."
          )
          List(selection) { item in Text(item.url.path).textSelection(.enabled) }
          HStack {
            Button("Cancel") { confirm = false }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Move to Trash", role: .destructive) {
              confirm = false
              remove()
            }
          }
        }.padding().frame(width: 560, height: 390)
      }
  }
  func forget() {
    folder = nil
    chosen = []
    report = Report()
    message = ""
  }
  func scan(_ root: URL) {
    guard provider.allows(root) else {
      forget()
      return
    }
    chosen = []
    report = Report()
    message = "Checking downloaded files…"
    let work = Task.detached(priority: .utility) {
      try Scan.run(root, maintenance: [], cloud: true)
    }
    task = work
    Task {
      defer { task = nil }
      do {
        report = try await work.value
        message =
          "Checked " + String(report.scanned) + " files · " + String(report.skipped) + " skipped"
      } catch { message = error is CancellationError ? "Cancelled" : error.localizedDescription }
    }
  }
  func remove() {
    guard let root = folder, provider.allows(root), report.root == root else { return }
    let targets = selection
    let keep = report.protected
    moving = true
    Task {
      let completed = await Task.detached(priority: .utility) {
        var sent = Set<URL>()
        _ = try? Scan.move(targets, protected: keep) { u in
          guard CloudProvider.contains(u, under: root) else {
            throw CocoaError(.fileWriteNoPermission)
          }
          try FileManager.default.trashItem(at: u, resultingItemURL: nil)
          sent.insert(u)
        }
        return sent
      }.value
      report.removeTrashed(completed)
      moving = false
      chosen = []
      message =
        String(completed.count) + " moved to Trash · " + String(targets.count - completed.count)
        + " skipped"
    }
  }
}
