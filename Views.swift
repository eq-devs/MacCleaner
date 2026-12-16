import SwiftUI

@MainActor
struct ContentView: View {
    @StateObject private var cleaner: Cleaner
    @State private var area: Area?       // nil is the Smart Clean page
    @State private var confirm = false
    @State private var daily = Auto.isOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(cleaner: @autoclosure @escaping @MainActor () -> Cleaner = Cleaner(), area: Area? = nil) {
        _cleaner = StateObject(wrappedValue: cleaner())
        _area = State(initialValue: area)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Backdrop(tint: area?.color ?? Theme.pink))
        .ignoresSafeArea()
        .frame(minWidth: 940, minHeight: 640)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: area)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: cleaner.phase)
        .task { if cleaner.phase == .idle { await cleaner.scan() } }
        .confirmationDialog("Delete \(gb(cleaner.sum(cleaner.selected(in: area))))?", isPresented: $confirm) {
            Button("Delete", role: .destructive) {
                let picked = area
                Task { await cleaner.clean(picked) }
            }
        } message: { Text(warning) }
    }

    private var warning: String {
        let erased = cleaner.selected(in: area).filter { $0.care == .erases }.map(\.title)
        let start = "This can't be undone."
        return erased.isEmpty ? start + " These files are rebuilt or downloaded again when needed."
            : start + " You will lose the data in: " + erased.joined(separator: ", ") + "."
    }

    private func go(_ to: Area?) {
        area = to
        cleaner.showResults()
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            SidebarItem(title: "Smart Clean", icon: "sparkles", color: Theme.pink, size: nil, on: area == nil) { go(nil) }
                .padding(.bottom, 14)
            ForEach(Area.allCases) { a in
                let bytes = cleaner.sum(cleaner.rows(in: a))
                SidebarItem(title: a.rawValue, icon: a.icon, color: a.color,
                            size: bytes > 0 ? gb(bytes) : nil, on: area == a) { go(a) }
            }
            Spacer()
            dailyCard
            diskCard
        }
        .disabled(cleaner.phase == .cleaning)
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .padding(.bottom, 14)
        .frame(width: 224)
        .background(.black.opacity(0.22))
    }

    private var dailyCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $daily) {
                Text("Daily clean").font(.callout.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).tint(Theme.pink)
            .onChange(of: daily) { _, on in
                guard Auto.isOn != on else { return }
                Auto.set(on)
                daily = Auto.isOn
            }
            Text("Old files only, every day at 13:00").font(.caption).foregroundStyle(Theme.dim)
        }
        .padding(12).card()
    }

    private var diskCard: some View {
        let total = Double(max(cleaner.total, 1))
        let used = Double(max(cleaner.total - cleaner.free, 0)) / total
        let picked = cleaner.phase == .ready ? cleaner.sum(cleaner.selected(in: nil)) : 0
        let gain = min(Double(picked) / total, used)
        return VStack(alignment: .leading, spacing: 7) {
            Text("\(gb(cleaner.free)) free").font(.callout.weight(.semibold))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(Theme.pink).frame(width: g.size.width * used)
                    Capsule().fill(.white.opacity(0.75)).frame(width: g.size.width * (used - gain))
                }
            }
            .frame(height: 6)
            Text(gain > 0 ? "Pink is what you selected" : "of \(gb(cleaner.total))")
                .font(.caption).foregroundStyle(Theme.dim)
        }
        .padding(12).card()
        .accessibilityElement(children: .combine)
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch cleaner.phase {
        case .idle, .scanning: working("Scanning your Mac", "Looking for files you no longer use. Nothing is deleted.")
        case .cleaning: working("Cleaning", cleaner.current)
        case .done: donePage
        case .ready:
            if let area { AreaPage(area: area, cleaner: cleaner, clean: { confirm = true }) } else { smartPage }
        }
    }

    private func working(_ title: String, _ note: String) -> some View {
        VStack(spacing: 34) {
            Ring(parts: [(cleaner.progress, Theme.pink)]) {
                Text("\(Int(cleaner.progress * 100))%").font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText())
            }
            .animation(.smooth, value: cleaner.progress)
            VStack(spacing: 8) {
                Text(title).font(.system(size: 26, weight: .bold))
                Text(note).foregroundStyle(Theme.dim)
            }
        }
    }

    private var smartPage: some View {
        let bytes = cleaner.sum(cleaner.selected(in: nil))
        return VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(bytes > 0 ? "Ready to clean" : "Nothing selected").font(.system(size: 28, weight: .bold))
                Text(bytes > 0 ? "Old files you can safely remove are selected for you." : "Open a category to choose more.").foregroundStyle(Theme.dim)
            }
            .padding(.top, 44)
            Spacer(minLength: 16)
            Ring(parts: Area.allCases.map { a in
                (Double(cleaner.sum(cleaner.rows(in: a).filter(\.on))) / Double(max(bytes, 1)), a.color)
            }) { SizeLabel(bytes: bytes, note: "selected") }
            Spacer(minLength: 16)
            HStack(spacing: 10) {
                ForEach(Area.allCases) { a in
                    AreaCard(area: a, rows: cleaner.rows(in: a)) { area = a }
                }
            }
            HStack(spacing: 14) {
                Button("Scan again") { Task { await cleaner.scan() } }.buttonStyle(SoftButton())
                Button("Clean \(gb(bytes))") { confirm = true }
                    .buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(bytes == 0)
            }
            .padding(.vertical, 24)
        }
        .padding(.horizontal, 28)
    }

    private var donePage: some View {
        VStack(spacing: 30) {
            Ring(parts: [(1, Area.android.color)]) { SizeLabel(bytes: cleaner.outcome.freed, note: "cleaned") }
            VStack(spacing: 8) {
                Text(cleaner.outcome.left.isEmpty ? "All done" : "Mostly done").font(.system(size: 28, weight: .bold))
                Text("You now have \(gb(cleaner.free)) free.").foregroundStyle(Theme.dim)
                if !cleaner.outcome.left.isEmpty {
                    Text("Not fully removed: \(cleaner.outcome.left.joined(separator: ", ")). Close apps that use these files and try again.")
                        .foregroundStyle(Area.simulators.color).multilineTextAlignment(.center).frame(maxWidth: 440)
                }
            }
            HStack(spacing: 14) {
                Button("Scan again") { area = nil; Task { await cleaner.scan() } }.buttonStyle(SoftButton())
                Button("Done") { go(nil) }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - One category

struct AreaPage: View {
    let area: Area
    @ObservedObject var cleaner: Cleaner
    let clean: () -> Void

    var body: some View {
        let picked = cleaner.sum(cleaner.selected(in: area))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                IconTile(icon: area.icon, color: area.color, side: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(area.rawValue).font(.system(size: 28, weight: .bold))
                    Text(area.about).foregroundStyle(Theme.dim)
                }
            }
            .padding(.top, 44).padding(.bottom, 22)

            if cleaner.rows(in: area).isEmpty {
                Text("Nothing to clean here.").font(.title3).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach($cleaner.rows) { $row in
                            if row.area == area { RowCard(row: $row) }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }

            HStack {
                Text("Cleans only what you select in \(area.rawValue).").font(.callout).foregroundStyle(Theme.dim)
                Spacer()
                Button(picked > 0 ? "Clean \(gb(picked))" : "Nothing selected", action: clean)
                    .buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(picked == 0)
            }
            .padding(.vertical, 20)
        }
        .padding(.horizontal, 28)
    }
}

struct RowCard: View {
    @Binding var row: Row
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button { row.on.toggle() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: row.on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 21)).foregroundStyle(row.on ? row.area.color : .white.opacity(0.4))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(row.title).font(.body.weight(.semibold)).lineLimit(1)
                                CareTag(care: row.care)
                            }
                            Text(row.note).font(.callout).foregroundStyle(Theme.dim)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Text(gb(row.bytes)).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(row.on ? .isSelected : [])

                Button { open.toggle() } label: {
                    Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 180 : 0))
                        .font(.callout.weight(.semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.dim)
                .opacity(row.paths.isEmpty ? 0 : 1).disabled(row.paths.isEmpty)
                .help("Show the files").accessibilityLabel(open ? "Hide files" : "Show files")
            }
            if open { files }
        }
        .padding(14)
        .card(strong: row.on)
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(row.paths.prefix(60), id: \.self) { path in
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                    Label(path.replacingOccurrences(of: home, with: "~"), systemImage: "folder")
                        .font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.dim).help("Show in Finder")
            }
            if row.paths.count > 60 {
                Text("and \(row.paths.count - 60) more").font(.caption).foregroundStyle(Theme.dim)
            }
        }
        .padding(.top, 12).padding(.leading, 36)
    }
}

// MARK: - Pieces

enum Theme {
    static let pink = Color(red: 1.00, green: 0.42, blue: 0.74)
    static let dim = Color.white.opacity(0.68)
}

struct Backdrop: View {
    let tint: Color
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.24, green: 0.13, blue: 0.43), Color(red: 0.09, green: 0.07, blue: 0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [tint.opacity(0.30), .clear], center: .init(x: 0.62, y: 0.35), startRadius: 0, endRadius: 520)
        }
    }
}

// A ring filled with colored parts. The parts add up to 1 at most.
struct Ring<Content: View>: View {
    let parts: [(share: Double, color: Color)]
    @ViewBuilder let content: Content

    var body: some View {
        let shown = parts.filter { $0.share > 0.001 }
        let gap = shown.count > 1 ? 0.006 : 0
        ZStack {
            Circle().fill(.white.opacity(0.05)).padding(24)
            Circle().stroke(.white.opacity(0.10), lineWidth: 16)
            ForEach(shown.indices, id: \.self) { i in
                let start = shown[..<i].reduce(0) { $0 + $1.share }
                Circle()
                    .trim(from: start + gap / 2, to: max(start + shown[i].share - gap / 2, start + gap / 2 + 0.002))
                    .stroke(shown[i].color, style: StrokeStyle(lineWidth: 16, lineCap: shown.count > 1 ? .butt : .round))
                    .rotationEffect(.degrees(-90))
            }
            content
        }
        .frame(width: 232, height: 232)
    }
}

struct SizeLabel: View {
    let bytes: Int64
    let note: String
    var body: some View {
        let words = gb(bytes).split(whereSeparator: \.isWhitespace)
        VStack(spacing: 0) {
            Text(bytes == 0 ? "0" : String(words.first ?? "")).font(.system(size: 50, weight: .bold, design: .rounded)).monospacedDigit()
            Text("\(bytes == 0 ? "GB" : String(words.last ?? "")) \(note)").foregroundStyle(Theme.dim)
        }
        .accessibilityElement(children: .combine)
    }
}

struct IconTile: View {
    let icon: String
    let color: Color
    let side: CGFloat
    var body: some View {
        Image(systemName: icon).font(.system(size: side * 0.46, weight: .semibold))
            .foregroundStyle(Color(red: 0.12, green: 0.07, blue: 0.26))
            .frame(width: side, height: side)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: side * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct SidebarItem: View {
    let title: String, icon: String, color: Color, size: String?, on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(icon: icon, color: color, side: 26)
                Text(title).fontWeight(on ? .semibold : .regular)
                Spacer(minLength: 4)
                if let size { Text(size).font(.caption).monospacedDigit().foregroundStyle(Theme.dim) }
            }
            .padding(.horizontal, 8).frame(height: 38)
            .background(.white.opacity(on ? 0.16 : hover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AreaCard: View {
    let area: Area
    let rows: [Row]
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let picked = rows.filter(\.on).reduce(0) { $0 + $1.bytes }
        let all = rows.reduce(0) { $0 + $1.bytes }
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                IconTile(icon: area.icon, color: area.color, side: 30)
                Text(area.rawValue).font(.callout.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(picked > 0 ? gb(picked) : "None").font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
                    Text(all > 0 ? "of \(gb(all)) found" : "nothing found").font(.caption).foregroundStyle(Theme.dim)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .card(strong: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .help("Review \(area.rawValue)")
    }
}

struct CareTag: View {
    let care: Care
    var body: some View {
        let (text, color): (String, Color) = switch care {
        case .safe: ("Safe", Area.android.color)
        case .review: ("Your choice", Area.xcode.color)
        case .erases: ("Erases data", Area.simulators.color)
        }
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
    }
}

struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.title3.weight(.semibold)).monospacedDigit()
            .foregroundStyle(Color(red: 0.16, green: 0.05, blue: 0.24))
            .padding(.horizontal, 28).frame(height: 46)
            .background(LinearGradient(colors: [Color(red: 1, green: 0.66, blue: 0.84), Theme.pink], startPoint: .top, endPoint: .bottom), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium))
            .padding(.horizontal, 20).frame(height: 46)
            .background(.white.opacity(configuration.isPressed ? 0.22 : 0.12), in: Capsule())
    }
}

extension View {
    func card(strong: Bool = false) -> some View {
        background(.white.opacity(strong ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
