import SwiftUI

enum Theme {
    static let pink = Color(red: 1.00, green: 0.42, blue: 0.74)
    static let night = Color(red: 0.10, green: 0.07, blue: 0.21)
    static let dim = Color.white.opacity(0.62)
    static let move = Animation.spring(duration: 0.5, bounce: 0.16)
    static let quick = Animation.spring(duration: 0.28, bounce: 0.2)
}

struct ContentView: View {
    @StateObject private var cleaner: Cleaner
    @State private var confirm = false
    @State private var burst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor init(cleaner: @autoclosure @escaping @MainActor () -> Cleaner = Cleaner()) {
        _cleaner = StateObject(wrappedValue: cleaner())
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(cleaner: cleaner)
            GeometryReader { stage(in: $0.size) }
        }
        .background(backdrop)
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 600)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .animation(Theme.move, value: cleaner.area)
        .animation(Theme.move, value: cleaner.phase)
        .animation(Theme.move, value: cleaner.progress)
        .animation(Theme.move, value: cleaner.selected(in: nil).sum)
        .transaction { if reduceMotion { $0.animation = nil } }
        .task { if cleaner.phase == .idle { await cleaner.scan() } }
        .onChange(of: cleaner.phase) { _, phase in if phase == .done { celebrate() } }
        .confirmationDialog("Delete \(gb(cleaner.selected(in: cleaner.area).sum))?", isPresented: $confirm) {
            Button("Delete", role: .destructive) { Task { await cleaner.clean() } }
        } message: {
            let lost = cleaner.selected(in: cleaner.area).filter(\.erases).map(\.title)
            Text(lost.isEmpty ? "You can't undo this." : "You will lose the data in \(lost.joined(separator: ", ")).")
        }
    }

    // The glow takes the color of the open category.
    private var backdrop: some View {
        ZStack {
            Theme.night
            RadialGradient(colors: [(cleaner.area?.color ?? Theme.pink).opacity(0.26), .clear],
                           center: .init(x: 0.6, y: 0.4), startRadius: 0, endRadius: 560)
        }
    }

    private func celebrate() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        guard !reduceMotion, cleaner.freed > 0 else { return }
        burst = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            burst = false
        }
    }

    // MARK: Stage

    private func stage(in space: CGSize) -> some View {
        let big = cleaner.area == nil
        let side = big ? min(space.height * 0.46, 320) : 52
        let center = big ? CGPoint(x: space.width / 2, y: space.height * 0.41) : CGPoint(x: 58, y: 70)
        return ZStack {
            if let area = cleaner.area {
                AreaPage(area: area, cleaner: cleaner) { confirm = true }
                    .id(area)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.05))))
            } else {
                below.position(x: center.x, y: center.y + side / 2 + 86)
                    .transition(.opacity.combined(with: .offset(y: 24)))
            }
            ring(side: side, big: big).position(center)
        }
        .overlay(alignment: .topTrailing) {
            if big, cleaner.phase == .ready {
                Button { Task { await cleaner.scan() } } label: {
                    Image(systemName: "arrow.clockwise").font(.title3.weight(.semibold)).frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(Press()).foregroundStyle(Theme.dim).keyboardShortcut("r")
                .help("Scan again").accessibilityLabel("Scan again")
                .padding(14).transition(.opacity)
            }
        }
    }

    private func ring(side: CGFloat, big: Bool) -> some View {
        let picked = cleaner.selected(in: cleaner.area).sum
        let dust = Area.allCases.filter { a in cleaner.batch.contains { $0.area == a } }.map(\.color)
        return ZStack {
            if cleaner.phase == .cleaning, !reduceMotion, !dust.isEmpty { Dust(colors: dust, burst: false, side: side).transition(.opacity) }
            if burst, !dust.isEmpty { Dust(colors: dust + [.white], burst: true, side: side) }
            Ring(shares: shares, extent: extent(picked), closed: cleaner.phase == .done,
                 sweeping: cleaner.phase == .scanning, side: side)
            Group {
                if cleaner.phase == .ready, big, picked == 0 {
                    Image(systemName: "checkmark").font(.system(size: 92, weight: .bold)).transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    BigNumber(bytes: number(picked), note: cleaner.phase == .done ? " cleaned" : "").transition(.opacity)
                }
            }
            .scaleEffect(side / 320).opacity(big ? 1 : 0)
            if let area = cleaner.area {
                Image(systemName: area.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(area.color)
                    .transition(.opacity.combined(with: .scale(scale: 0.4)))
            }
        }
        // The dust is larger than the ring and must not push anything away.
        .frame(width: side, height: side)
    }

    private var shares: [Area: Double] {
        let rows = cleaner.phase == .cleaning || cleaner.phase == .done ? cleaner.batch : cleaner.selected(in: cleaner.area)
        return rows.reduce(into: [:]) { $0[$1.area, default: 0] += Double($1.bytes) }
    }

    private func extent(_ picked: Int64) -> Double {
        switch cleaner.phase {
        case .idle, .done: return 0
        case .cleaning: return 1 - cleaner.progress
        case .scanning where cleaner.area == nil: return cleaner.progress
        case .scanning, .ready:
            guard let area = cleaner.area else { return picked > 0 ? 1 : 0 }
            return Double(picked) / Double(max(cleaner.rows(in: area).sum, 1))
        }
    }

    private func number(_ picked: Int64) -> Int64 {
        switch cleaner.phase {
        case .cleaning: Int64(Double(cleaner.batch.sum) * (1 - cleaner.progress))
        case .done: cleaner.freed
        default: picked
        }
    }

    // MARK: Under the ring

    private var below: some View {
        VStack(spacing: 22) {
            switch cleaner.phase {
            case .idle, .scanning:
                Text("Scanning").font(.title3).foregroundStyle(Theme.dim)
            case .ready:
                let picked = cleaner.selected(in: nil)
                if picked.isEmpty {
                    Text(cleaner.rows.contains(where: \.suggested) ? "Nothing selected" : "All clean").font(.title3).foregroundStyle(Theme.dim)
                } else {
                    Button("Clean") { confirm = true }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                        .transition(.scale(scale: 0.4).combined(with: .opacity).combined(with: .offset(y: -70)))
                    parts(picked)
                }
            case .cleaning:
                Text(cleaner.current).font(.title3).foregroundStyle(Theme.dim).lineLimit(1)
                    .id(cleaner.current).transition(.opacity)
            case .done:
                VStack(spacing: 6) {
                    Text("\(gb(cleaner.free)) free").font(.title2.weight(.semibold))
                    if !cleaner.left.isEmpty {
                        Text("Still in use: \(cleaner.left.joined(separator: ", "))").foregroundStyle(Area.simulators.color)
                    }
                }
                Button("Done") { cleaner.go(nil) }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 560, height: 120, alignment: .top)
    }

    private func parts(_ picked: [Row]) -> some View {
        HStack(spacing: 22) {
            ForEach(Area.allCases) { area in
                let bytes = picked.filter { $0.area == area }.sum
                if bytes > 0 {
                    Button { cleaner.go(area) } label: {
                        HStack(spacing: 7) {
                            Circle().fill(area.color).frame(width: 8, height: 8)
                            Text(area.rawValue)
                            Text(gb(bytes)).foregroundStyle(Theme.dim).monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                }
            }
        }
        .fixedSize()
    }
}

struct BigNumber: View {
    let bytes: Int64
    let note: String
    var body: some View {
        let words = gb(bytes).split(separator: " ")
        VStack(spacing: -4) {
            Text(words[0]).font(.system(size: 88, weight: .bold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(value: Double(bytes)))
            Text(words[1] + note).font(.system(size: 24, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var cleaner: Cleaner
    @State private var daily = Auto.isOn
    @Namespace private var space

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            item(nil, "Smart Clean", "sparkles", Theme.pink).padding(.bottom, 12)
            ForEach(Area.allCases) { item($0, $0.rawValue, $0.icon, $0.color) }
            Spacer()
            dailySwitch.padding(.bottom, 18)
            disk
        }
        .padding(.horizontal, 12).padding(.top, 50).padding(.bottom, 20)
        .frame(width: 212)
        .background(.black.opacity(0.2))
    }

    private func item(_ area: Area?, _ title: String, _ icon: String, _ color: Color) -> some View {
        let bytes = area.map { cleaner.rows(in: $0).sum } ?? 0
        let on = cleaner.area == area
        return Button { cleaner.go(area) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(color).frame(width: 22)
                Text(title).fontWeight(on ? .semibold : .regular)
                Spacer(minLength: 4)
                if bytes > 0 {
                    Text(gb(bytes)).font(.callout).monospacedDigit().foregroundStyle(Theme.dim)
                        .contentTransition(.numericText(value: Double(bytes))).transition(.opacity)
                }
            }
            .padding(.horizontal, 8).frame(height: 36)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.13))
                        .matchedGeometryEffect(id: "selection", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var dailySwitch: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: $daily.animation(Theme.quick)) {
                Text("Daily clean").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).tint(Theme.pink)
            if daily {
                Text("Old files, at 13:00").font(.caption).foregroundStyle(Theme.dim)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .padding(.horizontal, 8)
        .help("Removes old files every day at 13:00")
        .onChange(of: daily) { _, on in
            guard Auto.isOn != on else { return }
            Task {
                await offMain { Auto.set(on) }
                daily = Auto.isOn
            }
        }
    }

    // The pink end is what you selected.
    private var disk: some View {
        let total = Double(max(cleaner.total, 1))
        let used = Double(max(cleaner.total - cleaner.free, 0)) / total
        let picked = cleaner.phase == .ready ? Double(cleaner.selected(in: cleaner.area).sum) / total : 0
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(gb(cleaner.free)) free").monospacedDigit().contentTransition(.numericText(value: Double(cleaner.free)))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(Theme.pink).frame(width: g.size.width * used)
                    Capsule().fill(.white.opacity(0.8)).frame(width: g.size.width * max(used - picked, 0))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One category

struct AreaPage: View {
    let area: Area
    @ObservedObject var cleaner: Cleaner
    let clean: () -> Void

    var body: some View {
        let rows = cleaner.rows(in: area)
        let safe = rows.filter(\.suggested), other = rows.filter { !$0.suggested }
        let picked = cleaner.selected(in: area).sum
        VStack(alignment: .leading, spacing: 0) {
            Text(area.rawValue).font(.system(size: 28, weight: .bold))
                .padding(.leading, 68).frame(height: 52).padding(.top, 44).padding(.bottom, 14)
            if rows.isEmpty {
                Text(cleaner.phase == .scanning ? "Scanning" : "Nothing to clean").font(.title3).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        group("Safe", safe, from: 0)
                        group("Your choice", other, from: safe.count)
                    }
                    .padding(.bottom, 90)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(.horizontal, 32)
        .overlay(alignment: .bottomTrailing) {
            if picked > 0, cleaner.phase == .ready {
                Button(action: clean) {
                    Text("Clean \(gb(picked))").contentTransition(.numericText(value: Double(picked)))
                }
                .buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                .padding(28)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ rows: [Row], from first: Int) -> some View {
        if !rows.isEmpty {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(Theme.dim)
                .padding(.top, first == 0 ? 4 : 20).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if let index = cleaner.rows.firstIndex(where: { $0.id == row.id }) {
                    RowView(row: row) { cleaner.rows[index].on.toggle() }
                        .modifier(Arrive(index: first + i))
                }
            }
        }
    }
}

// Rows come from the sidebar, one after another.
struct Arrive: ViewModifier {
    let index: Int
    @State private var here = false
    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0).offset(x: here ? 0 : -36)
            .onAppear { withAnimation(Theme.move.delay(0.06 + Double(min(index, 10)) * 0.03)) { here = true } }
    }
}

struct RowView: View {
    let row: Row
    let toggle: () -> Void
    @State private var open = false
    @State private var hover = false

    var body: some View {
        // Say what happens at the moment it matters: when a risky row is selected.
        let explain = open || (row.on && !row.suggested)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    withAnimation(Theme.quick, toggle)
                } label: {
                    HStack(spacing: 14) {
                        Check(on: row.on, color: row.area.color)
                        Text(row.title).lineLimit(1)
                        if row.erases { Text("Erases data").font(.callout).foregroundStyle(Area.simulators.color).fixedSize() }
                        Spacer(minLength: 12)
                        Text(gb(row.bytes)).fontWeight(.semibold).monospacedDigit()
                    }
                    .frame(height: 42).contentShape(Rectangle())
                }
                .buttonStyle(Press()).accessibilityAddTraits(row.on ? .isSelected : [])
                Button { withAnimation(Theme.move) { open.toggle() } } label: {
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                        .rotationEffect(.degrees(open ? 180 : 0)).frame(width: 30, height: 42).contentShape(Rectangle())
                }
                .buttonStyle(Press()).foregroundStyle(Theme.dim).opacity(hover || open ? 1 : 0.35)
                .accessibilityLabel(open ? "Hide details" : "Show details")
            }
            if explain {
                Text(row.note).font(.callout).foregroundStyle(Theme.dim).padding(.leading, 34).padding(.bottom, 10)
                    .transition(.opacity.combined(with: .offset(y: -10)))
            }
            if open, !row.paths.isEmpty { files.transition(.opacity.combined(with: .offset(y: -14))) }
        }
        .font(.system(size: 15))
        .padding(.leading, 10)
        .background(.white.opacity(hover ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, -10)
        .clipped()
        .onHover { over in withAnimation(.easeOut(duration: 0.12)) { hover = over } }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(row.paths.prefix(40), id: \.self) { path in
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                    Text(path.replacingOccurrences(of: home, with: "~")).font(.callout).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(Press()).help("Show in Finder")
            }
            if row.paths.count > 40 { Text("\(row.paths.count - 40) more").font(.callout) }
        }
        .foregroundStyle(Theme.dim).padding(.leading, 34).padding(.bottom, 14)
    }
}

// MARK: - Controls

// The tick draws itself.
struct Check: View {
    let on: Bool
    let color: Color
    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(on ? 0 : 0.4), lineWidth: 1.5)
            Circle().fill(color).scaleEffect(on ? 1 : 0.2).opacity(on ? 1 : 0)
            Path { p in
                p.move(to: CGPoint(x: 5.5, y: 10.5))
                p.addLine(to: CGPoint(x: 8.8, y: 13.6))
                p.addLine(to: CGPoint(x: 14.5, y: 6.8))
            }
            .trim(from: 0, to: on ? 1 : 0)
            .stroke(Theme.night, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 20, height: 20)
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).opacity(configuration.isPressed ? 0.7 : 1)
            .animation(Theme.quick, value: configuration.isPressed)
    }
}

struct MainButton: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.night)
            .padding(.horizontal, 34).frame(height: 46)
            .background(Theme.pink, in: Capsule())
            .brightness(hover ? 0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.94 : hover ? 1.03 : 1)
            .animation(Theme.quick, value: configuration.isPressed)
            .animation(Theme.quick, value: hover)
            .onHover { hover = $0 }
    }
}
