<table border="0">
  <tr>
    <td>
      <!-- VERSION -->v1.0.0
      <!-- DATE -->30-Dec-2026<br>
      macOS<br>
      <a href="https://landenlabs.com">Home</a>
    </td>
    <td>
      <a href="https://landenlabs.com">
        <img src="screens/landenlabs.webp" width="300" alt="LanDen Labs">
      </a>
    </td>
  </tr>
</table>

# MacCleaner

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-blue)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![License](https://img.shields.io/badge/license-Apache-green)

A disk cleanup tool for macOS in Swift / SwiftUI. It is the Mac version of the Windows program [cs-WinCleaner](https://github.com/landenlabs/cs-WinCleaner).

Pick a page on the left. Each page scans one area and lists **cleanup groups** with checkboxes. Select a group to see its items, and uncheck the ones you want to keep. Nothing is deleted until you click **Clean Selected** and confirm.

**By [LanDen Labs](https://github.com/landenlabs) (2026)**

![Temporary Files page](screens/temporary-files.png)

## Pages

| Page | What it finds |
| --- | --- |
| **Temporary Files** | User temp files, crash reports, old logs, app caches, Trash, device updates and backups; Chrome, Edge, Brave, Vivaldi, Arc, Opera, Firefox and Safari caches; Slack, Teams, VS Code and other Electron app caches; Xcode DerivedData, device support, archives and simulator caches; Swift PM, CocoaPods, Carthage, Homebrew, npm, Yarn, pnpm, pip, uv, NuGet, Cargo, Go, PyInstaller, Gradle, Maven, Android, JetBrains and Android Studio caches |
| **Chrome Deep Clean** | Traces of browsing in every Chrome profile (also Beta, Canary and Chromium): caches, history, cookies, open tabs, site storage, ad and network records. Bookmarks, passwords and extensions are never listed |
| **App Leftovers** | Data in `~/Library` named after apps whose vendor has nothing installed any more |
| **Startup Items** | Launch agents whose program is gone. **Show All** lists every agent and daemon |
| **Old IDE Versions** | Caches of Android Studio and JetBrains versions you have upgraded from |
| **Build Output** | `.build`, Xcode `build` / `DerivedData`, `Pods`, `node_modules`, Gradle, Maven, Cargo, CMake and .NET output, Python bytecode, tool caches, virtual environments and PyInstaller work folders, in the project folders you add in **Settings** (⌘,) |
| **Storage** | Status only: free and purgeable space, local Time Machine snapshots, and files of 500 MB or more in your home folder |

### Compared with WinCleaner

| WinCleaner | Here |
| --- | --- |
| Store App Leftovers | App Leftovers |
| Startup & Services | Startup Items |
| Disk Cleanup (status) | Storage |
| Requires administrator | Needs Full Disk Access |
| Environment Variables, Registry Leftovers, Taskbar | No counterpart on a Mac |
| Shortcuts, Python Installs, NuGet packages unused for 90 days, recent downloads, DNS cache | Not included |

## Full Disk Access

A purple dot marks pages where macOS hides some items: the Trash, Safari, device backups, and apps that keep their data in a container. To include them, add MacCleaner in **System Settings > Privacy & Security > Full Disk Access** and restart it. Everything else works without it.

`build_app.sh` signs the app only for this Mac, so macOS may ask for the permission again after you rebuild it.

MacCleaner never asks for an administrator password. Files that belong to the system, such as those in `/Library` and `/var/log`, are not cleaned.

## Safety

- Temp files and build output newer than the **Keep newer than** setting (24 h at first) are kept. Age is the latest of the created, modified and status-changed times, because unpacking an archive can backdate the first two.
- macOS lets a program delete files that another one is using. MacCleaner lists open files with `lsof` before it cleans and skips every item with an open file in it. If the list can't be read, nothing is deleted. Open files of other users and of the system can't be seen.
- **Chrome Deep Clean** checks only caches by default, and skips a browser that is running.
- Symbolic links are never followed, and other disks are never entered.
- **App Leftovers** checks nothing by default and moves items to the Trash. It offers an item only when it is 30 days old and no app, launch agent or installer package of the same vendor is found. Data of command-line tools can look the same, so review each item.
- **Startup Items** moves launch agents to the backup folder. Click **Backups** to open it.
- **Old IDE Versions** keeps the newest version, installed versions, settings and plugins. Local History is a separate group.
- **Build Output** offers a folder only when the matching project file is next to it, it holds what that tool generates, and git tracks nothing in it. Folders in a repository that git can't read, and folders that hold a repository, are kept. (Swift's `.build` is the exception: its package checkouts are repositories.) Everything is checked again just before it is deleted.
- Everything else is deleted directly and does not go to the Trash.
- Sizes are space used on disk. Files that share space (APFS clones, hard links) and local snapshots can make the space you gain smaller.

## Build and run

Needs Xcode or its command-line tools.

```bash
./run.sh                                       # build, install in /Applications, and start
INSTALL_DIR=./dist NO_OPEN=1 ./build_app.sh    # build only
swift test                                     # tests use their own temporary folders
```

To print what a scan finds, without a window (it never cleans):

```bash
/Applications/MacCleaner.app/Contents/MacOS/MacCleaner --scan
/Applications/MacCleaner.app/Contents/MacOS/MacCleaner --scan tempfiles
/Applications/MacCleaner.app/Contents/MacOS/MacCleaner --scan buildoutput ~/projects
```

## Saved data

`~/Library/Application Support/MacCleaner/state.json` holds your settings, checkbox choices, the items you unchecked, and how often each group and item was cleaned. Groups you have cleaned before are listed first. Removed launch agents are in the `backups` folder next to it.

## Code layout

```
Sources/CleanerCore/            library (no UI)
  Model.swift                   CleanerModule, CleanupGroup, CleanupEntry, CleanResult, ModuleCatalog
  FileWalker.swift              measuring and deleting, PathPattern
  System.swift                  OpenFiles (lsof), GitFiles, RunningApps, Full Disk Access check
  AppState.swift                history, remembered choices, exclusions
  Modules/                      one file per page, and TempRuleCatalog
Sources/MacCleaner/             SwiftUI app
Tests/CleanerCoreTests/
```

**To add a temp location**, add a `FolderRule` to `TempRuleCatalog`. If it is in `~/Library/Caches`, also add its folder to `knownCaches`.
**To add a page**, implement `CleanerModule` and add it to `ModuleCatalog.all()`.

## License and privacy

[Apache License 2.0](LICENSE). MacCleaner collects no data and makes no internet connections.
