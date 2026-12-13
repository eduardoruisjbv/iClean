import CryptoKit
import Foundation

enum Area: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case cleanup = "Cleanup"
  case duplicates = "Duplicates"
  case installers = "Installers"
  case files = "Large & old files"
  case organize = "Organize"
  case cloud = "Cloud Cleanup"
  case apps = "Applications"
  case performance = "Performance"
  case protection = "Protection"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .overview: return "rectangle.grid.2x2"
    case .cleanup: return "trash"
    case .duplicates: return "square.on.square"
    case .installers: return "shippingbox"
    case .files: return "archivebox"
    case .organize: return "folder.badge.gearshape"
    case .cloud: return "icloud"
    case .apps: return "square.grid.2x2"
    case .performance: return "gauge.with.dots.needle.67percent"
    case .protection: return "checkmark.shield"
    }
  }
}
struct FileStamp: Equatable, Sendable {
  let dev: Int32
  let inode: UInt64
  let size: Int64
  let modified: Int
  let nanos: Int
  let changed: Int
  let changeNanos: Int
  init?(_ u: URL) {
    var s = stat()
    guard u.isFileURL,
      u.resolvingSymlinksInPath().standardizedFileURL.path == u.standardizedFileURL.path,
      lstat(u.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
      s.st_flags & UInt32(SF_DATALESS) == 0, s.st_uid == getuid(), s.st_size > 0
    else { return nil }
    dev = s.st_dev
    inode = s.st_ino
    size = s.st_size
    modified = s.st_mtimespec.tv_sec
    nanos = s.st_mtimespec.tv_nsec
    changed = s.st_ctimespec.tv_sec
    changeNanos = s.st_ctimespec.tv_nsec
  }
}
struct Entry: Identifiable, Sendable {
  let url: URL
  let stamp: FileStamp
  var keeper: URL?
  var keeperStamp: FileStamp?
  let type: String
  var id: URL { url }
  var bytes: Int64 { stamp.size }
}
struct Report: Sendable {
  var rows = [Area: [Entry]]()
  var skipped = 0
  var scanned = 0
  var protected = Set<URL>()
  var volume: Int64 = 0
  var root: URL?

  mutating func removeTrashed(_ urls: Set<URL>) {
    guard !urls.isEmpty else { return }
    for key in Array(rows.keys) {
      rows[key]?.removeAll { entry in
        guard urls.contains(entry.url) else { return false }
        if key != .cleanup { volume = max(0, volume - entry.bytes) }
        return true
      }
    }
  }
}
enum Scan {
  static let installerFormats = ["dmg", "pkg"]
  static func hash(_ e: Entry) throws -> Data {
    let f = try FileHandle(forReadingFrom: e.url)
    defer { try? f.close() }
    var h = SHA256()
    while let data = try f.read(upToCount: 1024 * 1024), !data.isEmpty {
      try Task.checkCancellation()
      h.update(data: data)
    }
    return Data(h.finalize())
  }
  static func contentMatches(_ a: URL, _ b: URL) throws -> Bool {
    let x = try FileHandle(forReadingFrom: a)
    defer { try? x.close() }
    let y = try FileHandle(forReadingFrom: b)
    defer { try? y.close() }
    while true {
      try Task.checkCancellation()
      let l = try x.read(upToCount: 1_048_576)
      let r = try y.read(upToCount: 1_048_576)
      if l != r { return false }
      if l?.isEmpty != false { return true }
    }
  }
  static func mac(
    home: URL = .homeDirectory, shared: URL = URL(fileURLWithPath: "/Users/Shared"),
    progress: @Sendable (Int) -> Void
  ) throws -> Report {
    let maintenance = ["Library/Caches", "Library/Logs"].map { home.appending(path: $0) }
    return try run(home, maintenance: maintenance, additional: [shared], progress: progress)
  }

  static func run(
    _ root: URL, maintenance: [URL], additional: [URL] = [], maintenanceOnly: Bool = false,
    cloud: Bool = false,
    progress: @Sendable (Int) -> Void = { _ in }
  )
    throws -> Report
  {
    var report = Report()
    report.root = root
    var buckets = [Int64: [Entry]]()
    var seen = Set<URL>()
    let now = Int(Date().timeIntervalSince1970)
    let fm = FileManager.default
    for (i, base) in ([root] + additional + maintenance).enumerated() {
      if maintenanceOnly && i <= additional.count { continue }
      var errors = 0
      guard
        let it = fm.enumerator(
          at: base,
          includingPropertiesForKeys: [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
          ], options: [.skipsHiddenFiles, .skipsPackageDescendants],
          errorHandler: { _, _ in
            errors += 1
            return true
          })
      else {
        report.skipped += 1
        continue
      }
      for case let u as URL in it {
        try Task.checkCancellation()
        guard
          let v = try? u.resourceValues(forKeys: [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
          ]), v.isSymbolicLink != true,
          v.isPackage != true
            || (v.isDirectory == false && installerFormats.contains(u.pathExtension.lowercased())),
          cloud || v.isUbiquitousItem != true
        else {
          it.skipDescendants()
          report.skipped += 1
          continue
        }
        if v.isDirectory == true {
          if (try? u.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true {
            it.skipDescendants()
            report.skipped += 1
            continue
          }
          if [
            "Library", "node_modules", "Pods", "DerivedData", "vendor", "Applications", "System",
            "Backups.backupdb",
          ].contains(u.lastPathComponent) {
            it.skipDescendants()
          }
          continue
        }
        guard let stamp = FileStamp(u), seen.insert(u).inserted else {
          report.skipped += 1
          continue
        }
        report.scanned += 1
        if report.scanned % 250 == 0 { progress(report.scanned) }
        let age = (now - stamp.modified) / 86400
        if i > additional.count {
          let minimumDays = base.lastPathComponent == "Caches" && !maintenanceOnly ? 7 : 30
          guard age >= minimumDays, stamp.size >= 65536,
            !["db", "sqlite", "sqlite3", "wal", "shm", "plist"].contains(
              u.pathExtension.lowercased()), !u.lastPathComponent.hasSuffix("-wal"),
            !u.lastPathComponent.hasSuffix("-shm")
          else { continue }
          report.rows[.cleanup, default: []].append(
            Entry(url: u, stamp: stamp, type: base.lastPathComponent))
        } else {
          report.volume += stamp.size
          let entry = Entry(
            url: u, stamp: stamp, type: age >= 180 ? "Older than 6 months" : "Large file")
          if !cloud && installerFormats.contains(u.pathExtension.lowercased()) {
            report.rows[.installers, default: []].append(
              Entry(url: u, stamp: stamp, type: u.pathExtension.uppercased()))
          } else if stamp.size >= 100_000_000 || age >= 180 {
            report.rows[.files, default: []].append(entry)
          }
          buckets[stamp.size, default: []].append(entry)
        }
      }
      report.skipped += errors
    }
    for matches in buckets.values where matches.count > 1 {
      var byHash = [Data: Entry]()
      for item in matches.sorted(by: { $0.url.path < $1.url.path }) {
        try Task.checkCancellation()
        do {
          guard FileStamp(item.url) == item.stamp else {
            report.skipped += 1
            continue
          }
          let digest = try hash(item)
          guard FileStamp(item.url) == item.stamp else {
            report.skipped += 1
            continue
          }
          if let keep = byHash[digest] {
            guard FileStamp(keep.url) == keep.stamp, try contentMatches(keep.url, item.url) else {
              report.skipped += 1
              continue
            }
            report.protected.insert(keep.url)
            report.rows[.duplicates, default: []].append(
              Entry(
                url: item.url, stamp: item.stamp, keeper: keep.url, keeperStamp: keep.stamp,
                type: "Exact copy"))
          } else {
            byHash[digest] = item
          }
        } catch is CancellationError { throw CancellationError() } catch { report.skipped += 1 }
      }
    }
    let copies = Set((report.rows[.duplicates] ?? []).map(\.url))
    for category in [Area.files, .installers] {
      report.rows[category]?.removeAll {
        copies.contains($0.url) || report.protected.contains($0.url)
      }
    }
    for key in Array(report.rows.keys) { report.rows[key]?.sort { $0.bytes > $1.bytes } }
    return report
  }
  static func stillValid(_ e: Entry) throws -> Bool {
    guard FileStamp(e.url) == e.stamp else { return false }
    if let keep = e.keeper {
      guard let stamp = e.keeperStamp, FileStamp(keep) == stamp, try contentMatches(e.url, keep),
        FileStamp(keep) == stamp, FileStamp(e.url) == e.stamp
      else { return false }
    }
    return true
  }
  static func move(_ items: [Entry], protected: Set<URL>, trash: (URL) throws -> Void) throws -> Int
  {
    var moved = 0
    for item in items where !protected.contains(item.url) {
      try Task.checkCancellation()
      do {
        if try stillValid(item) {
          try trash(item.url)
          moved += 1
        }
      } catch is CancellationError { throw CancellationError() } catch { continue }
    }
    return moved
  }
}

enum Advice {
  static func utility(_ name: String) -> Bool {
    [
      "linearmouse", "betterdisplay", "1password", "ifan control", "igamemode", "iclean",
      "karabiner", "driver", "vpn", "backup", "security", "logi options", "password",
    ].contains { name.localizedCaseInsensitiveContains($0) }
  }
  static func unused(_ name: String, last: Date?, now: Date = Date()) -> Bool {
    guard !utility(name), let last else { return false }
    return now.timeIntervalSince(last) >= 90 * 86400
  }
  static func startup(_ dump: String, uid: Int = Int(getuid())) -> [String] {
    var result = Set<String>()
    var mine = false
    var name = ""
    var kind = ""
    for raw in dump.split(separator: "\n") {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("Records for UID ") {
        mine = line.hasPrefix("Records for UID " + String(uid) + " :")
        name = ""
        kind = ""
      }
      guard mine else { continue }
      if line.hasPrefix("Name: ") {
        name = String(line.dropFirst(6))
        kind = ""
      }
      if line.hasPrefix("Type: ") { kind = String(line.dropFirst(6)) }
      guard line.hasPrefix("Disposition: [enabled, allowed"), !name.isEmpty, !utility(name) else {
        continue
      }
      let login = kind.contains("login item")
      guard login || kind.contains("background tasks") || kind.contains("legacy agent") else {
        continue
      }
      let lower = name.lowercased()
      guard !["update", "install", "crash"].contains(where: lower.contains) else { continue }
      for (group, brands) in [
        (
          "Browser",
          ["google chrome", "firefox", "brave", "microsoft edge", "arc", "safari", "opera"]
        ), ("Game client", ["steam", "battle.net", "riot client", "epic games"]),
        ("AI app", ["chatgpt", "claude", "codex", "gemini", "antigravity"]),
      ] {
        if brands.contains(where: {
          lower == $0 || lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ".")
        }) {
          result.insert(name + " · " + group + (login ? " login item" : " background activity"))
        }
      }
    }
    return result.sorted()
  }
  static func eligible(_ item: Entry, home: URL = .homeDirectory, now: Date = Date()) -> Bool {
    let file = item.url.standardizedFileURL
    let ext = file.pathExtension.lowercased()
    let prefix = home.resolvingSymlinksInPath().appending(path: "Library").path + "/"
    return now.timeIntervalSince1970 - Double(item.stamp.modified) >= 90 * 86400
      && item.keeper == nil
      && ((file.path.hasPrefix(prefix + "Caches/") && ["tmp", "cache"].contains(ext))
        || (file.path.hasPrefix(prefix + "Logs/") && ext == "log"))
  }
  static func automatic() throws -> (Int, Int) {
    let roots = ["Caches", "Logs"].map { URL.homeDirectory.appending(path: "Library/" + $0) }
    let report = try Scan.run(.homeDirectory, maintenance: roots, maintenanceOnly: true)
    let items = (report.rows[.cleanup] ?? []).filter { eligible($0) }
    let count = try Scan.move(items, protected: []) {
      try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }
    return (count, items.count - count + report.skipped)
  }
}

struct SortMove: Identifiable, Sendable {
  let id: URL
  let target: URL
  let stamp: FileStamp
  let folder: String
  static func plan(_ base: URL, detailed: Bool = false) throws -> [Self] {
    let groups = [
      "Images": "jpg jpeg png heic heif tif tiff webp gif svg avif bmp",
      "Documents": "pdf doc docx pages txt rtf xls xlsx numbers ppt pptx keynote key csv odt md",
      "Videos": "mov mp4 m4v mkv avi webm mpg mpeg", "Audio": "wav mp3 m4a aac flac ogg aiff",
      "Archives": "zip rar tar gz 7z",
      "Installers": Scan.installerFormats.joined(separator: " "),
    ]
    let fm = FileManager.default
    let root = base.resolvingSymlinksInPath()
    let files = try fm.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    return files.compactMap { u in
      guard let stamp = FileStamp(u),
        let group = groups.first(where: {
          $0.value.split(separator: " ").contains(Substring(u.pathExtension.lowercased()))
        })?.key
      else { return nil }
      let ext = u.pathExtension.lowercased()
      let format =
        [
          "jpg": "JPEG", "jpeg": "JPEG", "doc": "Word", "docx": "Word", "xls": "Excel",
          "xlsx": "Excel", "ppt": "PowerPoint", "pptx": "PowerPoint", "txt": "Text", "tif": "TIFF",
          "pages": "Pages", "numbers": "Numbers", "key": "Keynote",
        ][ext] ?? ext.uppercased()
      var destination = root.appending(path: group)
      if detailed { destination.append(path: format) }
      let target = destination.appending(path: u.lastPathComponent)
      guard !fm.fileExists(atPath: target.path),
        target.deletingLastPathComponent().resolvingSymlinksInPath().path
          == target.deletingLastPathComponent().path
      else { return nil }
      return Self(
        id: u, target: target, stamp: stamp, folder: detailed ? group + "/" + format : group)
    }.sorted { $0.id.path < $1.id.path }
  }
  func apply() throws {
    let fm = FileManager.default
    let dir = target.deletingLastPathComponent()
    guard FileStamp(id) == stamp, dir.resolvingSymlinksInPath().path == dir.path else {
      throw CocoaError(.fileWriteUnknown)
    }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    guard dir.resolvingSymlinksInPath().path == dir.path, FileStamp(id) == stamp else {
      throw CocoaError(.fileWriteUnknown)
    }
    try fm.moveItem(at: id, to: target)
  }
}

enum CloudProvider: String, CaseIterable {
  case apple = "iCloud Drive"
  case google = "Google Drive · Beta"
  func root(home: URL = .homeDirectory) -> URL {
    home.appending(
      path: self == .apple ? "Library/Mobile Documents/com~apple~CloudDocs" : "Library/CloudStorage"
    )
  }
  func allows(_ selected: URL, home: URL = .homeDirectory) -> Bool {
    let base = root(home: home).resolvingSymlinksInPath().standardizedFileURL.pathComponents
    let path = selected.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    guard path.starts(with: base) else { return false }
    if self == .apple { return true }
    guard path.count > base.count else { return false }
    let account = path[base.count]
    return account.hasPrefix("GoogleDrive-") && account.count > 12
  }
  static func contains(_ file: URL, under folder: URL) -> Bool {
    let root = folder.standardizedFileURL.pathComponents
    let path = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    return path.count > root.count && path.starts(with: root)
  }
}

enum StartupPolicy {
  static let supported = [
    "Steam", "Battle.net", "Riot Client", "Epic Games Launcher", "Google Chrome", "Brave Browser",
    "Firefox", "Microsoft Edge", "Arc", "Opera", "Safari", "Claude", "ChatGPT", "Codex",
    "Antigravity",
  ]
  static func background(_ records: [String]) -> [String] {
    let suffix = " - background tasks"
    return Array(
      Set(
        records.compactMap { record -> String? in
          guard record.hasSuffix(" background activity"),
            let raw = record.components(separatedBy: " · ").first, raw.hasSuffix(suffix)
          else { return nil }
          let app = String(raw.dropLast(suffix.count))
          return supported.contains(app) ? app : nil
        })
    ).sorted()
  }
  static func exact(_ labels: [String], app: String) -> Bool {
    supported.contains(app) && labels.contains(app)
      && !labels.contains(where: { supported.contains($0) && $0 != app })
  }
}
