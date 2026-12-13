import Foundation

let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(
  path: UUID().uuidString)
let fm = FileManager.default
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
for (file, text) in [("a", "same"), ("b", "same"), ("c", "diff"), ("d", "same")] {
  try Data(text.utf8).write(to: root.appending(path: file))
}
try fm.createSymbolicLink(
  at: root.appending(path: "sym"), withDestinationURL: root.appending(path: "a"))
let report = try Scan.run(root, maintenance: [])
let dup = report.rows[.duplicates]!
precondition(dup.count == 2 && report.protected.count == 1 && report.scanned == 4)
var chosen = [URL]()
let n = try Scan.move(dup, protected: report.protected) { chosen.append($0) }
precondition(n == 2 && !chosen.contains(root.appending(path: "a")))
try Data("new".utf8).write(to: root.appending(path: "a"))
let stale = try Scan.move(dup, protected: report.protected) { _ in fatalError() }
precondition(stale == 0)
print("Duplicate, symlink, keeper and changed-file checks passed")
let home = root.appending(path: "Home")
let shared = root.appending(path: "Shared")
let cache = home.appending(path: "Library/Caches")
for dir in [shared, cache] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
for dir in [home, shared] { try Data("match".utf8).write(to: dir.appending(path: "copy")) }
let staleCache = cache.appending(path: "old")
try Data(repeating: 1, count: 65536).write(to: staleCache)
try fm.setAttributes(
  [.modificationDate: Date(timeIntervalSinceNow: -40 * 86400)], ofItemAtPath: staleCache.path)
let auto = try Scan.mac(home: home, shared: shared) { _ in }
precondition(
  auto.rows[.duplicates]?.count == 1
    && auto.rows[.cleanup]?.first?.url.resolvingSymlinksInPath().path
      == staleCache.resolvingSymlinksInPath().path
    && auto.scanned == 3)
print("Automatic scope and cache classification passed")
