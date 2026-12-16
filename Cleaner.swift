import SwiftUI

enum Phase { case idle, scanning, ready, cleaning, done }

@MainActor
final class Cleaner: ObservableObject {
    @Published var phase = Phase.idle
    @Published var area: Area?           // nil is the Smart Clean page
    @Published var rows: [Row] = []
    @Published var progress = 0.0        // 0...1, for the scan or the clean
    @Published var current = ""          // title of the row being cleaned
    @Published var free: Int64 = 0
    @Published var total: Int64 = 0
    @Published var batch: [Row] = []     // what the last clean was asked to remove
    @Published var freed: Int64 = 0      // what it really removed
    @Published var left: [String] = []   // titles that could not be fully removed

    func rows(in area: Area) -> [Row] { rows.filter { $0.area == area } }

    // Selected rows on one page. nil covers everything.
    func selected(in area: Area?) -> [Row] { rows.filter { $0.on && (area == nil || $0.area == area) } }

    func scan() async {
        guard phase != .scanning, phase != .cleaning else { return }
        phase = .scanning
        area = nil
        rows = []
        progress = 0
        refreshDisk()
        var finished = 0
        await withTaskGroup(of: [Row].self) { group in
            for (i, scanner) in scanners.enumerated() {
                group.addTask {
                    await offMain {
                        scanner().enumerated().map { j, row in
                            var row = row
                            row.order = i * 100 + j
                            row.suggested = row.on
                            return row
                        }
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

    func clean() async {
        let work = selected(in: area)
        guard phase == .ready, !work.isEmpty else { return }
        batch = work
        freed = 0
        left = []
        progress = 0
        area = nil
        phase = .cleaning
        let all = Double(max(work.sum, 1))
        var done = 0.0
        for row in work {
            current = row.title
            let start = done, share = Double(row.bytes) / all
            await remove(row) { self.progress = start + share * $0 }
            // Measure again, so the result shows what is really gone.
            let rest = row.paths.isEmpty ? 0 : await offMain { size(row.paths) }
            freed += max(row.bytes - rest, 0)
            if rest > row.bytes / 10 { left.append(row.title) } else { rows.removeAll { $0.id == row.id } }
            done += share
            progress = done
        }
        refreshDisk()
        phase = .done
    }

    // Deletes several folders at a time and reports how far it is.
    private func remove(_ row: Row, step: @escaping (Double) -> Void) async {
        guard let before = row.before else { return await offMain(row.clean) }
        await offMain(before)
        var waiting = row.paths[...]
        var finished = 0
        await withTaskGroup(of: Void.self) { group in
            func next() {
                guard let path = waiting.popFirst() else { return }
                group.addTask { await offMain { deletePaths([path]) } }
            }
            for _ in 0..<6 { next() }
            for await _ in group {
                finished += 1
                step(Double(finished) / Double(row.paths.count))
                next()
            }
        }
    }

    func go(_ to: Area?) {
        guard phase != .cleaning else { return }
        area = to
        if phase == .done { phase = .ready }
    }

    func refreshDisk() {
        let values = try? URL(fileURLWithPath: home).resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        total = Int64(values?.volumeTotalCapacity ?? 0)
    }
}

// The work blocks on other programs, so it must stay off Swift's own small thread pool.
func offMain<T>(_ work: @escaping () -> T) async -> T {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
    }
}

// MARK: - Categories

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

extension Row {
    var area: Area {
        func any(_ prefixes: String...) -> Bool { prefixes.contains(where: id.hasPrefix) }
        if any("build", "dartserver", "pub", "pods", "shorebird") { return .projects }
        if any("gradle", "ndk", "images", "avd") { return .android }
        if any("derived", "devicesupport", "temp") { return .xcode }
        if any("runtime", "sim", "xctest") { return .simulators }
        return .system
    }

    var erases: Bool { id.hasPrefix("sim-") || id == "trash" }
}

extension [Row] {
    var sum: Int64 { reduce(0) { $0 + $1.bytes } }
}
