import Foundation

// One thing that can be cleaned: what it is, how big, and how to delete it.
struct Row: Identifiable {
    let id: String
    let title: String
    let note: String
    let bytes: Int64
    var on: Bool
    let clean: () -> Void
    var order = 0
    var suggested = false       // selected by default
    var auto = false            // safe for the daily clean
    var paths: [String] = []
    var before: (() -> Void)?   // set when cleaning is just deleting `paths`
}

let home = FileManager.default.homeDirectoryForCurrentUser.path
let dev = home + "/Library/Developer"
let temp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path

// These can return rows marked auto, which the daily clean uses.
let autoScanners: [() -> [Row]] = [buildRows, gradleRows, derivedRows, tempRow]

// Each scanner is read-only. It measures, and returns rows (empty if nothing to clean).
// Rows show in this order, and clean in this order.
let scanners: [() -> [Row]] = autoScanners + [
    systemImageRow,
    runtimeRows,
    oldStyleRuntimeRows,
    simulatorDataRows,
    unavailableSimRow,
    {
        pathRow("devicesupport", "iPhone debug files", "Xcode makes them again when you plug in an iPhone.",
                on: false, children(dev + "/Xcode/iOS DeviceSupport"))
    },
    {
        pathRow("xctest", "Xcode test simulator copies", "Xcode makes them again.",
                on: true, children(dev + "/XCTestDevices"))
    },
    oldNdkRow,
    {
        pathRow("dartserver", "Dart analysis cache", "Close your editor first.",
                on: true, [home + "/.dartServer"])
    },
    {
        pathRow("pub", "Flutter package cache", "The next pub get downloads them again.",
                on: false, ["hosted", "git", "hosted-hashes"].map { home + "/.pub-cache/" + $0 })
    },
    {
        pathRow("pods", "Old CocoaPods files", "Downloaded again when needed.",
                on: true, [home + "/.cocoapods/repos/cocoapods", home + "/Library/Caches/CocoaPods"])
    },
    {
        pathRow("shorebird", "Shorebird Flutter copies", "Shorebird downloads the one it needs.",
                on: false, [home + "/.shorebird/bin/cache/flutter", home + "/.shorebird/bin/cache/previews"])
    },
    {
        pathRow("avd", "Android emulator snapshots", "The next start is slower. Emulator data stays.",
                on: true, children(home + "/.android/avd").filter { $0.hasSuffix(".avd") }.map { $0 + "/snapshots" })
    },
    {
        pathRow("caches", "App caches", "Close your other apps first.",
                on: false, children(home + "/Library/Caches").filter { !$0.hasSuffix("/CocoaPods") })
    },
    brewRow,
    trashRow,
]

// MARK: - Scanners that need more than a path list

func runtimeRows() -> [Row] {
    guard let all = json(["/usr/bin/xcrun", "simctl", "runtime", "list", "-j"]) as? [String: [String: Any]] else { return [] }
    return all.values.compactMap { r -> Row? in
        guard let id = r["identifier"] as? String, let version = r["version"] as? String,
              r["deletable"] as? Bool == true else { return nil }
        let platform = (r["runtimeIdentifier"] as? String)?
            .components(separatedBy: ".").last?.components(separatedBy: "-").first ?? "iOS"
        return Row(id: "runtime-" + id, title: "\(platform) \(version) simulator system",
                   note: "Only if you don't test on this version.",
                   bytes: (r["sizeBytes"] as? NSNumber)?.int64Value ?? 0, on: false,
                   clean: { sh(["/usr/bin/xcrun", "simctl", "runtime", "delete", id]) })
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
}

func unavailableSimRow() -> [Row] {
    guard let obj = json(["/usr/bin/xcrun", "simctl", "list", "devices", "unavailable", "-j"]) as? [String: Any],
          let devices = obj["devices"] as? [String: [[String: Any]]] else { return [] }
    let ids = devices.values.joined().compactMap { $0["udid"] as? String }
    let bytes = size(ids.map { dev + "/CoreSimulator/Devices/" + $0 })
    guard bytes > 1 << 20 else { return [] }
    return [Row(id: "sims", title: "Broken iOS simulators (\(ids.count))",
                note: "Their iOS version is gone, so they can't open.", bytes: bytes, on: true,
                clean: { sh(["/usr/bin/xcrun", "simctl", "delete", "unavailable"]) })]
}

// Keeps the 2 newest NDKs.
func oldNdkRow() -> [Row] {
    let all = children(home + "/Library/Android/sdk/ndk")
        .filter { (try? URL(fileURLWithPath: $0).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    let old = Array(all.dropLast(2))
    let keep = all.suffix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
    return pathRow("ndk", "Old Android NDK (\(old.count))", "Keeps \(keep).", on: false, old)
}

func brewRow() -> [Row] {
    guard let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.fileExists) else { return [] }
    let out = sh([brew, "cleanup", "--prune=all", "-n"])
    guard let match = out.range(of: #"approximately [\d.]+[KMG]B"#, options: .regularExpression) else { return [] }
    let text = out[match].dropFirst("approximately ".count)
    let unit = Double(text.hasSuffix("GB") ? 1 << 30 : text.hasSuffix("MB") ? 1 << 20 : 1 << 10)
    let bytes = Int64((Double(text.dropLast(2)) ?? 0) * unit)
    return [Row(id: "brew", title: "Old Homebrew files", note: "Old versions and downloads.",
                bytes: bytes, on: true, clean: { sh([brew, "cleanup", "--prune=all"]) })]
}

// MARK: - Helpers

func pathRow(_ id: String, _ title: String, _ note: String, on: Bool, auto: Bool = false, _ paths: [String],
             before: @escaping () -> Void = {}) -> [Row] {
    let bytes = size(paths)
    guard bytes > 1 << 20 else { return [] }
    return [Row(id: id, title: title, note: note, bytes: bytes, on: on, clean: { before(); deletePaths(paths) },
                auto: auto, paths: paths, before: before)]
}

func children(_ dir: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { dir + "/" + $0 }
}

// Disk usage in bytes. du with no paths would measure the current folder, so skip that.
func size(_ paths: [String]) -> Int64 {
    let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
    guard !existing.isEmpty else { return 0 }
    // A few at a time is much faster than one after another.
    let chunk = max(1, (existing.count + 15) / 16)
    let groups = stride(from: 0, to: existing.count, by: chunk).map { Array(existing[$0..<min($0 + chunk, existing.count)]) }
    return parallel(groups) { group in
        let total = sh(["/usr/bin/du", "-sck"] + group).split(separator: "\n").last ?? ""
        return (Int64(total.split(separator: "\t").first ?? "") ?? 0) * 1024
    }.reduce(0, +)
}

// Only ever deletes inside the home folder and this user's temp folder.
func deletePaths(_ paths: [String]) {
    let safe = paths.filter { ($0.hasPrefix(home + "/") || $0.hasPrefix(temp + "/")) && !$0.contains("/../") }
    if !safe.isEmpty { sh(["/bin/rm", "-rf", "--"] + safe) }
}

// Like map, but on all cores. Keeps the order.
func parallel<T, R>(_ items: [T], _ work: (T) -> R) -> [R] {
    var results = [R?](repeating: nil, count: items.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: items.count) { i in
        let r = work(items[i])
        lock.withLock { results[i] = r }
    }
    return results.map { $0! }
}

func json(_ args: [String]) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(sh(args).utf8))
}

@discardableResult
func sh(_ args: [String]) -> String { run(args).out }

func run(_ args: [String]) -> (out: String, status: Int32) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: args[0])
    p.arguments = Array(args.dropFirst())
    p.environment = ProcessInfo.processInfo.environment
        .merging(["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return ("", -1) }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (String(decoding: data, as: UTF8.self), p.terminationStatus)
}
