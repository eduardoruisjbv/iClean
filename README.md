# iClean
Native SwiftUI storage review for Apple Silicon on macOS 26+. Open source under the MIT license.

## Install

[Download the Apple Silicon beta](https://github.com/eduardoruisjbv/iClean/releases/tag/v0.2.0-beta.4). Open the DMG and drag iClean to Applications. The app is ad hoc signed and has not been notarized by Apple. Gatekeeper may prevent launch. A SHA-256 checksum accompanies the disk image. Review all proposed changes and keep backups, especially for synced folders.

## Build and test


Build with Xcode 26 tools using `./build.sh`, then `open iClean.app`. The build uses an ad hoc signature.
Run isolated checks with `swiftc Scan.swift Tests/main.swift -o /tmp/iCleanTests && /tmp/iCleanTests`.

## Features

Scan Mac checks the home and Shared folders for current-user files on demand, plus user caches and logs. Other accounts and protected system data are excluded. Files at least 100 MB or 180 days old appear for manual review. Matching sizes trigger streaming SHA-256 and byte comparison. One path per duplicate group is reserved. Manual review includes user caches at least 7 days old and logs at least 30 days old, with a minimum size of 64 KiB. Age does not establish that a file is disposable. Close related apps before cleanup.

After a manual cleanup, remaining results stay available in the current session. Nothing is selected automatically. Review paths before confirming. Selected files are checked again before moving to Trash. Sizes are logical and may differ from space recovered. Results exclude hidden files, packages, links, cloud items and some development and system directories. Avoid actively changing folders. No telemetry. The optional login job exits after checking for maintenance.

Applications offers inventory and Finder reveal. Performance shows a snapshot and system shortcuts. Protection reads system settings only. This preview does not include malware detection, application removal or updates, or automatic system tuning.

## Review and automation

Select All applies to the current category. Select Matches applies to filtered results only. Changing the filter clears the selection. Personal files require manual review.

Cleanup offers optional automatic maintenance, off by default. When enabled, the next launch and subsequent launches at least seven days apart move eligible files to Trash without another prompt. Only user Library/Caches (.tmp and .cache) and Library/Logs (.log) files at least 90 days old and 64 KiB qualify. No daemon runs. Disable the toggle in Cleanup to stop.

Applications prioritizes Spotlight last-use records at least 90 days old, excluding running apps and selected utilities. Missing history is inconclusive. Performance reads current-user login and background records using sfltool. Its format may change and the list is partial. Suggestions use local rules. Review changes in Finder or System Settings.

## Login and organization

Install in Applications before registering the optional login agent from Cleanup. Enable weekly cleanup first. macOS may request approval in Login Items. Registration can trigger an immediate check. The agent uses the same weekly preference and exits without opening a window. There is no persistent monitor.

Organize previews top-level moves in Downloads, Documents and iCloud Drive by extension. Review the selection and confirm to move files. Existing names are skipped. Synced changes may propagate to other devices. The Organize duplicate preview remains read-only. Cloud Cleanup separately requests a folder per provider and allows reviewed Trash moves for downloaded duplicates and large or old files. Google Drive support requires a Finder File Provider folder under Library/CloudStorage. Changes can sync to other devices and collaborators. Cloud cleanup never runs automatically. No download is explicitly requested. Cloud-only items are outside the report. The local tests use temporary folders, not a live iCloud account.

Choose Type for category folders or Type and format for nested folders such as Images/JPEG or Documents/Word. Preview groups files by destination and supports selecting whole groups. Only confirmed moves create folders.

Performance can request System Events access to review supported browsers, game clients and AI apps in /Applications. Confirm the displayed list to remove those Open at Login entries. Open at Login does not change background services. The separate Background Activity feature requests Accessibility access and uses System Settings controls after explicit selection and confirmation. Duplicate labels and unverified changes require manual review. English and Brazilian Portuguese headings are supported. Restore switches in System Settings. Use Login Items in System Settings to add an app back.

Installers lists local DMG and PKG files for manual review regardless of age or size. A disk image may contain personal data. The app does not infer installation status. Duplicate groups are handled separately. Organize can keep these files under Installers or separate DMG and PKG subfolders. Automatic cleanup excludes both formats.
