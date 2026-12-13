import CryptoKit
import Foundation

enum Area: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case cleanup = "Cleanup"
  case duplicates = "Duplicates"
  case files = "Large & old files"
  case apps = "Applications"
  case performance = "Performance"
  case protection = "Protection"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .overview: return "sparkles"
    case .cleanup: return "trash"
    case .duplicates: return "square.on.square"
    case .files: return "archivebox"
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
}
enum Scan {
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
    _ root: URL, maintenance: [URL], additional: [URL] = [],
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
          ]), v.isSymbolicLink != true, v.isPackage != true, v.isUbiquitousItem != true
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
          guard age >= 30, stamp.size >= 65536,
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
          if stamp.size >= 100_000_000 || age >= 180 {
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
    report.rows[.files]?.removeAll { copies.contains($0.url) || report.protected.contains($0.url) }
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
