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
let now = Date()
let old = now.addingTimeInterval(-100 * 86400)
precondition(!Advice.unused("LinearMouse.app", last: old))
precondition(!Advice.unused("Example.app", last: nil))
precondition(Advice.unused("Example.app", last: old))
let fixture = """
  Records for UID 501 :
  Name: Steam
  Type: login item (0x4)
  Disposition: [enabled, allowed, notified]
  Name: LinearMouse
  Type: login item (0x4)
  Disposition: [enabled, allowed, notified]
  Name: Claude
  Type: background tasks (0x2000)
  Disposition: [disabled, allowed, notified]
  Records for UID 502 :
  Name: Safari
  Type: login item (0x4)
  Disposition: [enabled, allowed, notified]
  """
precondition(Advice.startup(fixture, uid: 501) == ["Steam · Game client login item"])
for file in [
  cache.appending(path: "a.tmp"), cache.appending(path: "doc.pdf"),
  home.appending(path: "personal.tmp"),
] {
  try Data(repeating: 2, count: 66000).write(to: file)
  try fm.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
}
let only = try Scan.run(home, maintenance: [cache], maintenanceOnly: true)
let targets = (only.rows[.cleanup] ?? []).filter { Advice.eligible($0, home: home) }
precondition(only.scanned == 3 && targets.map { $0.url.lastPathComponent } == ["a.tmp"])
print("Usage, startup and opt-in automation checks passed")
let sorting = root.appending(path: "sorting")
try fm.createDirectory(at: sorting, withIntermediateDirectories: true)
let photo = sorting.appending(path: "photo.jpg")
try Data("original".utf8).write(to: photo)
let plan = try SortMove.plan(sorting)
precondition(plan.count == 1)
try plan[0].apply()
try Data("second".utf8).write(to: photo)
let collision = try SortMove.plan(sorting)
precondition(collision.isEmpty)
let cloud = try Scan.run(sorting, maintenance: [], cloud: true)
precondition(cloud.scanned == 2)
print("Organization, collision and local cloud fixture passed")
for name in ["file.docx", "example.pdf", "clip.mp4", "test.PNG", "song.wav"] {
  try Data("test".utf8).write(to: sorting.appending(path: name))
}
let deep = try SortMove.plan(sorting, detailed: true)
precondition(
  Set(deep.map(\.folder)) == [
    "Documents/Word", "Documents/PDF", "Videos/MP4", "Images/PNG", "Images/JPEG", "Audio/WAV",
  ])
precondition(!fm.fileExists(atPath: sorting.appending(path: "Documents").path))
try deep.first { $0.folder == "Documents/Word" }!.apply()
precondition(fm.fileExists(atPath: sorting.appending(path: "Documents/Word/file.docx").path))
print("Type and format preview and nested move passed")

var session = auto
let cacheRow = session.rows[.cleanup]!.first!
let copyRow = session.rows[.duplicates]!.first!
let originalVolume = session.volume
session.removeTrashed([cacheRow.url])
precondition(session.root == auto.root && session.rows[.cleanup]?.isEmpty == true)
precondition(
  session.rows[.duplicates]?.first?.url == copyRow.url && session.volume == originalVolume)
session.removeTrashed([])
precondition(session.rows[.duplicates]?.count == 1)
session.removeTrashed([copyRow.url])
precondition(
  session.rows[.duplicates]?.isEmpty == true && session.volume == originalVolume - copyRow.bytes)
precondition(session.protected == auto.protected)
print("Consecutive cleanup without rescanning passed")

let logs = home.appending(path: "Library/Logs")
try fm.createDirectory(at: logs, withIntermediateDirectories: true)
for (dir, days, name) in [
  (cache, 6, "recent.tmp"), (cache, 7, "week.tmp"), (logs, 29, "recent.log"),
  (logs, 30, "month.log"),
] {
  let file = dir.appending(path: name)
  try Data(repeating: 3, count: 65536).write(to: file)
  try fm.setAttributes(
    [.modificationDate: Date(timeIntervalSinceNow: -Double(days) * 86400)], ofItemAtPath: file.path)
}
let manual = try Scan.mac(home: home, shared: shared) { _ in }
let names = Set((manual.rows[.cleanup] ?? []).map { $0.url.lastPathComponent })
precondition(names.contains("week.tmp") && names.contains("month.log"))
precondition(!names.contains("recent.tmp") && !names.contains("recent.log"))
let week = manual.rows[.cleanup]!.first { $0.url.lastPathComponent == "week.tmp" }!
precondition(!Advice.eligible(week, home: home))
print("Manual cache and log age boundaries and automatic exclusion passed")
let appleRoot = CloudProvider.apple.root(home: home)
let driveRoot = CloudProvider.google.root(home: home).appending(path: "GoogleDrive-test")
precondition(CloudProvider.apple.allows(appleRoot, home: home))
precondition(CloudProvider.google.allows(driveRoot.appending(path: "My Drive"), home: home))
precondition(!CloudProvider.google.allows(appleRoot, home: home))
precondition(!CloudProvider.apple.allows(driveRoot, home: home))
precondition(!CloudProvider.google.allows(home, home: home))
precondition(!CloudProvider.contains(home, under: driveRoot))
print("Cloud provider boundaries passed")

let downloads = root.appending(path: "Downloads")
try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
for name in ["Editor.DMG", "Tool.pkg", "Copy.dmg", "Other.dmg"] {
  try Data((name == "Copy.dmg" ? "Other.dmg" : name).utf8).write(
    to: downloads.appending(path: name))
}
let simplePlan = try SortMove.plan(downloads)
let nestedPlan = try SortMove.plan(downloads, detailed: true)
precondition(simplePlan.count == 4 && simplePlan.allSatisfy { $0.folder == "Installers" })
precondition(Set(nestedPlan.map(\.folder)) == ["Installers/DMG", "Installers/PKG"])
let installerReview = try Scan.run(downloads, maintenance: [])
let candidates = installerReview.rows[.installers] ?? []
precondition(Set(candidates.map { $0.url.lastPathComponent }) == ["Editor.DMG", "Tool.pkg"])
precondition(installerReview.rows[.duplicates]?.count == 1)
precondition(candidates.allSatisfy { !Advice.eligible($0, home: home) })
print("Installer review, organization and duplicate protection passed")
let services = StartupPolicy.background([
  "Steam - background tasks · Game client background activity",
  "Riot Client · Game client background activity",
  "LinearMouse - background tasks · Utility background activity", "Claude · AI app login item",
])
precondition(services == ["Steam"])
precondition(StartupPolicy.exact(["Steam"], app: "Steam"))
precondition(!StartupPolicy.exact(["Steam Helper"], app: "Steam"))
precondition(!StartupPolicy.exact(["Steam", "Claude"], app: "Steam"))
precondition(!StartupPolicy.exact(["LinearMouse"], app: "LinearMouse"))
print("Login and background separation passed")
