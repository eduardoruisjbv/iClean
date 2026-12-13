import Foundation

if CommandLine.arguments.contains("--maintenance") {
  let prefs = UserDefaults.standard
  guard prefs.bool(forKey: "weeklyCleanup"),
    Date().timeIntervalSince1970 - prefs.double(forKey: "lastCleanup") >= 604800
  else { exit(0) }
  do {
    let (count, _) = try Advice.automatic()
    prefs.set(Date().timeIntervalSince1970, forKey: "lastCleanup")
    prefs.set(count, forKey: "lastLoginCount")
    prefs.synchronize()
  } catch { exit(1) }
  exit(0)
}
CleanApp.main()
