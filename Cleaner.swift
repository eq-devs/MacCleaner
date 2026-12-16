import SwiftUI

enum Phase { case idle, scanning, ready, cleaning, done }

// What the last clean really did.
struct Outcome {
    var freed: Int64 = 0
    var left: [String] = []   // titles that could not be fully removed
}

@MainActor
final class Cleaner: ObservableObject {
    @Published var phase = Phase.idle
    @Published var rows: [Row] = []
    @Published var progress = 0.0        // 0...1, for the scan or the clean
    @Published var current = ""          // title of the row being cleaned
    @Published var free: Int64 = 0
    @Published var total: Int64 = 0
    @Published var outcome = Outcome()

    // Selected rows on one page. nil is the Smart Clean page, which covers everything.
    func selected(in area: Area?) -> [Row] { rows.filter { $0.on && (area == nil || $0.area == area) } }

    func rows(in section: Area) -> [Row] { rows.filter { $0.area == section } }
    func sum(_ rows: [Row]) -> Int64 { rows.reduce(0) { $0 + $1.bytes } }

    func scan() async {
        guard phase != .scanning, phase != .cleaning else { return }
        phase = .scanning
        rows = []
        progress = 0
        refreshDisk()
        var finished = 0
        await withTaskGroup(of: [Row].self) { group in
            for (i, scanner) in scanners.enumerated() {
                group.addTask {
                    scanner().enumerated().map { j, row in
                        var row = row
                        row.order = i * 100 + j
                        row.suggested = row.on
                        return row
                    }
                }
            }
            for await found in group {
                rows = (rows + found).sorted { $0.order < $1.order }
                finished += 1
                progress = Double(finished) / Double(scanners.count)
            }
        }
        phase = .ready
    }

    func clean(_ area: Area?) async {
        let work = selected(in: area)
        guard phase == .ready, !work.isEmpty else { return }
        phase = .cleaning
        progress = 0
        outcome = Outcome()
        let all = max(sum(work), 1)
        var done: Int64 = 0
        for row in work {
            current = row.title
            // Measure again afterwards, so the result shows what is really gone.
            let left = await Task.detached { () -> Int64 in
                row.clean()
                return row.paths.isEmpty ? 0 : size(row.paths)
            }.value
            outcome.freed += max(row.bytes - left, 0)
            if left > row.bytes / 10 {
                outcome.left.append(row.title)
            } else {
                rows.removeAll { $0.id == row.id }
            }
            done += row.bytes
            progress = Double(done) / Double(all)
        }
        refreshDisk()
        phase = .done
    }

    func showResults() { if phase == .done { phase = .ready } }

    func refreshDisk() {
        let values = try? URL(fileURLWithPath: home).resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        total = Int64(values?.volumeTotalCapacity ?? 0)
    }
}

// MARK: - Pages and labels

enum Area: String, CaseIterable, Identifiable {
    case projects = "Projects", android = "Android", xcode = "Xcode", simulators = "Simulators", system = "System"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .projects: "hammer.fill"
        case .android: "shippingbox.fill"
        case .xcode: "wrench.and.screwdriver.fill"
        case .simulators: "iphone"
        case .system: "internaldrive.fill"
        }
    }

    var about: String {
        switch self {
        case .projects: "Build files and packages from your Flutter, Android, Rust and Swift projects."
        case .android: "Gradle versions and caches, NDKs and emulator images."
        case .xcode: "Build cache, iPhone debug files and leftovers from old runs."
        case .simulators: "iOS versions, and the apps and data inside each simulator."
        case .system: "App caches, Homebrew downloads and the Trash."
        }
    }

    var color: Color {
        switch self {
        case .projects: Color(red: 1.00, green: 0.45, blue: 0.62)
        case .android: Color(red: 0.36, green: 0.86, blue: 0.60)
        case .xcode: Color(red: 0.36, green: 0.70, blue: 1.00)
        case .simulators: Color(red: 1.00, green: 0.73, blue: 0.33)
        case .system: Color(red: 0.72, green: 0.58, blue: 1.00)
        }
    }
}

enum Care { case safe, review, erases }

extension Row {
    var area: Area {
        func any(_ prefixes: String...) -> Bool { prefixes.contains(where: id.hasPrefix) }
        if any("build", "dartserver", "pub", "pods", "shorebird") { return .projects }
        if any("gradle", "ndk", "images", "avd") { return .android }
        if any("derived", "devicesupport", "temp") { return .xcode }
        if any("runtime", "sim", "xctest") { return .simulators }
        return .system
    }

    var care: Care {
        if id.hasPrefix("sim-") || id == "trash" { return .erases }
        return suggested ? .safe : .review
    }
}
