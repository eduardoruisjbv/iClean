# iClean
Native SwiftUI storage review for Apple Silicon on macOS 26+. MIT licensed local preview.

Build with Xcode 26 tools using `./build.sh`, then `open iClean.app`. The build uses an ad hoc signature.
Run isolated checks with `swiftc Scan.swift Tests/main.swift -o /tmp/iCleanTests && /tmp/iCleanTests`.

Scan Mac checks the home and Shared folders for current-user files on demand, plus user caches and logs. Other accounts and protected system data are excluded. Files at least 100 MB or 180 days old appear for manual review. Matching sizes trigger streaming SHA-256 and byte comparison. One path per duplicate group is reserved. User cache and log review includes files at least 30 days old and 64 KiB. Age does not establish that a file is disposable. Close related apps before cleanup.

Nothing is selected automatically. Review paths before confirming. Selected files are checked again before moving to Trash. Sizes are logical and may differ from space recovered. Results exclude hidden files, packages, links, cloud items and some development and system directories. Avoid actively changing folders. No telemetry or background service.

Applications offers inventory and Finder reveal. Performance shows a snapshot and system shortcuts. Protection reads system settings only. This preview does not include malware detection, application removal or updates, or automatic system tuning.
