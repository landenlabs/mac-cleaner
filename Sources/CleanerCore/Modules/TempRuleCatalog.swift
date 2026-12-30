// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// The built-in list of temporary-file locations. To support a new app, add a rule here.
public enum TempRuleCatalog {
    private static let system = "macOS"
    private static let browsers = "Browsers"
    private static let applications = "Applications"
    private static let developer = "Developer tools"
    private static let day: TimeInterval = 24 * 3600

    /// Folders in ~/Library/Caches that have their own rule below, or that belong to macOS.
    private static let knownCaches = [
        "com.apple.*", "CloudKit", "FamilyCircle", "GeoServices", "PassKit", "Google", "JetBrains", "Homebrew", "pip", "CocoaPods",
        "org.swift.swiftpm", "org.carthage.CarthageKit", "Yarn", "pnpm", "go-build", "Firefox", "Mozilla", "BraveSoftware", "Microsoft Edge",
        "Vivaldi", "Arc", "Chromium", "com.operasoftware.Opera", ".DS_Store",
    ]

    public static let all: [FolderRule] = [
        FolderRule(id: "mac.usertemp", name: "User temporary files", category: system,
                   description: "Files in your private temp folder ($TMPDIR) and your files in /tmp that programs left behind. Newer files, and folders with a file in use, are kept.",
                   roots: ["$TMPDIR", "/private/tmp"], exclude: ["com.apple.*", "TemporaryItems", ".*"], defaultChecked: true),
        FolderRule(id: "mac.crashreports", name: "Crash reports", category: system,
                   description: "Reports macOS wrote when your apps crashed or hung. Only needed to find the cause of those crashes.",
                   roots: ["~/Library/Logs/DiagnosticReports"], exclude: ["Retired"], risk: .low, defaultChecked: true),
        FolderRule(id: "mac.logs", name: "Old log files", category: system,
                   description: "Files in ~/Library/Logs that haven't changed for 7 days.",
                   roots: ["~/Library/Logs"], minAge: 7 * day, exclude: ["DiagnosticReports", ".DS_Store"], risk: .low, defaultChecked: true),
        FolderRule(id: "mac.appcaches", name: "Other app caches", category: system,
                   description: "Caches in ~/Library/Caches of apps that aren't listed separately. Apps make them again, so their next start may be slower.",
                   roots: ["~/Library/Caches"], exclude: knownCaches, risk: .low),
        FolderRule(id: "mac.trash", name: "Trash", category: system,
                   description: "Permanently deletes the files in the Trash of your startup disk.",
                   roots: ["~/.Trash"], minAge: 0, exclude: [".DS_Store"], risk: .low, needsFullDisk: true),
        FolderRule(id: "mac.updates", name: "iPhone and iPad software updates", category: system,
                   description: "Downloaded device software (.ipsw). It is downloaded again when needed.",
                   roots: ["~/Library/iTunes/*Software Updates"], minAge: 0, risk: .low),
        FolderRule(id: "mac.iosbackup", name: "iPhone and iPad backups", category: system,
                   description: "Backups of your devices on this Mac. Deleting one can't be undone. Finder shows which device each belongs to.",
                   roots: ["~/Library/Application Support/MobileSync/Backup/*"], mode: .wholeRoot, minAge: 0, risk: .high, needsFullDisk: true),

        chromium("browser.chrome", "Google Chrome cache", caches: "Google/Chrome", support: "Google/Chrome", app: "com.google.Chrome"),
        chromium("browser.edge", "Microsoft Edge cache", caches: "Microsoft Edge", support: "Microsoft Edge", app: "com.microsoft.edgemac"),
        chromium("browser.brave", "Brave cache", caches: "BraveSoftware/Brave-Browser", support: "BraveSoftware/Brave-Browser", app: "com.brave.Browser"),
        chromium("browser.vivaldi", "Vivaldi cache", caches: "Vivaldi", support: "Vivaldi", app: "com.vivaldi.Vivaldi"),
        chromium("browser.arc", "Arc cache", caches: "Arc/User Data", support: "Arc/User Data", app: "company.thebrowser.Browser"),
        chromium("browser.opera", "Opera cache", caches: "com.operasoftware.Opera", support: "com.operasoftware.Opera", app: "com.operasoftware.Opera"),
        FolderRule(id: "browser.firefox", name: "Mozilla Firefox cache", category: browsers,
                   description: "Cached web pages and images. History, passwords and cookies are not touched.",
                   roots: ["~/Library/Caches/Firefox/Profiles/*/cache2", "~/Library/Caches/Firefox/Profiles/*/thumbnails"],
                   mode: .wholeRoot, minAge: 0, defaultChecked: true, apps: ["org.mozilla.firefox"]),
        FolderRule(id: "browser.safari", name: "Safari cache", category: browsers,
                   description: "Cached web pages and images. History, passwords and cookies are not touched.",
                   roots: ["~/Library/Caches/com.apple.Safari", "~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"],
                   mode: .wholeRoot, minAge: 0, defaultChecked: true, needsFullDisk: true, apps: ["com.apple.Safari"]),

        FolderRule(id: "app.slack", name: "Slack cache", category: applications,
                   description: "Cached files, scripts and graphics. You stay signed in, and messages are kept.",
                   roots: webCaches("~/Library/Application Support/Slack"),
                   mode: .wholeRoot, minAge: 0, risk: .low, apps: ["com.tinyspeck.slackmacgap"]),
        FolderRule(id: "app.sandboxed", name: "Slack and Teams cache (App Store and new versions)", category: applications,
                   description: "Cached files of the versions that keep their data in a container. You stay signed in, and messages are kept.",
                   roots: webCaches("~/Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack")
                       + webCaches("~/Library/Containers/com.microsoft.teams2/Data/Library/Application Support/Microsoft/MSTeams/EBWebView")
                       + webCaches("~/Library/Containers/com.microsoft.teams2/Data/Library/Application Support/Microsoft/MSTeams/EBWebView/*"),
                   mode: .wholeRoot, minAge: 0, risk: .low, needsFullDisk: true, apps: ["com.tinyspeck.slackmacgap", "com.microsoft.teams2"]),
        FolderRule(id: "app.vscode", name: "Visual Studio Code cache", category: applications,
                   description: "Cached files and downloaded extension packages. Settings and installed extensions are not touched.",
                   roots: webCaches("~/Library/Application Support/Code")
                       + ["~/Library/Application Support/Code/CachedData", "~/Library/Application Support/Code/CachedExtensionVSIXs"],
                   mode: .wholeRoot, minAge: 0, risk: .low, apps: ["com.microsoft.VSCode"]),
        FolderRule(id: "app.electron", name: "Caches of other Electron apps", category: applications,
                   description: "Web caches of apps built on Chromium, such as Discord, Notion or Claude. Settings and sign-ins are not touched.",
                   // "Cache" alone is too common a name; Cache_Data is what Chromium puts in it. Slack and Code are listed above.
                   roots: ["Cache/Cache_Data", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache"].flatMap { cache in
                       ["[!CS]*", "C[!o]*", "Co[!d]*", "S[!l]*"].map { "~/Library/Application Support/\($0)/\(cache)" }
                   },
                   mode: .wholeRoot, minAge: 0, risk: .low),

        FolderRule(id: "dev.deriveddata", name: "Xcode DerivedData", category: developer,
                   description: "Build output, indexes and logs of each Xcode project. The next build makes them again and is slow.",
                   roots: ["~/Library/Developer/Xcode/DerivedData"], minAge: 0, exclude: [".DS_Store"], risk: .low, apps: ["com.apple.dt.Xcode"]),
        FolderRule(id: "dev.devicesupport", name: "Xcode device support", category: developer,
                   description: "Debug symbols copied from devices, one folder per device and system version. Xcode copies them again when you connect the device.",
                   roots: ["~/Library/Developer/Xcode/* DeviceSupport"], minAge: 0, exclude: [".DS_Store"], risk: .low, apps: ["com.apple.dt.Xcode"]),
        FolderRule(id: "dev.archives", name: "Xcode archives", category: developer,
                   description: "Archived builds with their debug symbols (dSYM). You need those to read crash reports of released versions, and they can't be made again.",
                   roots: ["~/Library/Developer/Xcode/Archives/*"], risk: .high, apps: ["com.apple.dt.Xcode"]),
        FolderRule(id: "dev.simulator", name: "Simulator caches", category: developer,
                   description: "Shared caches of the iOS, watchOS and tvOS simulators. Simulated devices and their data are not touched.",
                   roots: ["~/Library/Developer/CoreSimulator/Caches"], minAge: 0, risk: .low, apps: ["com.apple.iphonesimulator"]),
        downloads("dev.swiftpm", "Swift Package Manager cache", ["~/Library/Caches/org.swift.swiftpm"]),
        downloads("dev.cocoapods", "CocoaPods cache", ["~/Library/Caches/CocoaPods"]),
        downloads("dev.carthage", "Carthage cache", ["~/Library/Caches/org.carthage.CarthageKit"]),
        downloads("dev.homebrew", "Homebrew downloads", ["~/Library/Caches/Homebrew"]),
        downloads("dev.npm", "npm cache", ["~/.npm/_cacache"]),
        downloads("dev.yarn", "Yarn cache", ["~/Library/Caches/Yarn"]),
        downloads("dev.pnpm", "pnpm cache", ["~/Library/Caches/pnpm"]),
        downloads("dev.pip", "pip and uv cache", ["~/Library/Caches/pip", "~/.cache/pip", "~/.cache/uv"]),
        downloads("dev.nuget", "NuGet HTTP cache", ["~/.local/share/NuGet/http-cache", "~/.local/share/NuGet/v3-cache", "~/.local/share/NuGet/plugins-cache"]),
        downloads("dev.cargo", "Cargo registry cache", ["~/.cargo/registry/cache", "~/.cargo/registry/src"]),
        FolderRule(id: "dev.go", name: "Go build cache", category: developer,
                   description: "Compiled packages. The next build makes them again.",
                   roots: ["~/Library/Caches/go-build"], mode: .wholeRoot, minAge: 0, risk: .low),
        FolderRule(id: "dev.pyinstaller", name: "PyInstaller cache", category: developer,
                   description: "Files PyInstaller prepared for earlier builds. The next build makes them again.",
                   roots: ["~/Library/Application Support/pyinstaller"], mode: .wholeRoot, minAge: 0, risk: .low),
        FolderRule(id: "dev.gradle", name: "Gradle caches", category: developer,
                   description: "Downloaded libraries and build caches. The next build downloads them again and is slow, and it needs a connection. "
                       + "Stop builds and run \"gradlew --stop\" first.",
                   roots: ["~/.gradle/caches"], minAge: 0, risk: .medium, apps: RunningApps.ides),
        FolderRule(id: "dev.gradledist", name: "Gradle versions (wrapper)", category: developer,
                   description: "Gradle versions downloaded by gradlew. A project downloads its version again when you build it.",
                   roots: ["~/.gradle/wrapper/dists"], minAge: 0, exclude: ["CACHEDIR.TAG"], risk: .low),
        FolderRule(id: "dev.maven", name: "Maven repository", category: developer,
                   description: "Downloaded libraries. Packages you installed there yourself (mvn install) are deleted too and must be built again.",
                   roots: ["~/.m2/repository"], minAge: 0, risk: .medium),
        FolderRule(id: "dev.android", name: "Android SDK caches", category: developer,
                   description: "Download and build caches of the Android tools. Emulators and signing keys are not touched.",
                   roots: ["~/.android/cache", "~/.android/build-cache"], mode: .wholeRoot, minAge: 0, risk: .low),
        FolderRule(id: "dev.ide", name: "JetBrains and Android Studio caches", category: developer,
                   description: "Caches and indexes of every version. Projects are indexed again when you open them. "
                       + "Local History, settings and plugins are not touched. Quit the IDE first.",
                   roots: ["JetBrains/*20??.*", "Google/AndroidStudio*"].flatMap { ["~/Library/Caches/\($0)/caches", "~/Library/Caches/\($0)/index"] },
                   mode: .wholeRoot, minAge: 0, risk: .low, apps: RunningApps.ides),
    ]

    /// The cache folders of an app built on Chromium (Electron, WebView2).
    private static func webCaches(_ folder: String) -> [String] {
        ["Cache", "Code Cache", "GPUCache", "GPUPersistentCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
         "ShaderCache", "GrShaderCache", "Service Worker/CacheStorage"].map { "\(folder)/\($0)" }
    }

    /// Chromium browsers keep page caches in ~/Library/Caches, and graphics caches with the profile.
    private static func chromium(_ id: String, _ name: String, caches: String, support: String, app: String) -> FolderRule {
        let caches = "~/Library/Caches/" + caches, support = "~/Library/Application Support/" + support
        return FolderRule(
            id: id, name: name, category: browsers,
            description: "Cached web pages, scripts and graphics. History, passwords and cookies are not touched. Quit the browser first, or its caches are skipped.",
            roots: ["\(caches)/Cache", "\(caches)/Code Cache", "\(caches)/*/Cache", "\(caches)/*/Code Cache", "\(support)/*/GPUCache",
                    "\(support)/*/Service Worker/CacheStorage", "\(support)/ShaderCache", "\(support)/GrShaderCache"],
            mode: .wholeRoot, minAge: 0, defaultChecked: true, apps: [app])
    }

    private static func downloads(_ id: String, _ name: String, _ roots: [String]) -> FolderRule {
        FolderRule(id: id, name: name, category: developer, description: "Downloaded packages. They are downloaded again when needed.",
                   roots: roots, mode: .wholeRoot, minAge: 0, risk: .low)
    }
}
