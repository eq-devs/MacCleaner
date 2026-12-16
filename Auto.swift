import Foundation

// Daily cleaning without a window. Only rows marked auto: old, and rebuilt when needed.
//   MacCleaner --auto             clean now
//   MacCleaner --auto --dry-run   only show what would go
enum Auto {
    static let label = "com.estai.maccleaner.auto"
    static let plist = home + "/Library/LaunchAgents/\(label).plist"
    static let log = home + "/Library/Logs/MacCleaner.log"

    static func runNow(dry: Bool) {
        var total: Int64 = 0
        for scanner in autoScanners {
            for row in scanner() where row.auto {
                write("\(dry ? "Would clean" : "Cleaning") \(row.title): \(gb(row.bytes))", dry: dry)
                if dry { row.paths.forEach { print("    " + $0) } } else { row.clean() }
                total += row.bytes
            }
        }
        write("\(dry ? "Would free" : "Freed") about \(gb(total))", dry: dry)
    }

    private static func write(_ text: String, dry: Bool) {
        print(text)
        guard !dry else { return }
        let line = Data("\(Date().formatted(.iso8601)) \(text)\n".utf8)
        if let file = FileHandle(forWritingAtPath: log) {
            file.seekToEndOfFile()
            file.write(line)
            try? file.close()
        } else {
            try? line.write(to: URL(fileURLWithPath: log))
        }
    }

    static var isOn: Bool { exists(plist) }

    // Every day at 13:00. If the Mac is asleep then, it runs on wake.
    static func set(_ on: Bool) {
        let domain = "gui/\(getuid())"
        sh(["/bin/launchctl", "bootout", domain + "/" + label])
        try? FileManager.default.removeItem(atPath: plist)
        guard on, let exe = Bundle.main.executablePath else { return }
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe, "--auto"],
            "StartCalendarInterval": ["Hour": 13, "Minute": 0],
            "ProcessType": "Background",
            "LowPriorityIO": true,
        ]
        try? FileManager.default.createDirectory(atPath: home + "/Library/LaunchAgents", withIntermediateDirectories: true)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0),
              (try? data.write(to: URL(fileURLWithPath: plist))) != nil else { return }
        if run(["/bin/launchctl", "bootstrap", domain, plist]).status != 0 {
            try? FileManager.default.removeItem(atPath: plist)
        }
    }
}

// Short on purpose: 29 GB, 4.7 GB, 395 MB.
func gb(_ bytes: Int64) -> String {
    let b = Double(bytes)
    if b < 999.5e6 { return String(format: "%.0f MB", b / 1e6) }
    return String(format: b < 9.95e9 ? "%.1f GB" : "%.0f GB", b / 1e9)
}
