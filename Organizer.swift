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
      Text(base.path + " · Synced changes affect all devices. Existing files are never replaced.")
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
    let root = base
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
