import Foundation

// Scanners that look at age and use, so caches you need today are left alone.

let projectDays = 3   // a project not built for this long is "old"
let cacheDays = 7     // a Gradle version not used for this long is "old"

let projectRoots = ["Desktop", "Documents", "Developer", "development", "Projects",
                    "StudioProjects", "AndroidStudioProjects"]
    .map { home + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }

// True only if we could read everything and no file changed in the last `days` days.
// An unreadable folder counts as in use.
func isStale(_ path: String, days: Int) -> Bool {
    let r = run(["/usr/bin/find", path, "-type", "f", "-mtime", "-\(days)", "-print", "-quit"])
    return r.status == 0 && r.out.isEmpty
}

// MARK: - Project build output

func buildRows() -> [Row] {
    let projects = findProjects().map { buildOutput(of: $0) }.filter { !$0.isEmpty }
    let old = projects.filter { $0.allSatisfy { isStale($0, days: projectDays) } }
    let used = projects.filter { !old.contains($0) }
    return pathRow("build-old", "Old build files (\(old.count) projects)",
                   "Flutter, Android, Rust and Swift projects not built for \(projectDays) days. APK, AAB and IPA outputs are kept.",
                   on: true, auto: true, old.flatMap { $0 })
        + pathRow("build-used", "Build files in use (\(used.count) projects)",
                  "Projects built in the last \(projectDays) days. The next build is slow once.",
                  on: false, used.flatMap { $0 })
}

// Folders that hold a project file. Skips the Flutter SDK itself.
func findProjects() -> [String] {
    guard !projectRoots.isEmpty else { return [] }
    let prune = ["node_modules", ".git", ".dart_tool", "build", "Pods", "target", ".build",
                 "SourcePackages", ".gradle", ".venv"]
    let markers = ["pubspec.yaml", "Cargo.toml", "Package.swift", "build.gradle", "build.gradle.kts"]
    func names(_ all: [String]) -> [String] { Array(all.map { ["-name", $0] }.joined(separator: ["-o"])) }
    let out = sh(["/usr/bin/find"] + projectRoots + ["-type", "d", "("] + names(prune) + [")", "-prune", "-o",
                  "-type", "f", "("] + names(markers) + [")", "-print"])
    let dirs = Set(out.split(separator: "\n").map { (String($0) as NSString).deletingLastPathComponent })
    return dirs.filter { !isInFlutterSDK($0) }.sorted()
}

func isInFlutterSDK(_ path: String) -> Bool {
    var dir = path
    while dir.hasPrefix(home + "/") {
        if exists(dir + "/bin/flutter") && exists(dir + "/packages/flutter") { return true }
        dir = (dir as NSString).deletingLastPathComponent
    }
    return false
}

// Only files a build tool is known to generate. A folder named "build" can also hold
// recordings, screenshots or release files, so it is never deleted as a whole.
func buildOutput(of project: String) -> [String] {
    var found: [String] = []
    let build = project + "/build"

    if exists(project + "/pubspec.yaml") {
        found.append(project + "/.dart_tool")
        found += ["test_cache", "unit_test_assets", "native_assets", "flutter_assets"].map { build + "/" + $0 }
        for child in children(build) {
            let name = (child as NSString).lastPathComponent
            if name == "ios" || name == "macos" {
                found += children(child).filter {
                    let n = ($0 as NSString).lastPathComponent
                    return ["SourcePackages", "XCBuildData", "iphonesimulator"].contains(n)
                        || n.hasPrefix("Debug") || n.hasPrefix("Profile")
                }
                found += ["Build/Intermediates.noindex", "ModuleCache.noindex"].map { child + "/" + $0 }
            } else if name.range(of: "^[0-9a-f]{32}", options: .regularExpression) != nil {
                found.append(child)
            } else {
                found += gradleOutput(child)   // the app, or one Android plugin
            }
        }
        // flutter run does pod install again when Pods is missing.
        found += ["ios", "macos"].map { project + "/" + $0 }
            .filter { exists($0 + "/Podfile.lock") }.map { $0 + "/Pods" }
    }
    if exists(project + "/build.gradle") || exists(project + "/build.gradle.kts") {
        found += gradleOutput(build) + [project + "/.cxx"]
    }
    if exists(project + "/Cargo.toml"), exists(project + "/target/CACHEDIR.TAG") {
        // Cargo puts .fingerprint in each folder it builds into.
        found += sh(["/usr/bin/find", project + "/target", "-maxdepth", "4", "-type", "d",
                     "-name", ".fingerprint", "-prune", "-print"])
            .split(separator: "\n").map { (String($0) as NSString).deletingLastPathComponent }
    }
    if exists(project + "/Package.swift") { found.append(project + "/.build") }

    found = Array(Set(found)).filter(exists).sorted()
    guard !found.isEmpty else { return [] }
    // Leave anything that is committed to git.
    return found.filter { run(["/usr/bin/git", "-C", project, "ls-files", "--", $0]).out.isEmpty }
}

func gradleOutput(_ build: String) -> [String] {
    guard exists(build + "/intermediates") else { return [] }
    return ["intermediates", "generated", "tmp", "kotlin"].map { build + "/" + $0 }
}

// MARK: - Xcode

func derivedRows() -> [Row] {
    let all = children(dev + "/Xcode/DerivedData")
    let old = all.filter { isStale($0, days: projectDays) }
    return pathRow("derived-old", "Old Xcode build cache",
                   "DerivedData not used for \(projectDays) days.", on: true, auto: true, old)
        + pathRow("derived-used", "Xcode build cache in use",
                  "DerivedData. The next build is slow once.", on: false, all.filter { !old.contains($0) })
}

// Flutter and Xcode leave these behind when a run or an upload ends badly.
func tempRow() -> [Row] {
    let prefixes = ["flutter_tools.", "XcodeDistPipeline.", "DTAppAnalyzerExtractorOutput-"]
    let old = children(temp).filter { path in
        let name = (path as NSString).lastPathComponent
        return (prefixes.contains(where: name.hasPrefix) || name.hasSuffix(".xcdistributionlogs"))
            && isStale(path, days: 2)
    }
    return pathRow("temp", "Flutter and Xcode leftovers", "Temporary files from old runs and uploads.",
                   on: true, auto: true, old)
}

// Runtimes installed by older Xcodes. simctl runtime list doesn't show them.
func oldStyleRuntimeRows() -> [Row] {
    children(dev + "/CoreSimulator/Profiles/Runtimes").filter { $0.hasSuffix(".simruntime") }.flatMap {
        pathRow("runtime-" + $0, (($0 as NSString).lastPathComponent as NSString).deletingPathExtension + " simulator system",
                "Delete only if you don't test on this version.", on: false, [$0])
    }
}

func simulatorDataRows() -> [Row] {
    guard let obj = json(["/usr/bin/xcrun", "simctl", "list", "devices", "available", "-j"]) as? [String: Any],
          let devices = obj["devices"] as? [String: [[String: Any]]] else { return [] }
    return devices.values.joined().compactMap { d -> Row? in
        guard let id = d["udid"] as? String, let name = d["name"] as? String,
              d["state"] as? String == "Shutdown" else { return nil }
        let bytes = size([dev + "/CoreSimulator/Devices/" + id])
        guard bytes > 1 << 30 else { return nil }
        let last = (d["lastBootedAt"] as? String)?.prefix(10) ?? "never"
        return Row(id: "sim-" + id, title: "Simulator data: \(name)",
                   note: "Last opened \(last). Erases its apps and logins. The simulator stays.",
                   bytes: bytes, on: false, clean: { sh(["/usr/bin/xcrun", "simctl", "erase", id]) },
                   paths: [dev + "/CoreSimulator/Devices/" + id])
    }.sorted { $0.bytes > $1.bytes }
}

// MARK: - Android

func gradleRows() -> [Row] {
    let caches = children(home + "/.gradle/caches")
    let dists = children(home + "/.gradle/wrapper/dists")
    func version(_ path: String) -> String { (path as NSString).lastPathComponent }

    let versions = caches.filter { version($0).range(of: #"^\d+\.\d"#, options: .regularExpression) != nil }
    let oldVersions = versions.filter { isStale($0, days: cacheDays) }
    let usedNames = Set(versions.filter { !oldVersions.contains($0) }.map(version))
    // gradle-8.14-all belongs to caches/8.14. A fresh download is kept too.
    let oldDists = dists.filter { path in
        let name = version(path)
        guard name.hasPrefix("gradle-") else { return false }
        let v = name.dropFirst("gradle-".count).replacingOccurrences(of: "-(all|bin)$", with: "", options: .regularExpression)
        return !usedNames.contains(v) && isStale(path, days: cacheDays)
    }
    let old = oldVersions + oldDists
    return pathRow("gradle-old", "Old Gradle versions (\(Set(oldVersions.map(version)).count))",
                   "Not used for \(cacheDays) days. Downloaded again if a project needs one.", on: true, auto: true, old)
        + pathRow("gradle-used", "Gradle cache in use",
                  "Stops Gradle. The next Android build downloads again and is slow once.", on: false,
                  (caches + dists).filter { !old.contains($0) },
                  before: { sh(["/usr/bin/pkill", "-f", "GradleDaemon"]) })
}

// Android versions that no emulator uses.
func systemImageRow() -> [Row] {
    let sdk = home + "/Library/Android/sdk"
    let configs = children(home + "/.android/avd").filter { $0.hasSuffix(".avd") }.map { $0 + "/config.ini" }
    var used: [String] = []
    for file in configs {
        // If one emulator can't be read, we can't tell what is unused.
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
        used += text.split(separator: "\n").filter { $0.hasPrefix("image.sysdir") }
            .compactMap { $0.split(separator: "=").last?.trimmingCharacters(in: CharacterSet(charactersIn: " /\r")) }
    }
    // system-images/android-35/google_apis/arm64-v8a
    let images = children(sdk + "/system-images").flatMap(children).flatMap(children)
    let unused = images.filter { path in !used.contains { path.hasSuffix("/" + $0) } }
    let names = Set(unused.compactMap { $0.components(separatedBy: "/system-images/").last?.split(separator: "/").first })
    return pathRow("images", "Android images without an emulator",
                   names.sorted().joined(separator: ", ") + ". Download again in SDK Manager.", on: false, unused)
}

// MARK: - Other

func trashRow() -> [Row] {
    pathRow("trash", "Trash", "Deleted for good.", on: false, children(home + "/.Trash"))
}

func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
