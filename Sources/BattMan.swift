import SwiftUI
import AppKit
import IOKit
import IOKit.ps
import UserNotifications
import SQLite3
import notify

struct BatterySnapshot {
    var level: Int = 0
    var charging = false
    var connected = false
    var cycles: Int?
    var health: Int?
    var temperature: Double?
    var watts: Double?
    var systemWatts: Double?
    var adapterWatts: Double?
    var adapterInput: Double?
    var remainingCapacity: Double?
    var fullCapacity: Double?
    var designCapacity: Double?
    var designCycles: Int?
    var current: Double?
    var voltage: Double?
    var minutes: Int?
    var drawMinutes: Int?
    var averageDischarge: Double?
    var available = false
    var updatedAt: Date?
    var signedBatteryWatts: Double? {
        guard available, let current, let watts, current.isFinite, watts.isFinite else { return nil }
        return current < -50 ? -watts : current > 50 ? watts : 0
    }
}

struct HistorySample: Codable {
    let date: Date
    let level: Int
    let connected: Bool?
    let batteryWatts: Double?
    let systemWatts: Double?
    var adapterWatts: Double? = nil
    let source: String?
    let state: String?
    init(snapshot: BatterySnapshot, date: Date) {
        self.date = date
        level = snapshot.level
        connected = snapshot.connected
        if let current = snapshot.current, let power = snapshot.watts { batteryWatts = current < -50 ? -power : current > 50 ? power : 0 }
        else { batteryWatts = nil }
        systemWatts = snapshot.systemWatts
        adapterWatts = snapshot.connected ? snapshot.adapterInput : 0
        source = "BattMan"
        state = nil
    }
    init(date: Date, level: Int, connected: Bool?, batteryWatts: Double?, systemWatts: Double?, source: String, state: String?) {
        self.date = date; self.level = level; self.connected = connected
        self.batteryWatts = batteryWatts; self.systemWatts = systemWatts
        self.source = source; self.state = state
    }
}

enum PowerStyle {
    static let all = ["Sources", "Streams", "Balance", "Meters", "Trend"]
    static func migrate(_ old: String?) -> String {
        switch old {
        case "Balance", "Pulse": return "Balance"
        case "Meters", "Ribbons": return "Meters"
        case "Trend", "Flow": return "Trend"
        case "Streams": return "Streams"
        default: return "Sources"
        }
    }
    static func question(_ style: String) -> String {
        switch style {
        case "Streams": return "How is the power shared out?"
        case "Balance": return "Is the battery gaining or supplying power?"
        case "Meters": return "How large are the three measured readings?"
        case "Trend": return "When did power use rise or fall?"
        default: return "Where is the power going?"
        }
    }
}

struct PowerReading {
    let date: Date
    let adapter: Double?
    let battery: Double?
    let system: Double?
    init(date: Date, adapter: Double?, battery: Double?, system: Double?) {
        self.date = date
        self.adapter = adapter.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.battery = battery.flatMap { $0.isFinite ? $0 : nil }
        self.system = system.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
    init(snapshot: BatterySnapshot, date: Date) {
        self.init(date: date, adapter: snapshot.available ? (snapshot.connected ? snapshot.adapterInput : 0) : nil, battery: snapshot.signedBatteryWatts, system: snapshot.available ? snapshot.systemWatts : nil)
    }
    init(history: HistorySample) {
        self.init(date: history.date, adapter: history.adapterWatts, battery: history.batteryWatts, system: history.systemWatts)
    }
    static let exampleDate = Date(timeIntervalSince1970: 1793880000)
    // Deliberately illustrative fixtures, used only by previews and tests.
    static func examples(ending date: Date) -> [PowerReading] {
        (0...60).map { index in
            let workload = index < 15 ? 12.0 : index < 28 ? 32.0 : index < 37 ? 18.0 : 25.0
            let power = workload + Double([0, 2, 1, -1, 0, 3][index % 6])
            return PowerReading(date: date.addingTimeInterval(Double(index - 60) * 5), adapter: 20, battery: 20 - power, system: power)
        }
    }
}

struct PowerPoint {
    let date: Date
    let value: Double
}
enum PowerPlot {
    static func segments(_ samples: [PowerReading], key: KeyPath<PowerReading, Double?>, gap: TimeInterval) -> [[PowerPoint]] {
        var segments: [[PowerPoint]] = [], current: [PowerPoint] = []
        for sample in samples {
            guard let value = sample[keyPath: key], value.isFinite else {
                if !current.isEmpty { segments.append(current); current = [] }
                continue
            }
            if let last = current.last, sample.date.timeIntervalSince(last.date) > gap || sample.date < last.date {
                segments.append(current); current = []
            }
            current.append(PowerPoint(date: sample.date, value: value))
        }
        if !current.isEmpty { segments.append(current) }
        return segments
    }
    // Keep first/last and extrema within each bucket: do not erase consumption spikes.
    static func simplified(_ points: [PowerPoint], buckets: Int = 160) -> [PowerPoint] {
        guard points.count > buckets * 4 else { return points }
        let step = Int(ceil(Double(points.count) / Double(buckets)))
        var result: [PowerPoint] = []
        for start in stride(from: 0, to: points.count, by: step) {
            let end = min(points.count, start + step)
            let range = start..<end
            let minimum = range.min { points[$0].value < points[$1].value }!
            let maximum = range.max { points[$0].value < points[$1].value }!
            for index in Set([start, minimum, maximum, end - 1]).sorted() { result.append(points[index]) }
        }
        return result
    }
}

struct BatteryBalance: View {
    let battery: BatterySnapshot
    let animate: Bool
    @Environment(\.battTheme) private var theme
    var watts: Double? { battery.signedBatteryWatts }
    var limit: Double { max(20, ceil(abs(watts ?? 0) / 20) * 20) }
    var color: Color { (watts ?? 0) < 0 ? theme.warning : theme.accent }
    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(watts.map { String(format: "%+.1f", $0) } ?? "—").font(.system(size: 29, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(color)
                Text("W").font(.system(size: 12)).foregroundStyle(theme.muted)
                Spacer()
                Text(watts == nil ? "Unknown" : watts! < 0 ? "Supplying your Mac" : watts! > 0 ? "Storing charge" : "Battery at rest").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.ink)
            }
            GeometryReader { geo in
                let half = geo.size.width / 2
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.muted.opacity(0.12)).frame(height: 12)
                    RoundedRectangle(cornerRadius: 3).fill(color.gradient)
                        .frame(width: max(0, half * CGFloat(abs(watts ?? 0) / limit)), height: 12)
                        .offset(x: (watts ?? 0) < 0 ? half - half * CGFloat(abs(watts ?? 0) / limit) : half)
                    PowerMotionCanvas(moving: animate && abs(watts ?? 0) > 0.1) { context, size, time in
                        guard animate, let watts, abs(watts) > 0.1 else { return }
                        let length = half * CGFloat(abs(watts) / limit)
                        let direction: CGFloat = watts < 0 ? -1 : 1
                        let phase = time.truncatingRemainder(dividingBy: 1.6) / 1.6
                        context.clip(to: Path(roundedRect: CGRect(x: direction < 0 ? half - length : half, y: size.height / 2 - 6, width: length, height: 12), cornerRadius: 3))
                        for index in 0..<5 {
                            let progress = (Double(index) / 5 + phase).truncatingRemainder(dividingBy: 1)
                            let x = half + direction * length * progress
                            let fade = min(1, progress * 8, (1 - progress) * 8)
                            var arrow = Path()
                            arrow.move(to: CGPoint(x: x - direction * 4, y: size.height / 2 - 3))
                            arrow.addLine(to: CGPoint(x: x, y: size.height / 2))
                            arrow.addLine(to: CGPoint(x: x - direction * 4, y: size.height / 2 + 3))
                            context.stroke(arrow, with: .color(theme.background.opacity(0.8 * fade)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                    }.allowsHitTesting(false)
                    Rectangle().fill(theme.muted).frame(width: 1, height: 24).offset(x: half)
                }.frame(height: geo.size.height)
                    .animation(animate ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.45) : nil, value: watts)
            }.frame(height: 26)
            HStack {
                Text("−\(Int(limit)) W · Out")
                Spacer(); Text("0"); Spacer()
                Text("In · +\(Int(limit)) W")
            }.font(.system(size: 10)).monospacedDigit().foregroundStyle(theme.muted)
            Text("Arrows show direction · bar length shows watts").font(.system(size: 9)).foregroundStyle(theme.muted)
        }.accessibilityElement(children: .combine)
    }
}

struct PowerMeters: View {
    let battery: BatterySnapshot
    let animate: Bool
    @Environment(\.battTheme) private var theme
    var limit: Double { max(20, ceil(max(battery.adapterInput ?? 0, battery.watts ?? 0, battery.systemWatts ?? 0) / 20) * 20) }
    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Measured power").font(.system(size: 10, weight: .medium))
                Spacer(); Text("Shared scale · 0–\(Int(limit)) W").font(.system(size: 9))
            }.foregroundStyle(theme.muted)
            HStack(alignment: .bottom, spacing: 25) {
                meter("Adapter", battery.available && battery.connected ? battery.adapterInput : nil, theme.muted)
                meter((battery.signedBatteryWatts ?? 0) < 0 ? "Battery out" : (battery.signedBatteryWatts ?? 0) > 0 ? "Battery in" : "Battery", battery.available ? battery.watts : nil, (battery.signedBatteryWatts ?? 0) < 0 ? theme.warning : theme.accent)
                meter("Mac", battery.available ? battery.systemWatts : nil, theme.system)
            }.padding(.horizontal, 6)
        }.accessibilityElement(children: .combine)
    }
    func meter(_ title: String, _ value: Double?, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Text(value.map { String(format: "%.1f W", $0) } ?? "—").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(theme.ink)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5).fill(theme.muted.opacity(0.10))
                RoundedRectangle(cornerRadius: 5).fill(color.gradient).frame(height: 76 * CGFloat(max(0, min(1, (value ?? 0) / limit))))
                PowerMotionCanvas(moving: animate && (value ?? 0) > 0.1) { context, size, time in
                    guard animate, (value ?? 0) > 0.1 else { return }
                    let fillHeight = size.height * CGFloat(max(0, min(1, (value ?? 0) / limit)))
                    context.clip(to: Path(roundedRect: CGRect(x: 0, y: size.height - fillHeight, width: size.width, height: fillHeight), cornerRadius: 5))
                    let offset = title == "Mac" ? 0.35 : title == "Adapter" ? 0 : 0.18
                    let phase = (time / 2.4 + offset).truncatingRemainder(dividingBy: 1)
                    let progress = title == "Battery out" ? 1 - phase : phase
                    let y = size.height + 12 - (fillHeight + 24) * progress
                    let band = Path(CGRect(x: 0, y: y - 12, width: size.width, height: 24))
                    context.fill(band, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.6), .clear]), startPoint: CGPoint(x: 0, y: y - 12), endPoint: CGPoint(x: 0, y: y + 12)))
                }.allowsHitTesting(false)
                VStack { ForEach(0..<3) { _ in Rectangle().fill(theme.surface.opacity(0.8)).frame(height: 1); Spacer(minLength: 0) } }.padding(.top, 19)
            }.frame(height: 76).animation(animate ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.45) : nil, value: value).animation(animate ? .easeOut(duration: 0.45) : nil, value: limit)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(theme.muted)
        }.frame(maxWidth: .infinity)
            .help("Height shows measured watts. Moving light indicates active power flow; it does not change the reading.")
    }
}

final class PowerHover: ObservableObject { @Published var date: Date? }

struct PowerTrend: View {
    let samples: [PowerReading]
    let window: TimeInterval
    let now: Date
    let maxGap: TimeInterval
    var animate = false
    @Environment(\.powerPreviewTime) private var previewTime
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.powerReduceMotion) private var previewReduceMotion
    @Environment(\.battTheme) private var theme
    @StateObject private var hover = PowerHover()
    var running: Bool { animate && !systemReduceMotion && !previewReduceMotion && !samples.isEmpty }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running || previewTime != nil)) { timeline in
            chart(at: running ? (previewTime.map { now.addingTimeInterval($0) } ?? timeline.date) : now)
        }
    }
    @ViewBuilder func chart(at end: Date) -> some View {
        let readings = samples.filter { $0.date >= end.addingTimeInterval(-window) && $0.date <= end }
        let values = readings.flatMap { [$0.adapter, $0.battery, $0.system].compactMap { $0 } }
        let upper = max(20, ceil((values.max() ?? 0) / 20) * 20)
        let lower = min(0, floor((values.min() ?? 0) / 20) * 20)
        let selected = hover.date.flatMap { date in readings.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        VStack(spacing: 6) {
            HStack {
                Text(selected.map { $0.date.formatted(date: .omitted, time: .shortened) } ?? (window == 60 ? "Last 60 seconds" : window == 300 ? "Last 5 minutes" : "Measured power"))
                Spacer()
                if let power = selected?.system { Text(String(format: "Mac %.1f W", power)) }
                else { Text(readings.compactMap(\.system).max().map { String(format: "Mac peak %.1f W", $0) } ?? "Waiting for readings") }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(theme.muted).monospacedDigit()
            GeometryReader { geo in
                Canvas { context, size in
                    let left: CGFloat = 31, width = max(1, size.width - 37), height = max(1, size.height - 10)
                    func x(_ date: Date) -> CGFloat { left + width * CGFloat(1 + date.timeIntervalSince(end) / window) }
                    func y(_ value: Double) -> CGFloat { 5 + height * CGFloat((upper - value) / (upper - lower)) }
                    for value in Set([lower, 0, upper]).sorted() {
                        var line = Path(); line.move(to: CGPoint(x: left, y: y(value))); line.addLine(to: CGPoint(x: left + width, y: y(value)))
                        context.stroke(line, with: .color(theme.muted.opacity(value == 0 ? 0.45 : 0.15)), style: StrokeStyle(lineWidth: 0.7, dash: value == 0 ? [] : [2, 3]))
                        context.draw(Text("\(Int(value))").font(.system(size: 9)).foregroundColor(theme.muted), at: CGPoint(x: left - 6, y: y(value)), anchor: .trailing)
                    }
                    func series(_ key: KeyPath<PowerReading, Double?>, _ color: Color, _ dash: [CGFloat]) {
                        for segment in PowerPlot.segments(readings, key: key, gap: maxGap) {
                            let points = PowerPlot.simplified(segment)
                            var path = Path()
                            for (index, point) in points.enumerated() {
                                let position = CGPoint(x: x(point.date), y: y(point.value))
                                if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
                            }
                            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round, dash: dash))
                            if let last = points.last {
                                context.fill(Path(ellipseIn: CGRect(x: x(last.date) - 2.4, y: y(last.value) - 2.4, width: 4.8, height: 4.8)), with: .color(color))
                            }
                        }
                    }
                    series(\.adapter, theme.muted, [5, 3])
                    series(\.battery, theme.accent, [2, 3])
                    series(\.system, theme.system, [])
                    if let selected {
                        var cursor = Path(); cursor.move(to: CGPoint(x: x(selected.date), y: 0)); cursor.addLine(to: CGPoint(x: x(selected.date), y: size.height))
                        context.stroke(cursor, with: .color(theme.ink.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                }.onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hover.date = end.addingTimeInterval(-window * (1 - max(0, min(1, (point.x - 31) / max(1, geo.size.width - 37)))))
                    case .ended: hover.date = nil
                    }
                }
                if values.isEmpty {
                    Text("Collecting power readings…").font(.system(size: 11)).foregroundStyle(theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack {
                Text(window == 60 ? "60 sec ago" : window == 300 ? "5 min ago" : window == 86400 ? "24 hours ago" : "\(Int(window / 86400)) days ago")
                Spacer(); Text(running ? "Now" : "Latest")
            }.font(.system(size: 9)).foregroundStyle(theme.muted).padding(.leading, 31)
            HStack(spacing: 12) {
                legend("Mac", theme.system, [])
                legend("Adapter", theme.muted, [5, 3])
                legend("Battery +in / −out", theme.accent, [2, 3])
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("Power history in watts. \(readings.count) readings. Battery above zero means charging; below zero means discharging. Gaps mean missing readings. " + (readings.compactMap(\.system).max().map { String(format: "Maximum measured Mac power %.1f watts.", $0) } ?? "No system power readings."))
    }
    func legend(_ label: String, _ color: Color, _ dash: [CGFloat]) -> some View {
        HStack(spacing: 4) {
            Path { p in p.move(to: CGPoint(x: 0, y: 4)); p.addLine(to: CGPoint(x: 13, y: 4)) }.stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash)).frame(width: 13, height: 8)
            Text(label).font(.system(size: 9)).foregroundStyle(theme.muted)
        }
    }
}

enum EnergyMode: Int, CaseIterable, Identifiable {
    case low = 1, automatic = 0, high = 2
    static let order: [EnergyMode] = [.low, .automatic, .high]
    var id: Int { rawValue }
    var title: String { switch self { case .low: return "Low Power"; case .automatic: return "Automatic"; case .high: return "High Power" } }
    var icon: String { switch self { case .low: return "leaf"; case .automatic: return "gauge.with.dots.needle.50percent"; case .high: return "bolt" } }
}

/// What `pmset` reports about energy mode for the active power source.
struct EnergyModeState: Equatable {
    var mode: EnergyMode
    var supportsHigh: Bool
    var usesPowerModeKey: Bool
    var onBattery: Bool

    /// Parses `pmset -g` (active-source settings), `pmset -g cap` and `pmset -g ps` output.
    /// Newer macOS uses a single `powermode` key (0 automatic, 1 low, 2 high); older releases use `lowpowermode` (and `highpowermode`).
    static func parse(settings: String, capabilities: String, source: String) -> EnergyModeState? {
        func value(_ key: String) -> Int? {
            for line in settings.split(separator: "\n") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 2, parts[0] == Substring(key), let number = Int(parts[1]) { return number }
            }
            return nil
        }
        let caps = Set(capabilities.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        let onBattery = source.contains("'Battery Power'")
        let supportsHigh = caps.contains("highpowermode")
        if let raw = value("powermode") {
            guard let mode = EnergyMode(rawValue: raw) else { return nil }
            return EnergyModeState(mode: mode, supportsHigh: supportsHigh || mode == .high, usesPowerModeKey: true, onBattery: onBattery)
        }
        guard let low = value("lowpowermode") else { return nil }
        let high = value("highpowermode") ?? 0
        let mode: EnergyMode = low == 1 ? .low : high == 1 ? .high : .automatic
        return EnergyModeState(mode: mode, supportsHigh: supportsHigh || value("highpowermode") != nil, usesPowerModeKey: false, onBattery: onBattery)
    }

    /// pmset arguments that set `mode` for the active power source only, leaving the other source's choice alone (as System Settings does).
    func arguments(for mode: EnergyMode) -> [String] {
        let source = onBattery ? "-b" : "-c"
        if usesPowerModeKey { return [source, "powermode", "\(mode.rawValue)"] }
        var args = [source, "lowpowermode", mode == .low ? "1" : "0"]
        if supportsHigh { args += ["highpowermode", mode == .high ? "1" : "0"] }
        return args
    }
}

enum EnergyModeControl {
    static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    static func read() -> EnergyModeState? {
        let settings = run("/usr/bin/pmset", ["-g"])
        let caps = run("/usr/bin/pmset", ["-g", "cap"])
        let source = run("/usr/bin/pmset", ["-g", "ps"])
        guard settings.status == 0, caps.status == 0, source.status == 0 else { return nil }
        return EnergyModeState.parse(settings: settings.output, capabilities: caps.output, source: source.output)
    }
    static let helperPath = "/etc/sudoers.d/battman-energy-mode"
    static let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./")

    /// Every pmset command BattMan may ever run, for both power sources and both macOS key styles.
    static func allowedCommands() -> [String] {
        var commands: [String] = []
        for onBattery in [true, false] {
            for modern in [true, false] {
                for high in [true, false] {
                    let state = EnergyModeState(mode: .automatic, supportsHigh: high, usesPowerModeKey: modern, onBattery: onBattery)
                    for mode in EnergyMode.order where mode != .high || high {
                        let line = "/usr/bin/pmset " + state.arguments(for: mode).joined(separator: " ")
                        if !commands.contains(line) { commands.append(line) }
                    }
                }
            }
        }
        return commands
    }
    /// sudoers rule that lets only this user run exactly those pmset commands without a password. Nothing else gains root.
    static func helperRule(user: String) -> String? {
        guard !user.isEmpty, user.unicodeScalars.allSatisfy(safe.contains), !user.contains("/") else { return nil }
        return "# Installed by BattMan: switch energy mode without a password prompt.\n" +
            allowedCommands().map { "\(user) ALL=(root) NOPASSWD: \($0)" }.joined(separator: "\n") + "\n"
    }
    static func helperInstalled() -> Bool {
        run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-b", "powermode", "0"]).status == 0 ||
        run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-b", "lowpowermode", "0"]).status == 0
    }
    static func admin(_ command: String, prompt: String) -> String? {
        let script = "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"
        let result = run("/usr/bin/osascript", ["-e", script])
        if result.status == 0 { return nil }
        return result.output.contains("-128") ? "" : "macOS refused the change."
    }
    /// One administrator prompt installs the rule; it is checked with visudo before it is put in place.
    static func installHelper() -> String? {
        guard let rule = helperRule(user: NSUserName()) else { return "Unsupported user name." }
        let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("battman-energy-mode-\(UUID().uuidString)")
        guard temp.path.unicodeScalars.allSatisfy(safe.contains), (try? rule.write(to: temp, atomically: true, encoding: .utf8)) != nil else { return "Could not prepare the helper." }
        defer { try? FileManager.default.removeItem(at: temp) }
        return admin("/usr/sbin/visudo -cf '\(temp.path)' && /usr/bin/install -m 0440 -o root -g wheel '\(temp.path)' '\(helperPath)'", prompt: "BattMan wants to install its energy mode helper. You only need to do this once.")
    }
    static func removeHelper() -> String? {
        admin("/bin/rm -f '\(helperPath)'", prompt: "BattMan wants to remove its energy mode helper.")
    }
    /// Uses the helper when installed (no prompt); otherwise macOS asks for an administrator password.
    /// Returns nil on success, "" if the person cancelled, otherwise an error message.
    static func set(_ arguments: [String]) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard arguments.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return "Invalid energy mode request." }
        if run("/usr/bin/sudo", ["-n", "/usr/bin/pmset"] + arguments).status == 0 { return nil }
        let error = admin("/usr/bin/pmset " + arguments.joined(separator: " "), prompt: "BattMan wants to change the energy mode.")
        return error == "macOS refused the change." ? "Could not change energy mode." : error
    }
}

// MARK: - Thermal readings
//
// CPU and GPU temperatures are read from the AppleSMC IOKit user client. Apple does not document the
// SMC key names. The families used here were verified on an M4 Max (Mac16,5, macOS 26.7.3) with a
// CPU-only and a GPU-only load test (2026-12-01): Tp*/Te* keys followed CPU load and Tg* keys followed
// GPU load. Other chips can name their sensors differently; then the value shows "—" instead of a guess.
//
// Throttling uses only public API: ProcessInfo.thermalState (Foundation) and the notify(3) thermal
// pressure level declared in <libkern/OSThermalNotification.h> (macOS 10.10+). macOS does not expose a
// "CPU is throttled by N %" value to apps on Apple silicon; `pmset -g therm` reports no CPU power status.

struct ThermalSnapshot {
    var cpu: Double?
    var cpuHottest: Double?
    var cpuSensors = 0
    var gpu: Double?
    var gpuHottest: Double?
    var gpuSensors = 0
    var state: ProcessInfo.ThermalState = .nominal
    /// OSThermalPressureLevel on macOS: 0 nominal, 1 moderate, 2 heavy, 3 trapping, 4 sleeping.
    var pressure: Int?
    var available: Bool { cpu != nil || gpu != nil }

    var stateTitle: String {
        switch state {
        case .nominal: return "Normal"
        case .fair: return "Elevated"
        case .serious: return "Throttling likely"
        case .critical: return "Throttling"
        @unknown default: return "Unknown"
        }
    }
    /// Apple: serious = "System performance may also be impacted"; critical = "significantly impacting the performance".
    var mayThrottle: Bool { state == .serious || state == .critical }
    var stateDetail: String {
        switch state {
        case .nominal: return "No thermal limit. macOS reports normal thermal state."
        case .fair: return "Slightly elevated. Fans may become audible; performance is not expected to drop yet."
        case .serious: return "High. macOS may reduce performance to lower temperature."
        case .critical: return "Critical. macOS is reducing performance until the Mac cools down."
        @unknown default: return "macOS reported an unknown thermal state."
        }
    }
    var pressureName: String? {
        guard let pressure else { return nil }
        return ["Nominal", "Moderate", "Heavy", "Trapping", "Sleeping"].indices.contains(pressure) ? ["Nominal", "Moderate", "Heavy", "Trapping", "Sleeping"][pressure] : "Level \(pressure)"
    }

    /// Sensor families verified on M4 Max. Returns nil for keys that are not CPU/GPU die sensors.
    static func family(of key: String) -> String? {
        if key.hasPrefix("Tp") || key.hasPrefix("Te") { return "CPU" }
        if key.hasPrefix("Tg") { return "GPU" }
        return nil
    }
    /// Powered-down cores report values such as -4, 0 or 1.9 °C; ignore anything that is not a plausible die temperature.
    static func plausible(_ celsius: Double) -> Bool { celsius.isFinite && celsius >= 20 && celsius <= 125 }
    static func summarize(_ values: [Double]) -> (mean: Double?, hottest: Double?, count: Int) {
        let valid = values.filter(plausible)
        guard !valid.isEmpty else { return (nil, nil, 0) }
        return (valid.reduce(0, +) / Double(valid.count), valid.max(), valid.count)
    }
}

/// Read-only access to the AppleSMC user client. Opens one connection and keeps it.
final class SMCReader {
    private var connection: io_connect_t = 0
    private(set) var cpuKeys: [UInt32] = []
    private(set) var gpuKeys: [UInt32] = []

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        discoverKeys()
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    // SMCKeyData_t is 80 bytes: key@0, keyInfo.dataSize@28, keyInfo.dataType@32, result@40, data8 (command)@42, data32@44, bytes@48.
    private func call(_ setup: (inout [UInt8]) -> Void) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80); setup(&input)
        var output = [UInt8](repeating: 0, count: 80); var outputSize = 80
        guard IOConnectCallStructMethod(connection, 2, input, 80, &output, &outputSize) == KERN_SUCCESS, output[40] == 0 else { return nil }
        return output
    }
    private static func put32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) { withUnsafeBytes(of: value) { for i in 0..<4 { bytes[offset + i] = $0[i] } } }
    private static func get32(_ bytes: [UInt8], _ offset: Int) -> UInt32 { bytes[offset..<offset + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
    static func fourCC(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    static func name(_ key: UInt32) -> String { String(bytes: [24, 16, 8, 0].map { UInt8((key >> $0) & 0xff) }, encoding: .ascii) ?? "????" }
    private static let floatType = fourCC("flt ")

    private func isFloatKey(_ key: UInt32) -> Bool {
        guard let info = call({ Self.put32(&$0, 0, key); $0[42] = 9 }) else { return false }
        return Self.get32(info, 28) == 4 && Self.get32(info, 32) == Self.floatType
    }
    private func discoverKeys() {
        let countKey = Self.fourCC("#KEY")
        guard let info = call({ Self.put32(&$0, 0, countKey); $0[42] = 9 }),
              let out = call({ Self.put32(&$0, 0, countKey); Self.put32(&$0, 28, Self.get32(info, 28)); $0[42] = 5 }) else { return }
        let count = Int(UInt32(out[48]) << 24 | UInt32(out[49]) << 16 | UInt32(out[50]) << 8 | UInt32(out[51]))
        for index in 0..<min(count, 10_000) {
            guard let entry = call({ Self.put32(&$0, 44, UInt32(index)); $0[42] = 8 }) else { continue }
            let key = Self.get32(entry, 0)
            guard let family = ThermalSnapshot.family(of: Self.name(key)), isFloatKey(key) else { continue }
            if family == "CPU" { cpuKeys.append(key) } else { gpuKeys.append(key) }
        }
    }
    func readFloat(_ key: UInt32) -> Double? {
        guard let out = call({ Self.put32(&$0, 0, key); Self.put32(&$0, 28, 4); $0[42] = 5 }) else { return nil }
        return Double(Array(out[48..<52]).withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
    }
}

/// Owns the SMC connection off the main thread and produces snapshots.
final class ThermalSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.battman.thermal", qos: .utility)
    private var reader: SMCReader?
    private var opened = false
    private var pressureToken: Int32 = 0
    private var pressureRegistered = false

    func sample(_ completion: @escaping @Sendable (ThermalSnapshot) -> Void) {
        queue.async {
            if !self.opened { self.reader = SMCReader(); self.opened = true }
            if !self.pressureRegistered {
                // Value of kOSThermalNotificationPressureLevelName in <libkern/OSThermalNotification.h>.
                self.pressureRegistered = notify_register_check("com.apple.system.thermalpressurelevel", &self.pressureToken) == NOTIFY_STATUS_OK
            }
            var snapshot = ThermalSnapshot()
            if let reader = self.reader {
                let cpu = ThermalSnapshot.summarize(reader.cpuKeys.compactMap(reader.readFloat))
                let gpu = ThermalSnapshot.summarize(reader.gpuKeys.compactMap(reader.readFloat))
                snapshot.cpu = cpu.mean; snapshot.cpuHottest = cpu.hottest; snapshot.cpuSensors = cpu.count
                snapshot.gpu = gpu.mean; snapshot.gpuHottest = gpu.hottest; snapshot.gpuSensors = gpu.count
            }
            snapshot.state = ProcessInfo.processInfo.thermalState
            if self.pressureRegistered {
                var level: UInt64 = 0
                if notify_get_state(self.pressureToken, &level) == NOTIFY_STATUS_OK { snapshot.pressure = Int(level) }
            }
            completion(snapshot)
        }
    }
}

@MainActor final class BatteryModel: ObservableObject {
    private static func savePreference(_ value: Any?, forKey key: String) {
        guard !CommandLine.arguments.contains("--render-previews") else { return }
        UserDefaults.standard.set(value, forKey: key)
    }
    @Published var battery = BatterySnapshot()
    @Published var thermal = ThermalSnapshot()
    private let thermalSampler = ThermalSampler()
    private var live = false
    @Published var popoverVisible = false
    @Published var settingsOpen = false
    @Published var historyOpen = false
    @Published var historyPeriod = 24
    @Published var historyMetric = "Level"
    @Published var recentPower: [PowerReading] = []
    @Published var history: [HistorySample] = []
    @Published var systemHistory: [HistorySample] = []
    @Published var systemHistoryStatus = ""
    private var loadingSystemHistory = false
    @Published var historyError: String?
    private var historyWritable = true
    private let historyInterval: TimeInterval = 60
    private let historyRetention: TimeInterval = 30 * 24 * 60 * 60
    @Published var settingsSection = "Display"
    @Published var visualTheme = UserDefaults.standard.string(forKey: "visualTheme") ?? "Midnight" { didSet { Self.savePreference(visualTheme, forKey: "visualTheme") } }
    @Published var flowStyle = PowerStyle.migrate(UserDefaults.standard.string(forKey: "flowStyle")) { didSet { Self.savePreference(flowStyle, forKey: "flowStyle") } }
    @Published var detailsOpen = false
    @Published var availableSize: CGSize = CGSize(width: 1000, height: 1000)
    @Published var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "System" { didSet { Self.savePreference(appearance, forKey: "appearance") } }
    @Published var animateFlow = UserDefaults.standard.object(forKey: "animateFlow") as? Bool ?? true { didSet { Self.savePreference(animateFlow, forKey: "animateFlow") } }
    // Menu bar text: "Percentage", "Time" (runtime or time to full) or "Icon only". Migrates the older on/off switch.
    @Published var menuBarText = UserDefaults.standard.string(forKey: "menuBarText") ?? ((UserDefaults.standard.object(forKey: "showPercentage") as? Bool ?? true) ? "Percentage" : "Icon only") { didSet { Self.savePreference(menuBarText, forKey: "menuBarText"); onUpdate?() } }
    @Published var colorMenuIcon = UserDefaults.standard.object(forKey: "colorMenuIcon") as? Bool ?? true { didSet { Self.savePreference(colorMenuIcon, forKey: "colorMenuIcon"); onUpdate?() } }
    var menuBarTitle: String {
        let b = battery
        switch menuBarText {
        case "Icon only": return ""
        case "Time":
            guard b.available else { return " —" }
            guard let m = b.charging ? b.minutes : (b.drawMinutes ?? b.minutes) else { return " \(b.level)%" }
            return " \(m / 60):" + String(format: "%02d", m % 60)
        default: return b.available ? " \(b.level)%" : " —"
        }
    }
    @Published var alertsEnabled = UserDefaults.standard.object(forKey: "alertsEnabled") as? Bool ?? false { didSet { Self.savePreference(alertsEnabled, forKey: "alertsEnabled"); if alertsEnabled { requestNotifications() }; checkNotificationStatus() } }
    @Published var lowEnabled = UserDefaults.standard.object(forKey: "lowEnabled") as? Bool ?? true { didSet { Self.savePreference(lowEnabled, forKey: "lowEnabled") } }
    @Published var highEnabled = UserDefaults.standard.object(forKey: "highEnabled") as? Bool ?? true { didSet { Self.savePreference(highEnabled, forKey: "highEnabled") } }
    @Published var alertSound = UserDefaults.standard.object(forKey: "alertSound") as? Bool ?? true { didSet { Self.savePreference(alertSound, forKey: "alertSound") } }
    @Published var lowLevel = UserDefaults.standard.object(forKey: "lowLevel") as? Int ?? 20 { didSet { Self.savePreference(lowLevel, forKey: "lowLevel") } }
    @Published var highLevel = UserDefaults.standard.object(forKey: "highLevel") as? Int ?? 80 { didSet { Self.savePreference(highLevel, forKey: "highLevel") } }
    @Published var energyMode: EnergyModeState?
    @Published var energyModeBusy = false
    @Published var energyModeError = ""
    @Published var energyHelperInstalled = false
    private var readingEnergyMode = false
    @Published var notificationStatus = ""
    @Published var notificationFeedback = ""
    private var previous: BatterySnapshot?
    private var dischargeSamples: [(date: Date, milliamps: Double)] = []
    private var timer: Timer?
    var onUpdate: (() -> Void)?

    init(live: Bool = true) {
        guard live else { return }
        self.live = true
        // Thermal state changes between timer ticks are worth showing at once.
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.sampleThermals() } }
        loadHistory()
        refresh()
        checkNotificationStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.loadEnergyMode() } }
        loadEnergyMode()
    }
    func loadEnergyMode() {
        guard !readingEnergyMode else { return }
        readingEnergyMode = true
        Task.detached(priority: .utility) {
            let state = EnergyModeControl.read()
            let helper = EnergyModeControl.helperInstalled()
            await MainActor.run { self.energyMode = state; self.energyHelperInstalled = helper; self.readingEnergyMode = false }
        }
    }
    func setEnergyHelper(installed: Bool) {
        guard !energyModeBusy else { return }
        energyModeBusy = true
        energyModeError = ""
        Task.detached(priority: .userInitiated) {
            let error = installed ? EnergyModeControl.installHelper() : EnergyModeControl.removeHelper()
            let helper = EnergyModeControl.helperInstalled()
            await MainActor.run {
                self.energyModeBusy = false
                self.energyHelperInstalled = helper
                self.energyModeError = error ?? ""
            }
        }
    }
    func setEnergyMode(_ mode: EnergyMode) {
        guard let current = energyMode, current.mode != mode, !energyModeBusy else { return }
        guard mode != .high || current.supportsHigh else { return }
        energyModeBusy = true
        energyModeError = ""
        let arguments = current.arguments(for: mode)
        Task.detached(priority: .userInitiated) {
            let error = EnergyModeControl.set(arguments)
            let state = EnergyModeControl.read()
            await MainActor.run {
                self.energyModeBusy = false
                self.energyModeError = error ?? ""
                if let state { self.energyMode = state }
            }
        }
    }
    /// Reads CPU/GPU temperatures off the main thread. Only live models sample; previews and self-tests keep fixed values.
    func sampleThermals() {
        guard live else { return }
        thermalSampler.sample { [weak self] snapshot in Task { @MainActor in self?.thermal = snapshot } }
    }
    func refresh() {
        sampleThermals()
        guard let read = Self.readBatteryProperties(),
              var next = Self.parseBattery(read.battery, pack: read.pack) else { markUnavailable(); return }
        updateDrawEstimate(&next)
        if alertsEnabled, let old = previous, old.available {
            if lowEnabled && !next.connected && old.level > lowLevel && next.level <= lowLevel { sendNotification("Battery running low", "Your Mac is at \(next.level)%.") }
            if highEnabled && next.connected && old.level < highLevel && next.level >= highLevel { sendNotification("Charge reminder", "Your battery reached \(next.level)%. BattMan does not stop charging.") }
        }
        let sourceChanged = previous.map { $0.connected != next.connected } ?? false
        previous = next
        battery = next
        if sourceChanged || popoverVisible { loadEnergyMode() }
        recordHistory(next)
        recordPower(next)
        onUpdate?()
    }
    func recordPower(_ snapshot: BatterySnapshot, now: Date = Date()) {
        recentPower.removeAll { $0.date < now.addingTimeInterval(-300) || $0.date > now }
        // Manual Refresh must not turn a five-second trace into a dense burst.
        if let last = recentPower.last, now.timeIntervalSince(last.date) < 4 { return }
        recentPower.append(PowerReading(snapshot: snapshot, date: now))
    }
    private var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BattMan", isDirectory: true).appendingPathComponent("battery-history.json")
    }
    func loadHistory() {
        let url = historyURL
        if !FileManager.default.fileExists(atPath: url.path) {
            let previewURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("BattMan Compare", isDirectory: true).appendingPathComponent("battery-history.json")
            if FileManager.default.fileExists(atPath: previewURL.path) {
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: previewURL, to: url)
                } catch {
                    historyWritable = false
                    historyError = "Couldn’t move preview history. Existing data was preserved."
                    return
                }
            }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            let loaded = try JSONDecoder().decode([HistorySample].self, from: data)
            let cutoff = Date().addingTimeInterval(-historyRetention)
            history = loaded.filter { $0.date >= cutoff && $0.date <= Date().addingTimeInterval(60) && (0...100).contains($0.level) }.sorted { $0.date < $1.date }
        } catch {
            historyWritable = false
            historyError = "Couldn’t read history. Existing data was preserved."
        }
    }
    func loadSystemHistory() {
        guard !loadingSystemHistory else { return }
        loadingSystemHistory = true
        systemHistoryStatus = "Loading macOS history…"
        Task.detached(priority: .utility) {
            let result = Self.readSystemHistory()
            await MainActor.run {
                self.loadingSystemHistory = false
                self.systemHistory = result.samples
                self.systemHistoryStatus = result.message
            }
        }
    }
    nonisolated static func readSystemHistory(path: String = "/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL") -> (samples: [HistorySample], message: String) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return ([], "macOS history unavailable; showing BattMan samples.")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 300)
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600).timeIntervalSince1970
        let maxTime = Date().timeIntervalSince1970 + 60
        func run(_ query: String, source: String) -> [HistorySample]? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, cutoff)
            var rows: [HistorySample] = []
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                let timestamp = sqlite3_column_double(statement, 0)
                let level = sqlite3_column_double(statement, 1)
                if timestamp >= cutoff, timestamp <= maxTime, level.isFinite, level >= 0, level <= 100 {
                    let isCharging = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : sqlite3_column_int(statement, 2) != 0
                    var connected: Bool? = isCharging == true ? true : nil
                    var watts: Double? = nil
                    var system: Double? = nil
                    var state: String? = isCharging == true ? "charging" : nil
                    if source == "macOS detailed" {
                        if sqlite3_column_type(statement, 3) != SQLITE_NULL { connected = sqlite3_column_int(statement, 3) != 0 }
                        if sqlite3_column_type(statement, 4) != SQLITE_NULL, sqlite3_column_type(statement, 5) != SQLITE_NULL {
                            let current = sqlite3_column_double(statement, 4), voltage = sqlite3_column_double(statement, 5)
                            if voltage > 0, current.isFinite, voltage.isFinite {
                                let power = current * (voltage / 1_000_000)
                                if power.isFinite {
                                    watts = power
                                    state = current > 50 ? "charging" : current < -50 ? "discharging" : "steady"
                                }
                            }
                        }
                        if sqlite3_column_type(statement, 6) != SQLITE_NULL {
                            let value = sqlite3_column_double(statement, 6)
                            if value.isFinite && value >= 0 { system = value }
                        }
                    }
                    rows.append(HistorySample(date: Date(timeIntervalSince1970: timestamp), level: Int(level.rounded()), connected: connected, batteryWatts: watts, systemWatts: system, source: source, state: state))
                }
                result = sqlite3_step(statement)
            }
            return result == SQLITE_DONE ? rows : nil
        }
        let ui = run("SELECT timestamp, Level, IsCharging FROM PLBatteryAgent_EventBackward_BatteryUI WHERE timestamp >= ? AND Level IS NOT NULL ORDER BY timestamp", source: "macOS summary")
        let detailed = run("SELECT timestamp, Level, IsCharging, ExternalConnected, InstantAmperage, Voltage, SystemPower FROM PLBatteryAgent_EventBackward_Battery WHERE timestamp >= ? AND Level IS NOT NULL ORDER BY timestamp", source: "macOS detailed")
        guard ui != nil || detailed != nil else { return ([], "macOS history unavailable; showing BattMan samples.") }
        let result = Self.mergeHistory(preferred: detailed ?? [], fallback: ui ?? [], tolerance: 30)
        return (result, result.isEmpty ? "No macOS history available yet." : "macOS power log + BattMan samples")
    }
    nonisolated static func mergeHistory(preferred: [HistorySample], fallback: [HistorySample], tolerance: TimeInterval = 30) -> [HistorySample] {
        let preferred = preferred.sorted { $0.date < $1.date }
        let fallback = fallback.sorted { $0.date < $1.date }
        var index = 0
        let retained = fallback.filter { sample in
            while index < preferred.count && preferred[index].date < sample.date { index += 1 }
            if index < preferred.count && abs(preferred[index].date.timeIntervalSince(sample.date)) <= tolerance { return false }
            if index > 0 && abs(preferred[index - 1].date.timeIntervalSince(sample.date)) <= tolerance { return false }
            return true
        }
        return (preferred + retained).sorted { $0.date < $1.date }
    }
    func recordHistory(_ snapshot: BatterySnapshot) {
        guard historyWritable, snapshot.available else { return }
        let now = Date()
        if let last = history.last, now.timeIntervalSince(last.date) >= 0 && now.timeIntervalSince(last.date) < historyInterval { return }
        if let last = history.last, now < last.date { historyError = "History paused because the system clock moved backwards."; return }
        let cutoff = now.addingTimeInterval(-historyRetention)
        history.removeAll { $0.date < cutoff }
        history.append(HistorySample(snapshot: snapshot, date: now))
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(history).write(to: historyURL, options: .atomic)
            historyError = nil
        } catch {
            historyError = "Couldn’t save history. Check available disk space."
        }
    }
    /// Reads AppleSmartBattery and, when present, its first AppleSmartBatteryPack child (macOS 27+).
    nonisolated static func readBatteryProperties() -> (battery: [String: Any], pack: [String: Any]?)? {
        func properties(_ entry: io_registry_entry_t) -> [String: Any]? {
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
            return properties?.takeRetainedValue() as? [String: Any]
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let battery = properties(service) else { return nil }
        var pack: [String: Any]?
        var iterator: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(service, kIOServicePlane, &iterator) == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while pack == nil {
                let child = IOIteratorNext(iterator)
                guard child != 0 else { break }
                if IOObjectConformsTo(child, "AppleSmartBatteryPack") != 0 { pack = properties(child) }
                IOObjectRelease(child)
            }
        }
        return (battery, pack)
    }
    /// `pack` is the AppleSmartBatteryPack child. From macOS 27 the raw capacities live only in
    /// BatteryData and Temperature only in the pack's BatteryData, so those keys fall back in that order.
    nonisolated static func parseBattery(_ dict: [String: Any], pack: [String: Any]? = nil) -> BatterySnapshot? {
        func finite(_ value: Any?) -> Double? {
            guard let value = (value as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return value
        }
        let nested = dict["BatteryData"] as? [String: Any] ?? [:]
        let packData = pack?["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Double? { finite(dict[key]) }
        // Only for keys whose meaning and unit are the same at every level. The first value that passes
        // `valid` wins, so an invalid top-level value cannot hide a valid one further down.
        func fallback(_ key: String, _ valid: (Double) -> Bool) -> Double? {
            [dict[key], nested[key], packData[key]].lazy.compactMap(finite).first(where: valid)
        }
        func positive(_ key: String) -> Double? { fallback(key) { $0 > 0 } }
        func count(_ key: String) -> Int? { fallback(key) { $0 >= 0 && $0 < Double(Int.max) }.map { Int($0) } }
        let telemetry = dict["PowerTelemetryData"] as? [String: Any] ?? [:]
        guard let current = number("CurrentCapacity"), let max = number("MaxCapacity"), max > 0,
              current >= 0, current <= max,
              let connected = dict["ExternalConnected"] as? Bool,
              let charging = dict["IsCharging"] as? Bool else { return nil }
        var next = BatterySnapshot()
        next.available = true
        next.updatedAt = Date()
        next.level = Int((current / max * 100).rounded())
        next.connected = connected
        next.charging = charging
        next.cycles = count("CycleCount")
        next.remainingCapacity = fallback("AppleRawCurrentCapacity") { $0 >= 0 }
        next.fullCapacity = positive("AppleRawMaxCapacity")
        next.designCapacity = positive("DesignCapacity")
        next.designCycles = count("DesignCycleCount9C")
        if let full = next.fullCapacity, let design = next.designCapacity {
            let health = (full / design * 100).rounded()
            if health.isFinite, health >= 0, health < Double(Int.max) { next.health = Int(health) }
        }
        if let t = positive("Temperature") { next.temperature = t / 100 }
        if let v = number("Voltage"), v > 0 {
            next.voltage = v / 1000
            if let a = number("Amperage") {
                let watts = abs(a * (v / 1_000_000))
                if watts.isFinite { next.current = a; next.watts = watts }
            }
        }
        // ioreg hands negative telemetry values over as unsigned 64-bit (e.g. 2^64 - 51457); read them as Int64.
        func signedTelemetry(_ key: String) -> Double? {
            guard let n = telemetry[key] as? NSNumber, n.doubleValue.isFinite else { return nil }
            return n.doubleValue > Double(Int64.max) ? Double(n.int64Value) : n.doubleValue
        }
        if let p = finite(nested["SystemPower"]), p >= 0 { next.systemWatts = p }
        // macOS 27: BatteryData.SystemPower is gone. PowerTelemetryData.SystemLoad (mW) is the Mac's draw,
        // measured equal to -BatteryPower on battery and to SystemPowerIn on AC with a full battery.
        if next.systemWatts == nil, let load = signedTelemetry("SystemLoad"), load > 0, load <= 500_000 { next.systemWatts = load / 1000 }
        if next.connected, let input = finite(nested["AdapterPower"]), input >= 0 { next.adapterInput = input }
        // macOS 27: PowerTelemetryData.SystemPowerIn is mW entering the Mac from the adapter
        // (measured equal to SystemVoltageIn × SystemCurrentIn).
        if next.connected, next.adapterInput == nil, let input = signedTelemetry("SystemPowerIn"), input > 0, input <= 500_000 { next.adapterInput = input / 1000 }
        if next.connected, let adapter = dict["AdapterDetails"] as? [String: Any], let watts = finite(adapter["Watts"]), watts > 0 { next.adapterWatts = watts }
        let timeKey = next.charging ? "AvgTimeToFull" : "AvgTimeToEmpty"
        if let time = number(timeKey), time > 0, time < 6000, (next.charging || !next.connected) { next.minutes = Int(time) }
        return next
    }
    func updateDrawEstimate(_ next: inout BatterySnapshot) {
        let now = Date()
        next.drawMinutes = nil; next.averageDischarge = nil
        guard let current = next.current, current < -50, let remaining = next.remainingCapacity, remaining > 0 else {
            dischargeSamples.removeAll(); return
        }
        dischargeSamples.append((now, -current))
        dischargeSamples.removeAll { now.timeIntervalSince($0.date) > 60 || $0.date > now }
        let average = dischargeSamples.map(\.milliamps).reduce(0, +) / Double(dischargeSamples.count)
        guard let minutes = Self.estimatedRuntime(remainingMAh: remaining, dischargeMA: average) else { return }
        next.averageDischarge = average
        next.drawMinutes = minutes
    }
    nonisolated static func estimatedRuntime(remainingMAh: Double, dischargeMA: Double) -> Int? {
        guard remainingMAh.isFinite, dischargeMA.isFinite, remainingMAh > 0, dischargeMA > 50 else { return nil }
        let minutes = remainingMAh / dischargeMA * 60
        guard minutes.isFinite, minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
        return max(1, Int(minutes.rounded()))
    }
    func markUnavailable() {
        dischargeSamples.removeAll()
        battery = BatterySnapshot()
        recordPower(battery)
        previous = nil
        onUpdate?()
    }
    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in self.checkNotificationStatus() }
        }
    }
    func checkNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            Task { @MainActor in
                switch settings.authorizationStatus {
                case .authorized, .provisional: self.notificationStatus = "Notifications allowed"
                case .denied: self.notificationStatus = "Notifications blocked in macOS settings"
                default: self.notificationStatus = "Permission required to show notifications"
                }
            }
        }
    }
    func sendNotification(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body
        if alertSound { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
            Task { @MainActor in
                self.notificationFeedback = error == nil ? "Notification sent to macOS." : "Couldn’t send notification. Check macOS notification settings."
            }
        }
    }

}

struct BattTheme {
    let ink: Color
    let muted: Color
    let accent: Color
    let background: Color
    let surface: Color
    let system: Color
    let radius: CGFloat
    let font: Font.Design
    let warning: Color
    var dark = false
    var glass = false
    var clear = false
    // Glass needs a live window behind it: fall back to a solid panel for Reduce Transparency,
    // macOS before 26 (no system glass popover) and offscreen preview renders.
    static var solidGlass: Bool {
        if CommandLine.arguments.contains("--render-previews") { return true }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { return true }
        if #available(macOS 26.0, *) { return false }
        return true
    }
    static func make(_ name: String, dark: Bool) -> BattTheme { var theme = palette(name, dark: dark); theme.dark = dark; theme.glass = name == "Liquid Glass" || name == "Clear Glass"; theme.clear = name == "Clear Glass"; return theme }
    static func rgb(_ hex: UInt) -> Color { Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
    private static func palette(_ name: String, dark: Bool) -> BattTheme {
        let foreground: UInt = dark ? 0xF2F6F7 : 0x18212A
        let secondary: UInt = dark ? 0xB5C2C8 : 0x485B65
        switch name {
        // Apple's Liquid Glass: translucent layers, specular edges, system blue.
        case "Liquid Glass": return BattTheme(ink: rgb(dark ? 0xF5F7FA : 0x14181F), muted: rgb(dark ? 0xB9C1CC : 0x4D5663), accent: rgb(dark ? 0x4DA3FF : 0x0A6CDB), background: rgb(dark ? 0x101722 : 0xEEF3F9), surface: rgb(dark ? 0x253041 : 0xFFFFFF), system: rgb(dark ? 0xC79BFF : 0x7B45C9), radius: 22, font: .default, warning: rgb(dark ? 0xFFB35C : 0xA35400))
        // Material 3 Expressive: tonal colour, big shapes, playful contrast.
        // iOS's clear Liquid Glass variant: almost no tint, white light, content shows through.
        case "Clear Glass": return BattTheme(ink: rgb(dark ? 0xFFFFFF : 0x101318), muted: rgb(dark ? 0xC6CCD6 : 0x4A515C), accent: rgb(dark ? 0xEAF2FF : 0x1E2733), background: rgb(dark ? 0x0A0E14 : 0xF5F8FC), surface: rgb(dark ? 0x2A3240 : 0xFFFFFF), system: rgb(dark ? 0x9CD2FF : 0x2F6CB0), radius: 24, font: .default, warning: rgb(dark ? 0xFFB35C : 0xA35400))
        case "Expressive": return BattTheme(ink: rgb(dark ? 0xF4EEFF : 0x1D1530), muted: rgb(dark ? 0xC9BEDD : 0x574B6C), accent: rgb(dark ? 0xC9A8FF : 0x6B3FD1), background: rgb(dark ? 0x1A1324 : 0xFBF6FF), surface: rgb(dark ? 0x342848 : 0xEFE4FB), system: rgb(dark ? 0xFFB49C : 0xA4432A), radius: 28, font: .rounded, warning: rgb(dark ? 0xFFB86B : 0x9A4B00))
        case "Aurora": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xD0A2FF : 0x7541AD), background: rgb(dark ? 0x171021 : 0xF5EFFA), surface: rgb(dark ? 0x30213F : 0xE8DDF2), system: rgb(dark ? 0x94C9FF : 0x226C9B), radius: 24, font: .rounded, warning: rgb(dark ? 0xF5B277 : 0x96501E))
        case "Ember": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xFFB064 : 0x9F4E13), background: rgb(dark ? 0x211715 : 0xFFF5E9), surface: rgb(dark ? 0x3A2823 : 0xF0E0D0), system: rgb(dark ? 0x8CBED4 : 0x33667D), radius: 8, font: .serif, warning: rgb(dark ? 0xF5B277 : 0x96501E))
        case "Glacier": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0x80D7FF : 0x00648E), background: rgb(dark ? 0x0B1925 : 0xEFF8FC), surface: rgb(dark ? 0x1A3445 : 0xD8EAF1), system: rgb(dark ? 0xB8A8FF : 0x5E4D9A), radius: 4, font: .monospaced, warning: rgb(dark ? 0xF5B277 : 0x96501E))
        case "Forest": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xB9D77B : 0x4C6C19), background: rgb(dark ? 0x141D18 : 0xF3F7E9), surface: rgb(dark ? 0x26382C : 0xE2EBD3), system: rgb(dark ? 0x8DBAC4 : 0x346E79), radius: 18, font: .serif, warning: rgb(dark ? 0xF5B277 : 0x96501E))
        default: return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0x57E0B3 : 0x087557), background: rgb(dark ? 0x121A26 : 0xEDF3F6), surface: rgb(dark ? 0x222E3A : 0xFFFFFF), system: rgb(dark ? 0x86BCEB : 0x276A9E), radius: 16, font: .rounded, warning: rgb(dark ? 0xF5B277 : 0x96501E))
        }
    }
}
struct BattThemeKey: EnvironmentKey { static let defaultValue = BattTheme.make("Midnight", dark: true) }
extension EnvironmentValues { var battTheme: BattTheme { get { self[BattThemeKey.self] } set { self[BattThemeKey.self] = newValue } } }

struct Dashboard: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.powerReduceMotion) private var previewReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
    var theme: BattTheme { BattTheme.make(model.visualTheme, dark: model.appearance == "Dark" || (model.appearance == "System" && systemScheme == .dark)) }
    var ink: Color { theme.ink }; var muted: Color { theme.muted }; var green: Color { theme.accent }; var pale: Color { theme.background }; var surface: Color { theme.surface }
    var b: BatterySnapshot { model.battery }
    @State private var copied = false
    var heroDesign: Font.Design { theme.font == .monospaced ? .monospaced : theme.font == .serif ? .serif : .rounded }
    @Namespace private var energyThumb
    var compactDetails: Bool { model.detailsOpen && model.availableSize.height < 750 }
    var baseHeight: CGFloat {
        let preferred: CGFloat = model.historyOpen ? 580 : model.settingsOpen ? (model.settingsSection == "Animation" ? 780 : 460) : compactDetails ? 470 : model.detailsOpen ? 970 : 890
        let banner: CGFloat = !model.historyOpen && !model.settingsOpen && !compactDetails && thermalWarning != nil ? 44 : 0
        return min(preferred + banner, max(280, model.availableSize.height - 30))
    }
    var panelWidth: CGFloat { min(400, max(300, model.availableSize.width - 30)) }
    var status: String {
        guard b.available else { return "Battery unavailable" }
        if b.charging { return "Charging" }
        if b.connected && b.level >= 100 { return "Fully charged" }
        if b.connected { return "Connected to power" }
        return "On battery"
    }
    var remaining: String? {
        guard let m = b.minutes else { return nil }
        return "\(m / 60 > 0 ? "\(m / 60)h " : "")\(m % 60)m \(b.charging ? "until full" : "remaining")"
    }
    var warning: String? {
        guard b.available else { return "Battery readings unavailable. Try Refresh in the menu." }
        if !b.connected && b.level <= 20 { return "Battery is low. Connect power when you can." }
        if b.connected, let current = b.current, current < -50 { return "Battery is draining while connected to power." }
        return nil
    }
    var thermalWarning: String? {
        switch model.thermal.state {
        case .critical: return "macOS is limiting performance to cool down."
        case .serious: return "macOS may limit performance to cool down."
        default: return nil
        }
    }
    var body: some View {
        panel.environment(\.battTheme, theme).preferredColorScheme(model.appearance == "Dark" ? .dark : model.appearance == "Light" ? .light : nil)
            .foregroundStyle(ink)
            .frame(width: panelWidth, height: baseHeight)
            .background(theme.glass && !BattTheme.solidGlass ? Color.clear : pale)
    }
    var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                SmallBattManLogo().frame(width: 26, height: 26)
                Text(model.historyOpen ? "History" : model.settingsOpen ? "Settings" : "BattMan")
                    .font(.system(size: 15, weight: .semibold, design: theme.font)).foregroundStyle(ink)
                    .id(model.historyOpen ? 1 : model.settingsOpen ? 2 : 0)
                    .transition(.opacity)
                Spacer()
                if model.settingsOpen || model.historyOpen {
                    Button { closeSubview() } label: {
                        Text("Done").font(.system(size: 12, weight: .semibold)).foregroundStyle(pale)
                            .padding(.horizontal, 12).padding(.vertical, 5).background(green, in: Capsule())
                    }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                } else {
                    Menu {
                        Button("History…") { openHistory() }
                        Button("Settings…") { openSettings() }
                        Button("Refresh") { model.refresh() }
                        Button("Copy battery summary") { copySummary() }
                        Button("Battery settings…") { openBatterySettings() }
                        if model.energyHelperInstalled { Button("Remove energy mode helper…") { model.setEnergyHelper(installed: false) } }
                        Divider()
                        Button("Quit BattMan") { NSApp.terminate(nil) }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 16, weight: .regular)).foregroundStyle(muted).frame(width: 28, height: 28).contentShape(Rectangle())
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().focusable(false).help("BattMan menu · ⌘R refresh, ⌘Y history, ⌘, settings")
                }
            }.padding(.bottom, 14)
            Group {
                if model.settingsOpen && model.settingsSection == "Animation" {
                    settingsView
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        if model.historyOpen { historyView } else if model.settingsOpen { settingsView } else if compactDetails { compactDetailsView } else { dashboardContent }
                    }
                }
            }.transition(.opacity)
            Spacer(minLength: 0)
        }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
        .background(PanelBackdrop(theme: theme))
        .background(shortcuts)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.settingsOpen)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.historyOpen)
    }
    // Invisible buttons so the popover answers the usual Mac shortcuts.
    var shortcuts: some View {
        ZStack {
            Button("Refresh") { model.refresh() }.keyboardShortcut("r")
            Button("History") { openHistory() }.keyboardShortcut("y")
            Button("Settings") { openSettings() }.keyboardShortcut(",")
            Button("Copy summary") { copySummary() }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }.buttonStyle(.plain).opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }
    func openHistory() { model.settingsOpen = false; model.historyOpen = true; model.loadSystemHistory() }
    func openSettings() { model.historyOpen = false; model.settingsOpen = true; model.checkNotificationStatus() }
    func closeSubview() { model.settingsOpen = false; model.historyOpen = false }
    var summary: String {
        var lines = ["BattMan · \(Date().formatted(date: .abbreviated, time: .shortened))"]
        guard b.available else { return (lines + ["Battery readings unavailable"]).joined(separator: "\n") }
        lines.append("Charge: \(b.level)% · \(status)")
        if let m = b.drawMinutes { lines.append("Runtime at current draw: \(duration(m))") }
        if let time = remaining { lines.append("macOS estimate: \(time)") }
        func watts(_ v: Double?) -> String { v.map { String(format: "%.1f W", $0) } ?? "—" }
        lines.append("Adapter input: \(watts(b.connected ? b.adapterInput : nil))\(b.adapterWatts.map { String(format: " (%.0f W rated)", $0) } ?? "")")
        lines.append("Battery: \(b.signedBatteryWatts.map { String(format: "%+.1f W", $0) } ?? "—")")
        lines.append("Mac draw: \(watts(b.systemWatts))")
        lines.append("Health: \(b.health.map { "\($0)%" } ?? "—") · Cycles: \(b.cycles.map(String.init) ?? "—") · Battery temp: \(b.temperature.map { String(format: "%.1f °C", $0) } ?? "—")")
        lines.append("Capacity: \(capacity(b.fullCapacity)) of \(capacity(b.designCapacity)) design")
        if let energy = model.energyMode { lines.append("Energy mode: \(energy.mode.title)") }
        let t = model.thermal
        lines.append("CPU: \(t.cpu.map { String(format: "%.0f °C", $0) } ?? "—") · GPU: \(t.gpu.map { String(format: "%.0f °C", $0) } ?? "—") · Thermal state: \(t.stateTitle)")
        return lines.joined(separator: "\n")
    }
    func copySummary() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summary, forType: .string)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { copied = false } }
    }
    var cellMarks: [Double] {
        guard model.alertsEnabled else { return [] }
        return (model.lowEnabled ? [Double(model.lowLevel) / 100] : []) + (model.highEnabled && model.highLevel < 100 ? [Double(model.highLevel) / 100] : [])
    }
    var dashboardContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 22) {
                BatteryCell(level: b.available ? Double(max(0, min(100, b.level))) / 100 : nil, charging: b.charging, low: !b.connected && b.level <= 20, animate: model.animateFlow && model.popoverVisible, visible: model.popoverVisible, marks: cellMarks, draining: (b.current ?? 0) < -50)
                    .frame(width: 82, height: 158)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(b.available ? "Battery \(b.level) percent, \(status)" : "Battery unavailable")
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(b.available ? "\(b.level)" : "—").font(.system(size: 64, weight: .semibold, design: heroDesign)).monospacedDigit().foregroundStyle(ink)
                            .numericTransition().animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: b.level)
                        if b.available { Text("%").font(.system(size: 26, weight: .medium, design: heroDesign)).foregroundStyle(muted) }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: b.charging ? "bolt.fill" : b.connected ? "powerplug.fill" : "battery.75").font(.system(size: 11, weight: .semibold)).foregroundStyle(b.charging || b.connected ? green : muted)
                        Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    }
                    if let minutes = b.drawMinutes ?? b.minutes {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(duration(minutes)).font(.system(size: 17, weight: .semibold, design: heroDesign)).monospacedDigit().foregroundStyle(ink).numericTransition()
                            Text(b.drawMinutes != nil ? "at current draw" : b.charging ? "until full" : "macOS estimate").font(.system(size: 10)).foregroundStyle(muted)
                        }.padding(.top, 6)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(b.drawMinutes.map { "Estimated \(duration($0)) remaining at the current average battery draw" } ?? "macOS estimate: \(duration(minutes))")
                        .help("Runtime uses average battery current over up to the last 60 seconds. Actual runtime changes with workload.")
                    }
                    if let time = remaining, b.drawMinutes != nil { Text("macOS: about \(time)").font(.system(size: 10)).foregroundStyle(muted).monospacedDigit().lineLimit(1) }
                    if copied { Text("Summary copied").font(.system(size: 10, weight: .medium)).foregroundStyle(green).transition(.opacity) }
                }
                Spacer(minLength: 0)
            }.padding(.top, 4)
            if let warning { warningBanner(warning).padding(.top, 12) }
            if let thermalWarning { warningBanner(thermalWarning).padding(.top, warning == nil ? 12 : 8) }
            PowerSection(battery: b, samples: model.recentPower, animate: model.animateFlow && model.popoverVisible, style: $model.flowStyle).padding(.top, 22)
            if let energy = model.energyMode { energyModeRow(energy).padding(.top, 22) }
            vitals.padding(.top, 22)
            thermals.padding(.top, 22)
            Button { withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) { model.detailsOpen.toggle() } } label: {
                HStack {
                    Text("Battery details").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(model.detailsOpen ? 180 : 0))
                }.foregroundStyle(muted).contentShape(Rectangle()).padding(.vertical, 11)
            }.buttonStyle(.plain).padding(.top, 14)
                .overlay(alignment: .top) { Rectangle().fill(muted.opacity(0.14)).frame(height: 1).padding(.top, 14) }
            if model.detailsOpen {
                detailsGrid(columns: 3).padding(.bottom, 12).transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack(spacing: 6) { Image(systemName: "info.circle"); Text("Adapter rating is a specification, not live output.") }
                .font(.system(size: 9)).foregroundStyle(muted.opacity(0.85)).padding(.top, 6).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.bottom, 4)
    }
    func warningBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) { Image(systemName: "exclamationmark.triangle.fill"); Text(text).fixedSize(horizontal: false, vertical: true) }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(theme.warning)
            .padding(.horizontal, 11).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: max(4, theme.radius - 6), style: .continuous))
    }
    // CPU and GPU die temperatures (SMC, averaged) plus the macOS thermal state as the throttling indicator.
    var thermals: some View {
        let t = model.thermal
        func celsius(_ value: Double?) -> String { value.map { String(format: "%.0f °C", $0) } ?? "—" }
        func sensors(_ name: String, _ mean: Double?, _ hottest: Double?, _ count: Int) -> String {
            guard let mean, let hottest else { return "\(name): no readable sensors on this Mac." }
            return "\(name): average of \(count) sensor\(count == 1 ? "" : "s") (\(celsius(mean))), hottest \(celsius(hottest))."
        }
        let dot: Color = { switch t.state { case .nominal: return green; case .fair: return muted; case .serious: return theme.warning; default: return .red } }()
        let help = ([t.stateDetail, sensors("CPU", t.cpu, t.cpuHottest, t.cpuSensors), sensors("GPU", t.gpu, t.gpuHottest, t.gpuSensors)]
                    + (t.pressureName.map { ["Thermal pressure: \($0)."] } ?? [])).joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Thermals").font(.system(size: 13, weight: .semibold, design: theme.font)).foregroundStyle(ink)
                Text("CPU and GPU dies").font(.system(size: 10)).foregroundStyle(muted)
                Spacer()
            }
            HStack(alignment: .top, spacing: 12) {
                compactStat("CPU", celsius(t.cpu))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(t.cpu.map { "CPU temperature \(Int($0.rounded())) degrees Celsius" } ?? "CPU temperature unavailable")
                compactStat("GPU", celsius(t.gpu))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(t.gpu.map { "GPU temperature \(Int($0.rounded())) degrees Celsius" } ?? "GPU temperature unavailable")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Throttling").font(.system(size: 10)).foregroundStyle(muted)
                    HStack(spacing: 6) {
                        Circle().fill(dot).frame(width: 7, height: 7)
                        Text(t.stateTitle).font(.system(size: 13, weight: .medium, design: theme.font)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7)
                    }.frame(height: 19)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Thermal state: \(t.stateTitle). \(t.stateDetail)")
            }.padding(.horizontal, 14).padding(.vertical, 12).well(theme)
        }.help(help)
    }
    func detailsGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: columns), alignment: .leading, spacing: 14) {
            compactStat("Voltage", b.voltage.map { String(format: "%.2f V", $0) } ?? "—")
            compactStat("Current", b.current.map { String(format: "%+.0f mA", $0) } ?? "—")
            compactStat("Cycle rating", b.designCycles.map { "\($0)" } ?? "—")
            compactStat("Remaining", capacity(b.remainingCapacity))
            compactStat("Full capacity", capacity(b.fullCapacity))
            compactStat("Design capacity", capacity(b.designCapacity))
        }
    }
    var compactDetailsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { model.detailsOpen = false } } label: { Label("Overview", systemImage: "chevron.left") }.buttonStyle(.plain).foregroundStyle(green).font(.system(size: 12, weight: .semibold))
            Text("Battery details").font(.system(size: 23, weight: .semibold, design: theme.font)).foregroundStyle(ink)
            if let warning { Text(warning).font(.system(size: 11, weight: .medium)).foregroundStyle(theme.warning) }
            if let thermalWarning { Text(thermalWarning).font(.system(size: 11, weight: .medium)).foregroundStyle(theme.warning) }
            vitals
            detailsGrid(columns: 2).padding(14).well(theme)
            Spacer(minLength: 0)
        }
    }
    // Health, temperature and cycles, each with a bar against its own scale.
    var vitals: some View {
        let healthFraction = b.health.map { Double($0) / 100 }
        let tempFraction = b.temperature.map { ($0 - 15) / 30 }
        let cycleFraction: Double? = b.cycles.flatMap { cycles in b.designCycles.map { Double(cycles) / Double(max(1, $0)) } }
        return HStack(alignment: .top, spacing: 14) {
            vital("Health · estimated", b.health.map { "\($0)%" } ?? "—", healthFraction, (b.health ?? 100) < 80 ? theme.warning : green,
                  help: "Full-charge capacity compared with the design capacity, as reported by the battery.")
            vital("Battery temp", b.temperature.map { String(format: "%.1f °C", $0) } ?? "—", tempFraction, (b.temperature ?? 0) > 40 ? theme.warning : theme.system,
                  help: "Bar spans 15–45 °C. Above 40 °C is shown as warm.")
            vital("Cycles", b.cycles.map { "\($0)" } ?? "—", cycleFraction, (cycleFraction ?? 0) > 0.8 ? theme.warning : muted,
                  help: b.designCycles.map { "Bar compares cycles with the \($0)-cycle rating." } ?? "Cycle rating unavailable.")
        }
    }
    func vital(_ title: String, _ value: String, _ fraction: Double?, _ color: Color, help: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 10)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: 17, weight: .semibold, design: theme.font)).monospacedDigit().foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.75)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(muted.opacity(0.15))
                    if let fraction { Capsule().fill(color).frame(width: max(3, geo.size.width * max(0, min(1, fraction)))) }
                }
            }.frame(height: 3)
        }.frame(maxWidth: .infinity, alignment: .leading).help(help)
    }
    func energyModeRow(_ energy: EnergyModeState) -> some View {
        let modes = EnergyMode.order.filter { $0 != .high || energy.supportsHigh }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Energy mode").font(.system(size: 13, weight: .semibold, design: theme.font)).foregroundStyle(ink)
                Text(energy.onBattery ? "on battery" : "on power adapter").font(.system(size: 10)).foregroundStyle(muted)
                Spacer()
                if model.energyModeBusy { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14) }
            }
            HStack(spacing: 0) {
                ForEach(modes) { mode in
                    let selected = energy.mode == mode
                    Button { model.setEnergyMode(mode) } label: {
                        HStack(spacing: 5) { Image(systemName: mode.icon).font(.system(size: 10, weight: .semibold)); Text(mode.title).font(.system(size: 11, weight: selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.8) }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .foregroundStyle(selected ? pale : ink.opacity(0.85))
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: max(3, theme.radius - 7), style: .continuous).fill(green)
                                        .shadow(color: green.opacity(theme.dark ? 0.45 : 0.25), radius: 6, y: 1)
                                        .matchedGeometryEffect(id: "energy-thumb", in: energyThumb)
                                }
                            }
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(model.energyModeBusy)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(selected ? "\(mode.title) is active" : model.energyHelperInstalled ? "Switch to \(mode.title)." : "Switch to \(mode.title). macOS asks for an administrator password.")
                }
            }.padding(3).well(theme, radius: max(4, theme.radius - 4))
                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.78), value: energy.mode)
            if !model.energyModeError.isEmpty { Text(model.energyModeError).font(.system(size: 10)).foregroundStyle(theme.warning) }
            if !model.energyHelperInstalled {
                Button { model.setEnergyHelper(installed: true) } label: {
                    HStack(spacing: 5) { Image(systemName: "key"); Text("Switch without a password: set up once…") }.font(.system(size: 10, weight: .medium)).foregroundStyle(green)
                }.buttonStyle(.plain).disabled(model.energyModeBusy)
                    .help("Asks for your administrator password one time and lets BattMan run only the energy mode commands afterwards.")
            }
        }
    }
    func compactStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(muted)
            Text(value).font(.system(size: 15, weight: .medium, design: theme.font)).monospacedDigit().foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func duration(_ minutes: Int) -> String { "\(minutes / 60 > 0 ? "\(minutes / 60)h " : "")\(minutes % 60)m" }
    func capacity(_ value: Double?) -> String { value.map { String(format: "%.0f mAh", $0) } ?? "—" }
    func openBatterySettings() { if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) } }
    var visibleHistory: [HistorySample] {
        let cutoff = Date().addingTimeInterval(-Double(model.historyPeriod) * 3600)
        let own = model.history.filter { $0.date >= cutoff && $0.date <= Date() }
        let system = model.systemHistory.filter { $0.date >= cutoff && $0.date <= Date() }
        return BatteryModel.mergeHistory(preferred: own, fallback: system)
    }
    var historyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("History period", selection: $model.historyPeriod) {
                Text("24 hours").tag(24); Text("7 days").tag(168); Text("30 days").tag(720)
            }.pickerStyle(.segmented).labelsHidden()
            Picker("History measurement", selection: $model.historyMetric) {
                Text("Battery level").tag("Level"); Text("Power · W").tag("Power")
            }.pickerStyle(.segmented).labelsHidden()
            if model.historyMetric == "Power" {
                PowerTrend(samples: visibleHistory.map(PowerReading.init(history:)), window: Double(model.historyPeriod) * 3600, now: Date(), maxGap: 150)
                    .frame(height: 235).padding(14).well(theme)
            } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Battery level").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                    Spacer()
                    Text(visibleHistory.last.map { "Last: \($0.level)%" } ?? "No readings yet").font(.system(size: 10)).foregroundStyle(muted).monospacedDigit()
                }
                HistoryChart(samples: visibleHistory, hours: model.historyPeriod).frame(height: 164)
                HStack {
                    Text(model.historyPeriod == 24 ? "24 hours ago" : model.historyPeriod == 168 ? "7 days ago" : "30 days ago")
                    Spacer()
                    Text("Now")
                }.font(.system(size: 9)).foregroundStyle(muted).padding(.leading, 30)
                Text("Battery activity · predominant sampled state").font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                HStack(spacing: 13) {
                    historyLegend("Charging", green)
                    historyLegend("Discharging", theme.warning)
                    historyLegend("Mixed / unknown", muted)
                }
            }.padding(14).well(theme)
            }
            if let error = model.historyError {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 10)).foregroundStyle(theme.warning).fixedSize(horizontal: false, vertical: true)
            } else if visibleHistory.count < 2 {
                Text("History has just started. Leave BattMan running to build a picture of charging and battery use.").font(.system(size: 11)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("macOS power log and BattMan samples. Gaps mean no readings were recorded; values may differ from Apple’s 15-minute averages.").font(.system(size: 10)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            Text(model.systemHistoryStatus.isEmpty ? "Stored locally on this Mac · up to 30 days" : model.systemHistoryStatus + " · up to 30 days").font(.system(size: 10)).foregroundStyle(muted)
            Spacer(minLength: 0)
        }
    }
    func historyLegend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 6, height: 6); Text(title).font(.system(size: 9)).foregroundStyle(muted) }
    }
    var settingsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Settings section", selection: $model.settingsSection) { Text("Display").tag("Display"); Text("Animation").tag("Animation"); Text("Notifications").tag("Notifications") }.pickerStyle(.segmented).labelsHidden()
            if model.settingsSection == "Display" {
                VStack(alignment: .leading, spacing: 13) {
                    settingsHeader("Appearance", icon: "paintpalette")
                    HStack {
                        Text("Visual theme").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Visual theme", selection: $model.visualTheme) { ForEach(["Midnight", "Liquid Glass", "Clear Glass", "Expressive", "Aurora", "Ember", "Glacier", "Forest"], id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 160)
                    }
                    HStack {
                        Text("Appearance").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Appearance", selection: $model.appearance) { Text("System").tag("System"); Text("Light").tag("Light"); Text("Dark").tag("Dark") }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
                    }
                    Divider()
                    settingsToggle("Animate power flow", value: $model.animateFlow)
                    HStack {
                        Text("Menu bar").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Menu bar", selection: $model.menuBarText) { Text("Percent").tag("Percentage"); Text("Time").tag("Time"); Text("Icon").tag("Icon only") }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
                    }.help("Time shows runtime at the current draw on battery, or time until full while charging.")
                    settingsToggle("Colour menu bar icon", value: $model.colorMenuIcon)
                    Text("Green while charging, orange on battery (red below 20%), green and orange when the battery helps the adapter.").font(.system(size: 10)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    Text("Sources follows routes. Balance shows direction, Meters highlight active power, and Trend scrolls real readings with time.").font(.system(size: 10)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }.padding(14).well(theme)
            } else if model.settingsSection == "Animation" {
                animationSettings
            } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    settingsHeader("Notifications", icon: "bell.badge")
                    Spacer()
                    Toggle("Enable battery notifications", isOn: $model.alertsEnabled).labelsHidden().accessibilityLabel("Enable battery notifications").toggleStyle(.switch).controlSize(.small).tint(green)
                }
                Text(model.alertsEnabled ? model.notificationStatus : "Off by default · enable to configure warnings")
                    .font(.system(size: 10)).foregroundStyle(muted)
                HStack {
                    Toggle("Low battery", isOn: $model.lowEnabled).font(.system(size: 11)).toggleStyle(.checkbox)
                    Spacer()
                    Stepper("\(model.lowLevel)%", value: $model.lowLevel, in: 5...50, step: 5).font(.system(size: 11)).fixedSize()
                }.disabled(!model.alertsEnabled)
                HStack {
                    Toggle("Charge reminder", isOn: $model.highEnabled).font(.system(size: 11)).toggleStyle(.checkbox)
                    Spacer()
                    Stepper("\(model.highLevel)%", value: $model.highLevel, in: 50...100, step: 5).font(.system(size: 11)).fixedSize()
                }.disabled(!model.alertsEnabled)
                HStack {
                    Toggle("Play notification sound", isOn: $model.alertSound).font(.system(size: 11)).toggleStyle(.checkbox)
                    Spacer()
                    Button("Test notification") { model.sendNotification("BattMan is ready", "Battery notifications are working.") }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(green).disabled(!model.alertsEnabled)
                }.disabled(!model.alertsEnabled)
                Text("Alerts trigger when a threshold is crossed while BattMan is running. Reminders do not control charging.").font(.system(size: 9)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                if model.alertsEnabled && !model.notificationFeedback.isEmpty {
                    Text(model.notificationFeedback).font(.system(size: 9)).foregroundStyle(muted)
                }
                if model.alertsEnabled && model.notificationStatus.contains("blocked") {
                    Button("Open notification settings ↗") { if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) } }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(green)
                }
            }.padding(12).well(theme)
            }
            Spacer(minLength: 0)
        }
    }
    var animationExample: BatterySnapshot {
        var example = BatterySnapshot()
        example.available = true; example.connected = true; example.charging = true
        example.level = 70; example.current = 3000; example.watts = 45
        example.systemWatts = 20; example.adapterInput = 65; example.adapterWatts = 65
        return example
    }
    var supportExample: BatterySnapshot {
        var example = animationExample
        example.charging = false; example.current = -1200; example.watts = 14
        example.adapterInput = 60; example.systemWatts = 74
        return example
    }
    var animationSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Four ways to understand power").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
            Text("Illustrative examples · choose the question that matters to you").font(.system(size: 10)).foregroundStyle(muted)
            ScrollView(.vertical) {
                LazyVStack(spacing: 12) {
                    ForEach(PowerStyle.all, id: \.self) { style in
                        Button { model.flowStyle = style } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(style).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                                    Spacer()
                                    Image(systemName: model.flowStyle == style ? "checkmark.circle.fill" : "circle").foregroundStyle(model.flowStyle == style ? green : muted)
                                }
                                Text(PowerStyle.question(style)).font(.system(size: 11)).foregroundStyle(muted)
                                PowerDiagram(battery: supportExample, style: style, moving: model.flowStyle == style && model.animateFlow && model.popoverVisible && !reduceMotion, reduceMotion: reduceMotion, samples: PowerReading.examples(ending: PowerReading.exampleDate))
                                    .frame(height: 156).allowsHitTesting(false)
                            }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                                .well(theme)
                                .overlay(RoundedRectangle(cornerRadius: theme.radius).stroke(model.flowStyle == style ? green : .clear, lineWidth: 1.5))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(style + ". " + PowerStyle.question(style)).accessibilityValue(model.flowStyle == style ? "Selected" : "Not selected")
                    }
                }.padding(.vertical, 2)
            }
            Text(!model.animateFlow || reduceMotion ? "Motion is off. All readings remain visible." : "Motion follows power direction, activity and elapsed time.").font(.system(size: 10)).foregroundStyle(muted)
        }
    }
    func settingsHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).foregroundStyle(green); Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(muted) }
    }
    func settingsToggle(_ title: String, value: Binding<Bool>) -> some View {
        HStack { Text(title).font(.system(size: 11)).foregroundStyle(ink); Spacer(); Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(green) }
    }

}

// The header logo: the bundled app icon, so it always matches Assets/BattMan-icon.png.
// The drawn emblem is only a fallback for a binary run outside its app bundle.
struct SmallBattManLogo: View {
    static let bundledIcon: NSImage? = Bundle.main.url(forResource: "BattMan-icon", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    var body: some View {
        if let icon = Self.bundledIcon {
            Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).accessibilityLabel("BattMan logo")
        } else {
            drawnEmblem
        }
    }
    var drawnEmblem: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.04, green: 0.10, blue: 0.18))
            BatWings().fill(Color(red: 0.32, green: 0.89, blue: 0.72))
            RoundedRectangle(cornerRadius: 2.5).fill(Color(red: 0.06, green: 0.17, blue: 0.22)).frame(width: 9, height: 13).overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Color(red: 0.37, green: 0.95, blue: 0.76), lineWidth: 1.2))
            Image(systemName: "bolt.fill").font(.system(size: 8, weight: .black)).foregroundStyle(Color(red: 0.52, green: 1, blue: 0.82))
        }.accessibilityLabel("BattMan logo")
    }
}
struct BatWings: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.width * 0.50, y: rect.height * 0.27))
        p.addLine(to: CGPoint(x: rect.width * 0.40, y: rect.height * 0.18))
        p.addLine(to: CGPoint(x: rect.width * 0.34, y: rect.height * 0.34))
        p.addLine(to: CGPoint(x: rect.width * 0.10, y: rect.height * 0.28))
        p.addLine(to: CGPoint(x: rect.width * 0.16, y: rect.height * 0.66))
        p.addQuadCurve(to: CGPoint(x: rect.width * 0.34, y: rect.height * 0.69), control: CGPoint(x: rect.width * 0.24, y: rect.height * 0.48))
        p.addLine(to: CGPoint(x: rect.width * 0.50, y: rect.height * 0.62))
        p.addLine(to: CGPoint(x: rect.width * 0.66, y: rect.height * 0.69))
        p.addQuadCurve(to: CGPoint(x: rect.width * 0.84, y: rect.height * 0.66), control: CGPoint(x: rect.width * 0.76, y: rect.height * 0.48))
        p.addLine(to: CGPoint(x: rect.width * 0.90, y: rect.height * 0.28))
        p.addLine(to: CGPoint(x: rect.width * 0.66, y: rect.height * 0.34))
        p.addLine(to: CGPoint(x: rect.width * 0.60, y: rect.height * 0.18))
        p.closeSubpath()
        return p
    }
}

// Adapter input is a reported measurement, distinct from the adapter rating.
struct PowerSection: View {
    let battery: BatterySnapshot
    let samples: [PowerReading]
    let animate: Bool
    @Binding var style: String
    @Namespace private var styleThumb
    @Environment(\.battTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.powerReduceMotion) private var previewReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
    var ink: Color { theme.ink }; var muted: Color { theme.muted }; var green: Color { theme.accent }
    private var draining: Bool { (battery.current ?? 0) < -50 }
    static func icon(_ style: String) -> String {
        switch style { case "Streams": return "water.waves"; case "Balance": return "plusminus"; case "Meters": return "chart.bar.fill"; case "Trend": return "waveform.path.ecg"; default: return "point.3.connected.trianglepath.dotted" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text("Power").font(.system(size: 13, weight: .semibold, design: theme.font)).foregroundStyle(ink)
                if draining && battery.connected {
                    Label("Battery assisting", systemImage: "battery.25.bolt").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.warning).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach(PowerStyle.all, id: \.self) { option in
                        Button { withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { style = option } } label: {
                            Image(systemName: Self.icon(option)).font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(style == option ? theme.background : muted)
                                .frame(width: 24, height: 20)
                                .background {
                                    if style == option { Capsule().fill(green).matchedGeometryEffect(id: "style-thumb", in: styleThumb) }
                                }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(option + ": " + PowerStyle.question(option))
                            .accessibilityLabel(option).accessibilityAddTraits(style == option ? .isSelected : [])
                    }
                }.padding(2).well(theme, radius: 12)
            }.padding(.bottom, 12)
            HStack(alignment: .top, spacing: 10) {
                reading(!battery.available || battery.connected ? "Adapter" : "Unplugged", battery.connected ? battery.adapterInput : nil, "powerplug", muted,
                        battery.connected ? (battery.adapterWatts.map { String(format: "%.0f W rated", $0) } ?? "Rating unavailable") : "No adapter")
                reading(!battery.available || battery.current == nil ? "Battery" : draining ? "From battery" : battery.charging ? "To battery" : "Battery", battery.watts, "battery.100.bolt", draining ? theme.warning : green,
                        draining ? "Supplying power" : battery.charging ? "Charging" : "Idle")
                reading("Mac", battery.systemWatts, "laptopcomputer", theme.system, "System draw")
            }
            PowerDiagram(battery: battery, style: style, moving: animate && !reduceMotion, reduceMotion: reduceMotion, samples: samples)
                .frame(height: 156).padding(.horizontal, 10).padding(.vertical, 8)
                .well(theme)
                .padding(.top, 12)
                .id(style).transition(.opacity)
            HStack(spacing: 5) {
                Circle().fill(battery.available ? green : muted).frame(width: 4, height: 4)
                Text(battery.updatedAt.map { "Updated " + $0.formatted(date: .omitted, time: .standard) } ?? "Readings unavailable")
                Spacer()
                Text(battery.available ? "Live readings · every 5 s" : "Watts")
            }.font(.system(size: 9)).foregroundStyle(muted).monospacedDigit().padding(.top, 8)
        }
    }
    func reading(_ title: String, _ value: Double?, _ icon: String, _ color: Color, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
                Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.map { String(format: "%.1f", $0) } ?? "—").font(.system(size: 19, weight: .semibold, design: theme.font)).monospacedDigit().foregroundStyle(ink)
                    .numericTransition().animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: value)
                Text("W").font(.system(size: 10)).foregroundStyle(muted)
            }.lineLimit(1).minimumScaleFactor(0.7)
            Text(subtitle).font(.system(size: 9)).foregroundStyle(muted.opacity(0.85)).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)
            .overlay(alignment: .leading) { Capsule().fill(color.opacity(0.8)).frame(width: 2) }
            .accessibilityElement(children: .combine)
    }
}

// The battery itself: a cell whose fluid holds the charge. The level number sits inside and
// inverts where the fluid covers it. While charging the fluid front ripples and sparks drift in.
struct BatteryCell: View {
    let level: Double?
    let charging: Bool
    let low: Bool
    let animate: Bool
    let visible: Bool
    var marks: [Double] = []
    var draining = false
    @Environment(\.battTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.powerReduceMotion) private var previewReduceMotion
    @Environment(\.powerPreviewTime) private var previewTime
    @State private var shown: Double = 0
    @State private var opened = false
    @State private var splashAt: Date?
    @State private var ripples: [CellRipple] = []
    private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
    private var target: Double { max(0, min(1, level ?? 0)) }
    private var still: Bool { reduceMotion || previewTime != nil }
    private var fluid: Color { low ? theme.warning : theme.accent }
    var body: some View {
        let radius = min(22, max(7, theme.radius + 2))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The liquid always lives a little while the panel is open; charging and draining add their own motion.
        let moving = animate && !reduceMotion && level != nil
        VStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(theme.ink.opacity(theme.dark ? 0.22 : 0.18)).frame(width: 30, height: 6)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(moving || splashAt != nil || !ripples.isEmpty) || previewTime != nil)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let time = moving ? (previewTime ?? now) : 0
                let fill = still || !opened ? target : shown
                let since = splashAt.map { timeline.date.timeIntervalSince($0) } ?? 99
                let splash = still ? 0 : CGFloat(max(0, 9 * exp(-since * 2.6) * cos(since * 9)))
                let speed = charging ? 2.4 : draining ? 1.6 : 1.1
                let calm: CGFloat = moving ? (charging ? 3.4 : 2.4) : 1.8
                let amplitude = calm + abs(splash)
                let phase = time * speed + (since < 3 ? since * 6 : 0)
                let waves = ripples.map { (x: $0.point.x, age: timeline.date.timeIntervalSince($0.at)) }.filter { $0.age < 2.4 }
                ZStack {
                    shape.fill(theme.glass ? Color.white.opacity(theme.dark ? 0.06 : 0.35) : theme.dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05))
                    if level != nil {
                        // A second, offset surface behind the first gives the liquid depth.
                        FluidShape(fill: fill, phase: phase * 0.75 + 2, amplitude: amplitude * 0.8, tilt: splash * 0.5, ripples: waves.map { ($0.x, $0.age + 0.08) })
                            .fill(fluid.opacity(0.35))
                        FluidShape(fill: fill, phase: phase, amplitude: amplitude, tilt: -splash, ripples: waves)
                            .fill(LinearGradient(colors: [fluid, fluid.opacity(theme.dark ? 0.6 : 0.75)], startPoint: .top, endPoint: .bottom))
                        if moving {
                            Canvas { context, size in
                                let surface = size.height * (1 - fill)
                                let depth = size.height - surface
                                // Caustic light: soft bands drifting through the liquid.
                                for band in 0..<2 {
                                    let x = (time * 0.12 + Double(band) * 0.5).truncatingRemainder(dividingBy: 1) * (size.width + 60) - 30
                                    let rect = CGRect(x: x - 14, y: surface, width: 28, height: depth)
                                    context.fill(Path(rect), with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(theme.dark ? 0.10 : 0.16), .white.opacity(0)]), startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)))
                                }
                                // Rings spread from where the liquid was touched.
                                for ripple in ripples {
                                    let age = timeline.date.timeIntervalSince(ripple.at)
                                    guard age < 1.4, ripple.point.y > surface else { continue }
                                    let r = 4 + age * 46
                                    let alpha = max(0, 1 - age / 1.4) * 0.7
                                    context.stroke(Path(ellipseIn: CGRect(x: ripple.point.x - r, y: ripple.point.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(alpha)), lineWidth: 1.2)
                                    let inner = r * 0.55
                                    context.stroke(Path(ellipseIn: CGRect(x: ripple.point.x - inner, y: ripple.point.y - inner, width: inner * 2, height: inner * 2)), with: .color(.white.opacity(alpha * 0.5)), lineWidth: 0.8)
                                }
                                if charging {
                                    // Bubbles rise to the surface while energy flows in.
                                    for i in 0..<12 {
                                        let seed = Double(i) * 0.618
                                        let progress = (time * (0.22 + 0.06 * Double(i % 3)) + seed).truncatingRemainder(dividingBy: 1)
                                        let y = size.height - depth * progress
                                        let x = size.width * (0.15 + 0.7 * ((seed * 7.3).truncatingRemainder(dividingBy: 1))) + sin(time * 2.2 + seed * 9) * 3
                                        let r = 1.3 + Double(i % 3) * 0.8
                                        context.stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(sin(progress * .pi) * 0.8)), lineWidth: 0.9)
                                    }
                                } else if draining {
                                    // Specks sink slowly towards the bottom while energy flows out.
                                    for i in 0..<9 {
                                        let seed = Double(i) * 0.618
                                        let progress = (time * (0.07 + 0.025 * Double(i % 3)) + seed).truncatingRemainder(dividingBy: 1)
                                        let y = surface + 6 + (depth - 6) * progress
                                        let x = size.width * (0.12 + 0.76 * ((seed * 5.1).truncatingRemainder(dividingBy: 1))) + sin(time * 0.8 + seed * 7) * 2
                                        let r = 0.9 + Double(i % 3) * 0.5
                                        context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(sin(progress * .pi) * 0.55)))
                                    }
                                } else {
                                    // Resting: a few slow motes drift in the liquid.
                                    for i in 0..<5 {
                                        let seed = Double(i) * 0.618
                                        let x = size.width * (0.2 + 0.6 * ((seed * 3.7).truncatingRemainder(dividingBy: 1))) + sin(time * 0.5 + seed * 5) * 6
                                        let y = surface + depth * (0.25 + 0.6 * ((seed * 9.1).truncatingRemainder(dividingBy: 1))) + cos(time * 0.4 + seed * 3) * 5
                                        context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(.white.opacity(0.35)))
                                    }
                                }
                            }.mask(FluidShape(fill: fill, phase: phase, amplitude: amplitude, tilt: -splash, ripples: waves))
                        }
                        // Specular sheen on the glass, on top of the liquid.
                        shape.fill(LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.16 : 0.3), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.35, y: 0.5)))
                    }
                    GeometryReader { geo in
                        ForEach(marks, id: \.self) { mark in
                            HStack { Capsule().frame(width: 9, height: 2); Spacer(); Capsule().frame(width: 9, height: 2) }
                                .foregroundStyle(theme.ink.opacity(0.4)).padding(.horizontal, 5)
                                .frame(width: geo.size.width).position(x: geo.size.width / 2, y: geo.size.height * (1 - mark))
                                .help("Notification threshold: \(Int(mark * 100))%")
                        }
                    }
                    if charging && level != nil {
                        let pulse = moving ? 0.5 + 0.5 * sin(time * 2.6) : 1
                        Image(systemName: "bolt.fill").font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.75 + 0.2 * pulse))
                            .scaleEffect(1 + 0.08 * pulse)
                            .shadow(color: fluid.opacity(0.4 + 0.4 * pulse), radius: 4 + 4 * pulse)
                    }
                }
                .contentShape(shape)
                .onTapGesture(coordinateSpace: .local) { point in touch(point) }
                .clipShape(shape)
                .overlay(shape.strokeBorder(theme.glass
                    ? LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.45 : 0.95), Color.white.opacity(theme.dark ? 0.08 : 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [theme.ink.opacity(theme.dark ? 0.18 : 0.14), theme.ink.opacity(theme.dark ? 0.06 : 0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                .shadow(color: level == nil ? .clear : fluid.opacity(theme.dark ? 0.2 * fill + 0.06 : 0.1), radius: 14, y: 3)
            }
            .help("Click the liquid to make a wave")
        }
        .onAppear { reveal() }
        .onChange(of: visible) { now in if now { reveal() } }
        .onChange(of: target) { value in withAnimation(still ? nil : .easeInOut(duration: 0.6)) { shown = value }; slosh() }
    }
    // A touch adds a wave on top of whatever the liquid is already doing.
    private func touch(_ point: CGPoint) {
        guard !still, level != nil else { return }
        let now = Date()
        ripples = ripples.filter { now.timeIntervalSince($0.at) < 2.4 }.suffix(6) + [CellRipple(point: point, at: now)]
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { ripples.removeAll { Date().timeIntervalSince($0.at) >= 2.4 } }
    }
    private func slosh() {
        guard !still, animate || visible, level != nil else { return }
        let start = Date()
        splashAt = start
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { if splashAt == start { splashAt = nil } }
    }
    // One orchestrated moment: the liquid pours in and settles when the panel opens.
    private func reveal() {
        guard !still, visible else { opened = true; shown = target; return }
        shown = 0; opened = true
        withAnimation(.spring(response: 1.0, dampingFraction: 0.8).delay(0.05)) { shown = target }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { slosh() }
    }
}
struct CellRipple { let point: CGPoint; let at: Date }
// Liquid filled from the bottom up to `fill`, with a waving surface that can tilt when sloshed.
struct FluidShape: Shape {
    var fill: Double
    var phase: Double
    var amplitude: CGFloat
    var tilt: CGFloat = 0
    var ripples: [(x: CGFloat, age: Double)] = []
    var animatableData: Double { get { fill } set { fill = newValue } }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let height = rect.height * CGFloat(max(0, min(1, fill)))
        guard height > 0.5 else { return path }
        let surface = rect.height - height
        let amp = fill >= 0.995 ? 0 : min(amplitude, height)
        path.move(to: CGPoint(x: 0, y: rect.height))
        let steps = ripples.isEmpty ? 28 : 48
        for i in 0...steps {
            let u = CGFloat(i) / CGFloat(steps)
            let x = rect.width * u
            var y = surface + amp * CGFloat(sin(Double(u) * .pi * 2.2 + phase)) + tilt * (u - 0.5) * 2
            for ripple in ripples {
                // A dip where it was touched that travels outwards as a fading wave packet.
                // Mirrored sources bounce the wave off the walls of the cell.
                for (source, gain) in [(ripple.x, 1.0), (-ripple.x, 0.6), (2 * rect.width - ripple.x, 0.6)] {
                    let distance = Double(abs(x - source))
                    let front = ripple.age * 62
                    let packet = exp(-pow((distance - front) / 16, 2)) + (gain == 1 ? exp(-pow(distance / 11, 2)) * exp(-ripple.age * 5) : 0)
                    y += CGFloat(gain * 5.5 * exp(-ripple.age * 1.4) * packet * sin(distance * 0.22 - ripple.age * 10))
                }
            }
            path.addLine(to: CGPoint(x: x, y: min(rect.height, max(0, y))))
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

// Recessed surface: darker top edge, lit bottom edge, so content reads as set into the panel.
struct Well: ViewModifier {
    let theme: BattTheme
    var radius: CGFloat? = nil
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? theme.radius, style: .continuous)
        if theme.glass {
            content
                .background(shape.fill(Color.white.opacity(theme.clear ? (theme.dark ? 0.05 : 0.28) : (theme.dark ? 0.07 : 0.5))))
                // Lens-like rim: bright top-left edge, a faint inner glow along the top, a dimmer bottom-right edge.
                .background(shape.fill(LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.10 : 0.35), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.5 : 1), Color.white.opacity(theme.dark ? 0.04 : 0.3), Color.white.opacity(theme.dark ? 0.18 : 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: .black.opacity(theme.dark ? 0.25 : 0.07), radius: 10, y: 4)
        } else {
            recessed(content, shape)
        }
    }
    func recessed(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content
            .background(shape.fill(theme.dark ? Color.black.opacity(0.24) : theme.surface.opacity(0.75)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color.black.opacity(theme.dark ? 0.4 : 0.09), Color.white.opacity(theme.dark ? 0.07 : 0.9)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}
extension View {
    func well(_ theme: BattTheme, radius: CGFloat? = nil) -> some View { modifier(Well(theme: theme, radius: radius)) }
}
struct HistoryChart: View {
    let samples: [HistorySample]
    let hours: Int
    @Environment(\.battTheme) private var theme
    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 30, right: CGFloat = 4, top: CGFloat = 8, bottom: CGFloat = 24
            let width = max(1, size.width - left - right), height = max(1, size.height - top - bottom)
            let now = Date(), start = now.addingTimeInterval(-Double(hours) * 3600)
            for value in [0, 50, 100] {
                let y = top + height * (1 - CGFloat(value) / 100)
                var line = Path(); line.move(to: CGPoint(x: left, y: y)); line.addLine(to: CGPoint(x: left + width, y: y))
                context.stroke(line, with: .color(theme.muted.opacity(0.20)), lineWidth: 1)
                context.draw(Text("\(value)%").font(.system(size: 9)).foregroundColor(theme.muted), at: CGPoint(x: left - 5, y: y), anchor: .trailing)
            }
            let strideSize = max(1, samples.count / 500)
            let selected = samples.indices.filter { $0 % strideSize == 0 || $0 == samples.count - 1 }
            func point(_ sample: HistorySample) -> CGPoint {
                CGPoint(x: left + width * CGFloat(sample.date.timeIntervalSince(start) / Double(hours * 3600)), y: top + height * (1 - CGFloat(sample.level) / 100))
            }
            if selected.count == 1, let index = selected.first {
                let p = point(samples[index])
                context.fill(Path(ellipseIn: CGRect(x: p.x-3, y: p.y-3, width: 6, height: 6)), with: .color(theme.accent))
            }
            if selected.count >= 2 {
                for index in 1..<selected.count {
                    let leftIndex = selected[index - 1], rightIndex = selected[index]
                    let before = samples[leftIndex], after = samples[rightIndex]
                    let hasGap = (leftIndex + 1...rightIndex).contains {
                        let current = samples[$0], previous = samples[$0 - 1]
                        let limit: TimeInterval = current.source == "macOS summary" || previous.source == "macOS summary" ? 900 : 150
                        return current.date.timeIntervalSince(previous.date) > limit
                    }
                    guard !hasGap else { continue }
                    var segment = Path(); segment.move(to: point(before)); segment.addLine(to: point(after))
                    context.stroke(segment, with: .color(theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            // Activity is grouped into 96 time buckets; empty buckets remain gaps.
            let binCount = 96
            var buckets = Array(repeating: [0, 0, 0], count: binCount)
            for sample in samples {
                let position = sample.date.timeIntervalSince(start) / Double(hours * 3600)
                guard position >= 0, position <= 1 else { continue }
                let bin = min(binCount - 1, max(0, Int(position * Double(binCount))))
                let power = sample.batteryWatts
                let charging = sample.state == "charging" || (sample.state == nil && (power ?? 0) > 0.5)
                let discharging = sample.state == "discharging" || (sample.state == nil && (power ?? 0) < -0.5)
                buckets[bin][charging ? 0 : discharging ? 1 : 2] += 1
            }
            let step = width / CGFloat(binCount)
            for (index, counts) in buckets.enumerated() {
                let total = counts.reduce(0, +)
                guard total > 0 else { continue }
                let color: Color
                if counts[0] * 2 > total { color = theme.accent }
                else if counts[1] * 2 > total { color = theme.warning }
                else { color = theme.muted.opacity(0.55) }
                let rect = CGRect(x: left + CGFloat(index) * step, y: size.height - 8, width: max(0.5, step - 0.5), height: 4)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
            }
        }.accessibilityLabel("Battery charge level over the last \(hours) hours, \(samples.count) recorded samples. The activity strip shows the predominant sampled state in each time interval; blank intervals have no samples. Gaps in the charge line show missing data.")
    }
}

// Width encodes relative measured wattage; motion indicates direction only.
struct PowerDiagram: View {
    let battery: BatterySnapshot
    let style: String
    let moving: Bool
    let reduceMotion: Bool
    var samples: [PowerReading] = []
    @Environment(\.battTheme) private var theme
    var body: some View {
        Group {
            switch style {
            case "Streams": PowerStreams(battery: battery, moving: moving && !reduceMotion)
            case "Balance": BatteryBalance(battery: battery, animate: moving && !reduceMotion)
            case "Meters": PowerMeters(battery: battery, animate: moving && !reduceMotion)
            case "Trend": PowerTrend(samples: samples, window: 60, now: samples.last?.date ?? battery.updatedAt ?? Date(), maxGap: 15, animate: moving && !reduceMotion)
            default: SourceTopology(battery: battery, moving: moving && !reduceMotion)
            }
        }
    }
}
struct PowerReduceMotionKey: EnvironmentKey { static let defaultValue = false }
struct PowerPreviewTimeKey: EnvironmentKey { static let defaultValue: TimeInterval? = nil }
extension EnvironmentValues {
    var powerReduceMotion: Bool { get { self[PowerReduceMotionKey.self] } set { self[PowerReduceMotionKey.self] = newValue } }
    var powerPreviewTime: TimeInterval? { get { self[PowerPreviewTimeKey.self] } set { self[PowerPreviewTimeKey.self] = newValue } }
}
struct PowerMotionCanvas: View {
    let moving: Bool
    let draw: (inout GraphicsContext, CGSize, TimeInterval) -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.powerReduceMotion) private var previewReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
    @Environment(\.powerPreviewTime) private var previewTime
    var body: some View {
        TimelineView(.animation(minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 30 : 1.0 / 60, paused: !moving || reduceMotion || previewTime != nil)) { timeline in
            Canvas { context, size in
                draw(&context, size, moving && !reduceMotion ? (previewTime ?? timeline.date.timeIntervalSinceReferenceDate) : 0)
            }
        }.accessibilityHidden(true)
    }
}

// Quiet glass-like card: top-lit fill, hairline highlight edge, soft depth.
struct PremiumCard: ViewModifier {
    let theme: BattTheme
    var fill: Double = 1
    var glow: Color? = nil
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(theme.surface.opacity(fill))
                    shape.fill(LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.055 : 0.5), .clear], startPoint: .top, endPoint: .center))
                    if let glow {
                        shape.fill(RadialGradient(colors: [glow.opacity(theme.dark ? 0.16 : 0.10), .clear], center: .trailing, startRadius: 10, endRadius: 190))
                    }
                }
            }
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.11 : 0.9), (theme.dark ? Color.white : Color.black).opacity(theme.dark ? 0.02 : 0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(theme.dark ? 0.28 : 0.06), radius: 10, y: 4)
    }
}
extension View {
    func premiumCard(_ theme: BattTheme, fill: Double = 1, glow: Color? = nil) -> some View { modifier(PremiumCard(theme: theme, fill: fill, glow: glow)) }
}

// Panel background: theme base with a faint accent bloom from the top edge.
struct PanelBackdrop: View {
    let theme: BattTheme
    var body: some View {
        ZStack {
            if theme.glass && !BattTheme.solidGlass {
                // macOS 26 draws the popover itself as Liquid Glass. Let it through: only a faint tint
                // (none for Clear Glass) and a soft top light, so what is behind the panel stays visible.
                theme.background.opacity(theme.clear ? 0 : (theme.dark ? 0.12 : 0.10))
                LinearGradient(colors: [Color.white.opacity(theme.dark ? 0.05 : 0.18), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
            } else {
                theme.background
            }
            RadialGradient(colors: [theme.accent.opacity(theme.dark ? 0.10 : 0.07), .clear], center: UnitPoint(x: 0.25, y: 0), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [theme.system.opacity(theme.dark ? 0.07 : 0.05), .clear], center: UnitPoint(x: 1, y: 0.45), startRadius: 0, endRadius: 280)
        }
    }
}

// Streams: a live Sankey diagram. Each measured route is a ribbon whose width follows its watts;
// light runs along lanes inside the ribbon at a speed that also follows the watts.
struct PowerStreams: View {
    let battery: BatterySnapshot
    let moving: Bool
    @Environment(\.battTheme) private var theme
    struct Node { let id: String; let title: String; let watts: Double; let color: Color }
    struct Link { let from: String; let to: String; let watts: Double }
    private var draining: Bool { battery.available && (battery.current ?? 0) < -50 }
    private var charging: Bool { battery.available && battery.charging && (battery.current ?? 0) > 50 }
    private var batteryColor: Color { draining && battery.connected ? theme.warning : theme.accent }
    var links: [Link] {
        guard battery.available else { return [] }
        let adapter = battery.connected ? max(0, battery.adapterInput ?? 0) : 0
        let toBattery = charging ? max(0, battery.watts ?? 0) : 0
        let fromBattery = draining ? max(0, battery.watts ?? 0) : 0
        let system = max(0, battery.systemWatts ?? 0)
        let adapterToMac = min(max(0, adapter - toBattery), system > 0 ? system : adapter)
        return [Link(from: "adapter", to: "battery-in", watts: min(toBattery, adapter > 0 ? adapter : toBattery)),
                Link(from: "adapter", to: "mac", watts: adapterToMac),
                Link(from: "battery-out", to: "mac", watts: fromBattery)].filter { $0.watts > 0.05 }
    }
    var body: some View {
        let links = self.links
        let active = !links.isEmpty
        PowerMotionCanvas(moving: moving && active) { context, size, time in
            draw(&context, size: size, time: time, links: links)
        }
        .overlay {
            if !active {
                VStack(spacing: 6) {
                    Image(systemName: "water.waves").font(.system(size: 20, weight: .medium)).foregroundStyle(theme.muted.opacity(0.6))
                    Text(battery.available ? "No power is flowing" : "Readings unavailable").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.muted)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(links.isEmpty ? "No power flowing" : links.map { "\(title($0.from)) to \(title($0.to)): \(String(format: "%.1f", $0.watts)) watts" }.joined(separator: ", "))
    }
    func title(_ id: String) -> String {
        switch id { case "adapter": return "Adapter"; case "battery-in": return "Battery"; case "battery-out": return "Battery"; default: return "Mac" }
    }
    func color(_ id: String) -> Color {
        switch id { case "adapter": return theme.system; case "battery-in", "battery-out": return batteryColor; default: return theme.dark ? theme.ink : theme.ink.opacity(0.75) }
    }
    func draw(_ context: inout GraphicsContext, size: CGSize, time: TimeInterval, links: [Link]) {
        guard !links.isEmpty else { return }
        let labelWidth: CGFloat = 62, nodeWidth: CGFloat = 7, gap: CGFloat = 22, pad: CGFloat = 12
        let leftX = labelWidth + 6, rightX = size.width - labelWidth - 6 - nodeWidth
        let sources = ["adapter", "battery-out"].filter { id in links.contains { $0.from == id } }
        let targets = ["battery-in", "mac"].filter { id in links.contains { $0.to == id } }
        func total(_ id: String, outgoing: Bool) -> Double { links.filter { (outgoing ? $0.from : $0.to) == id }.reduce(0) { $0 + $1.watts } }
        let leftSum = sources.reduce(0) { $0 + total($1, outgoing: true) }
        let rightSum = targets.reduce(0) { $0 + total($1, outgoing: false) }
        let usable = size.height - pad * 2 - gap * CGFloat(max(sources.count, targets.count) - 1)
        let scale = usable / CGFloat(max(leftSum, rightSum, 1))
        // Sources sit close together, targets spread apart, so the ribbons sweep instead of running flat.
        func stack(_ ids: [String], outgoing: Bool) -> [String: CGRect] {
            let gap = outgoing ? gap * 0.35 : gap
            let heights = ids.map { max(4, CGFloat(total($0, outgoing: outgoing)) * scale) }
            var y = (size.height - heights.reduce(0, +) - gap * CGFloat(ids.count - 1)) / 2
            var out: [String: CGRect] = [:]
            for (id, height) in zip(ids, heights) { out[id] = CGRect(x: outgoing ? leftX : rightX, y: y, width: nodeWidth, height: height); y += height + gap }
            return out
        }
        let left = stack(sources, outgoing: true), right = stack(targets, outgoing: false)
        var leftCursor = left.mapValues { $0.minY }, rightCursor = right.mapValues { $0.minY }
        let glow = theme.dark
        // Ribbons first, so nodes sit on top.
        for (index, link) in links.enumerated() {
            guard let a = left[link.from], let b = right[link.to] else { continue }
            let width0 = max(3, CGFloat(link.watts) * scale * (a.height / max(1, CGFloat(total(link.from, outgoing: true)) * scale)))
            let width1 = max(3, CGFloat(link.watts) * scale * (b.height / max(1, CGFloat(total(link.to, outgoing: false)) * scale)))
            let y0 = leftCursor[link.from]!, y1 = rightCursor[link.to]!
            leftCursor[link.from] = y0 + width0; rightCursor[link.to] = y1 + width1
            let x0 = a.maxX, x1 = b.minX, mid = (x0 + x1) / 2
            func edge(_ f: CGFloat) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
                let s = CGPoint(x: x0, y: y0 + width0 * f), e = CGPoint(x: x1, y: y1 + width1 * f)
                return (s, CGPoint(x: mid, y: s.y), CGPoint(x: mid, y: e.y), e)
            }
            var ribbon = Path()
            let top = edge(0), bottom = edge(1)
            ribbon.move(to: top.0); ribbon.addCurve(to: top.3, control1: top.1, control2: top.2)
            ribbon.addLine(to: bottom.3); ribbon.addCurve(to: bottom.0, control1: bottom.2, control2: bottom.1); ribbon.closeSubpath()
            let from = color(link.from), to = color(link.to)
            context.fill(ribbon, with: .linearGradient(Gradient(colors: [from.opacity(glow ? 0.42 : 0.32), to.opacity(glow ? 0.28 : 0.22)]), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)))
            context.stroke(ribbon, with: .linearGradient(Gradient(colors: [from.opacity(0.55), to.opacity(0.3)]), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)), lineWidth: 0.6)
            var inner = context
            inner.clip(to: ribbon)
            if glow { inner.blendMode = .plusLighter }
            let length = Double(max(1, x1 - x0))
            let speed = 22 + link.watts * 1.3
            // Soft waves of light travel through the whole ribbon.
            var stops: [Gradient.Stop] = [.init(color: .clear, location: 0)]
            let waves = 3
            let offsets = (0..<waves).map { k in ((time * speed / length) * 0.5 + Double(k) / Double(waves) + Double(index) * 0.17).truncatingRemainder(dividingBy: 1) }.sorted()
            for o in offsets {
                stops.append(.init(color: .clear, location: max(0, o - 0.09)))
                stops.append(.init(color: Color.white.opacity(glow ? 0.16 : 0.28), location: o))
                stops.append(.init(color: .clear, location: min(1, o + 0.09)))
            }
            stops.append(.init(color: .clear, location: 1))
            inner.fill(ribbon, with: .linearGradient(Gradient(stops: stops.sorted { $0.location < $1.location }), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)))
            // A few long, fine streaks follow the current.
            let lanes = max(2, min(4, Int((width0 + width1) / 2 / 9)))
            for lane in 0..<lanes {
                let f = (CGFloat(lane) + 0.5) / CGFloat(lanes)
                let curve = edge(f)
                var path = Path(); path.move(to: curve.0); path.addCurve(to: curve.3, control1: curve.1, control2: curve.2)
                let seed = Double(lane) * 13.7 + Double(index) * 5.3
                let dash: [CGFloat] = [CGFloat(26 + seed.truncatingRemainder(dividingBy: 16)), CGFloat(70 + (seed * 3.1).truncatingRemainder(dividingBy: 60))]
                let phase = CGFloat(-(time * speed * (0.9 + 0.25 * sin(seed))) - seed * 11)
                inner.stroke(path, with: .linearGradient(Gradient(colors: [from.opacity(0.85), to.opacity(0.85)]), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)),
                             style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: dash, dashPhase: phase))
                inner.stroke(path, with: .color(.white.opacity(glow ? 0.5 : 0.7)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round, dash: dash, dashPhase: phase))
            }
            // Bright motes riding the stream, more of them for more watts.
            let motes = 2 + Int(min(10, link.watts / 5))
            for m in 0..<motes {
                let seed = Double(m) * 0.618 + Double(index) * 0.29
                let t = CGFloat((time * speed / Double(max(1, x1 - x0)) * 0.9 + seed).truncatingRemainder(dividingBy: 1))
                let f = CGFloat(0.15 + 0.7 * ((seed * 7.1).truncatingRemainder(dividingBy: 1)))
                let curve = edge(f)
                let u = 1 - t
                let p = CGPoint(x: u * u * u * curve.0.x + 3 * u * u * t * curve.1.x + 3 * u * t * t * curve.2.x + t * t * t * curve.3.x,
                                y: u * u * u * curve.0.y + 3 * u * u * t * curve.1.y + 3 * u * t * t * curve.2.y + t * t * t * curve.3.y)
                let fade = sin(Double(t) * .pi)
                let r: CGFloat = 5
                inner.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                           with: .radialGradient(Gradient(colors: [Color.white.opacity(0.75 * fade), (t < 0.5 ? from : to).opacity(0.4 * fade), .clear]), center: p, startRadius: 0, endRadius: r))
            }
        }
        // Nodes with a soft glow that breathes with the flow.
        func node(_ id: String, _ rect: CGRect, watts: Double, share: Double?, leftSide: Bool) {
            let c = color(id)
            let breathe = 0.5 + 0.5 * sin(time * 1.8 + (leftSide ? 0 : 1.3))
            let halo = rect.insetBy(dx: -6 - 2 * breathe, dy: -6 - 2 * breathe)
            context.fill(Path(roundedRect: halo, cornerRadius: halo.width / 2), with: .color(c.opacity(glow ? 0.10 + 0.06 * breathe : 0.06)))
            context.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .linearGradient(Gradient(colors: [c, c.opacity(0.7)]), startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
            let x = leftSide ? rect.minX - 8 : rect.maxX + 8
            let anchorTitle: UnitPoint = leftSide ? .bottomTrailing : .bottomLeading
            let anchorValue: UnitPoint = leftSide ? .topTrailing : .topLeading
            context.draw(Text(title(id) + (share.map { String(format: " · %.0f%%", $0 * 100) } ?? "")).font(.system(size: 9, weight: .medium)).foregroundColor(theme.muted), at: CGPoint(x: x, y: rect.midY - 1), anchor: anchorTitle)
            context.draw(Text(String(format: "%.1f W", watts)).font(.system(size: 12, weight: .semibold, design: theme.font)).foregroundColor(theme.ink), at: CGPoint(x: x, y: rect.midY + 1), anchor: anchorValue)
        }
        for id in sources { node(id, left[id]!, watts: total(id, outgoing: true), share: nil, leftSide: true) }
        for id in targets { node(id, right[id]!, watts: total(id, outgoing: false), share: rightSum > 0 && targets.count > 1 ? total(id, outgoing: false) / rightSum : nil, leftSide: false) }
    }
}
// Separate measured readings at the nodes; paths show direction, not an inferred split.
// Ribbon width and particle density follow the watts measured for each route.
struct SourceTopology: View {
    let battery: BatterySnapshot
    let moving: Bool
    @Environment(\.battTheme) private var theme
    private var draining: Bool { battery.available && (battery.current ?? 0) < -50 }
    private var charging: Bool { battery.available && battery.charging && (battery.current ?? 0) > 50 }
    private var adapterActive: Bool { battery.available && battery.connected && (battery.adapterInput ?? 0) > 0.1 }
    private var batteryColor: Color { draining && battery.connected ? theme.warning : theme.accent }
    private let orbRadius: CGFloat = 20, macRadius: CGFloat = 26
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let orbX = min(108, w * 0.3), macX = w - 58
            let topY: CGFloat = 32, bottomY = h - 32, macY = h / 2 - 9
            let adapterToMac = FlowRoute(start: CGPoint(x: orbX + orbRadius, y: topY), end: CGPoint(x: macX - macRadius, y: macY))
            let batteryToMac = FlowRoute(start: CGPoint(x: orbX + orbRadius, y: bottomY), end: CGPoint(x: macX - macRadius, y: macY))
            let adapterToBattery = FlowRoute(start: CGPoint(x: orbX, y: topY + orbRadius), end: CGPoint(x: orbX, y: bottomY - orbRadius), straight: true)
            ZStack {
                PowerMotionCanvas(moving: moving && (adapterActive || draining || charging)) { context, _, time in
                    if theme.dark { context.blendMode = .plusLighter }
                    let adapterWatts = min(battery.adapterInput ?? 0, battery.systemWatts ?? battery.adapterInput ?? 0)
                    adapterToMac.draw(&context, color: theme.system, to: theme.ink, watts: adapterWatts, active: adapterActive, time: time, seed: 0, bright: theme.dark)
                    batteryToMac.draw(&context, color: batteryColor, to: theme.ink, watts: battery.watts ?? 0, active: draining, time: time, seed: 0.37, bright: theme.dark)
                    adapterToBattery.draw(&context, color: theme.system, to: theme.accent, watts: battery.watts ?? 0, active: charging, time: time, seed: 0.71, bright: theme.dark)
                    func halo(_ center: CGPoint, radius: CGFloat, color: Color, intensity: Double, phase: Double) {
                        guard intensity > 0 else { return }
                        let pulse = 1 + 0.08 * intensity * sin((time / 2.4 + phase) * 2 * .pi)
                        let r = radius * (1.55 + 0.25 * intensity) * pulse
                        context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                                     with: .radialGradient(Gradient(colors: [color.opacity(0.30 * intensity), color.opacity(0)]), center: center, startRadius: radius * 0.6, endRadius: r))
                    }
                    halo(CGPoint(x: orbX, y: topY), radius: orbRadius, color: theme.system, intensity: adapterActive ? FlowRoute.level(battery.adapterInput ?? 0) : 0, phase: 0)
                    halo(CGPoint(x: orbX, y: bottomY), radius: orbRadius, color: batteryColor, intensity: draining || charging ? FlowRoute.level(battery.watts ?? 0) : 0, phase: 0.5)
                    halo(CGPoint(x: macX, y: macY), radius: macRadius, color: theme.dark ? theme.ink : theme.system, intensity: battery.available ? 0.35 + 0.65 * FlowRoute.level(battery.systemWatts ?? 0) : 0, phase: 0.25)
                }
                orb(icon: "powerplug.fill", color: theme.system, active: adapterActive, radius: orbRadius).position(x: orbX, y: topY)
                orb(icon: charging ? "bolt.fill" : "battery.100", color: batteryColor, active: draining || charging, radius: orbRadius, level: battery.available ? Double(battery.level) / 100 : nil).position(x: orbX, y: bottomY)
                orb(icon: "laptopcomputer", color: theme.ink, active: battery.available, radius: macRadius).position(x: macX, y: macY)
                label("Adapter", battery.connected ? battery.adapterInput : nil, active: adapterActive, alignment: .trailing).position(x: orbX - orbRadius - 40, y: topY)
                label(draining ? "Battery out" : charging ? "Battery in" : "Battery", battery.watts, active: draining || charging, alignment: .trailing).position(x: orbX - orbRadius - 40, y: bottomY)
                label("Mac", battery.systemWatts, active: battery.available, alignment: .center).position(x: macX, y: macY + macRadius + 20)
            }
        }
    }
    func orb(icon: String, color: Color, active: Bool, radius: CGFloat, level: Double? = nil) -> some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [theme.surface.opacity(theme.dark ? 1 : 0.95), theme.background.opacity(theme.dark ? 0.9 : 0.6)], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(LinearGradient(colors: [color.opacity(active ? 0.75 : 0.22), color.opacity(active ? 0.25 : 0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            if let level {
                Circle().inset(by: 3).trim(from: 0, to: max(0, min(1, level))).stroke(color.opacity(active ? 0.9 : 0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            Image(systemName: icon).font(.system(size: radius * 0.68, weight: .medium)).foregroundStyle(active ? color : theme.muted)
        }.frame(width: radius * 2, height: radius * 2)
        .shadow(color: .black.opacity(theme.dark ? 0.35 : 0.08), radius: 4, y: 2)
    }
    func label(_ title: String, _ watts: Double?, active: Bool, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(watts.map { String(format: "%.1f W", $0) } ?? "—").font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(active ? theme.ink : theme.muted).numericTransition()
            Text(title).font(.system(size: 9.5, weight: .medium)).foregroundStyle(theme.muted)
        }.frame(width: 76, alignment: Alignment(horizontal: alignment, vertical: .center)).lineLimit(1).minimumScaleFactor(0.8)
        .animation(.easeInOut(duration: 0.35), value: watts)
    }
}

// One curved route in the flow diagram, drawn as a soft ribbon carrying light particles.
struct FlowRoute {
    let start: CGPoint
    let end: CGPoint
    var straight = false
    var control: CGPoint { straight ? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) : CGPoint(x: start.x + (end.x - start.x) * 0.55, y: start.y) }
    static func level(_ watts: Double) -> Double { watts.isFinite ? max(0, min(1, watts / 80)) : 0 }
    func point(_ t: Double) -> CGPoint {
        let u = 1 - t, c = control
        return CGPoint(x: u * u * start.x + 2 * u * t * c.x + t * t * end.x, y: u * u * start.y + 2 * u * t * c.y + t * t * end.y)
    }
    func normal(_ t: Double) -> CGVector {
        let c = control
        let dx = 2 * (1 - t) * (c.x - start.x) + 2 * t * (end.x - c.x), dy = 2 * (1 - t) * (c.y - start.y) + 2 * t * (end.y - c.y)
        let length = max(0.001, sqrt(dx * dx + dy * dy))
        return CGVector(dx: -dy / length, dy: dx / length)
    }
    var path: Path { var p = Path(); p.move(to: start); p.addQuadCurve(to: end, control: control); return p }
    func draw(_ context: inout GraphicsContext, color: Color, to endColor: Color, watts: Double, active: Bool, time: TimeInterval, seed: Double, bright: Bool = true) {
        guard active else {
            context.stroke(path, with: .color(color.opacity(0.10)), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 4]))
            return
        }
        let level = Self.level(watts)
        let width = 2 + 6 * level
        let gradient = GraphicsContext.Shading.linearGradient(Gradient(colors: [color, endColor.opacity(0.7)]), startPoint: start, endPoint: end)
        // Glow, body and a bright core give the ribbon depth without a blur filter.
        context.stroke(path, with: .linearGradient(Gradient(colors: [color.opacity(0.14), endColor.opacity(0.06)]), startPoint: start, endPoint: end), style: StrokeStyle(lineWidth: width * 2.6, lineCap: .round))
        var body = context; body.opacity = 0.35
        body.stroke(path, with: gradient, style: StrokeStyle(lineWidth: width, lineCap: .round))
        var core = context; core.opacity = 0.7
        core.stroke(path, with: gradient, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        // Particles: more and faster with more power. At time 0 (motion off) they rest evenly spaced, showing direction.
        let count = 3 + Int(level * 7)
        let period = 3.4 - 1.8 * level
        for index in 0..<count {
            let offset = Double(index) / Double(count)
            let t = (time / period + offset + seed).truncatingRemainder(dividingBy: 1)
            let fade = min(1, t * 8, (1 - t) * 8)
            let wobble = sin((Double(index) * 2.3 + seed * 7)) * width * 0.28
            let n = normal(t), p = point(t)
            let center = CGPoint(x: p.x + n.dx * wobble, y: p.y + n.dy * wobble)
            let glow = 3.5 + 2.5 * level
            context.fill(Path(ellipseIn: CGRect(x: center.x - glow, y: center.y - glow, width: glow * 2, height: glow * 2)),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.55 * fade), color.opacity(0)]), center: center, startRadius: 0, endRadius: glow))
            let dot = 1.3 + 0.6 * level
            context.fill(Path(ellipseIn: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2)), with: .color((bright ? Color.white : color).opacity(0.9 * fade)))
        }
        // Small chevron near the destination keeps direction readable in still frames.
        let tip = point(0.9), n = normal(0.9), along = CGVector(dx: n.dy, dy: -n.dx)
        var chevron = Path()
        chevron.move(to: CGPoint(x: tip.x - along.dx * 5 + n.dx * 4, y: tip.y - along.dy * 5 + n.dy * 4))
        chevron.addLine(to: tip)
        chevron.addLine(to: CGPoint(x: tip.x - along.dx * 5 - n.dx * 4, y: tip.y - along.dy * 5 - n.dy * 4))
        context.stroke(chevron, with: .color(endColor.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    }
}

extension View {
    // Rolling digits where available (macOS 14+); plain update on macOS 13.
    @ViewBuilder func numericTransition() -> some View {
        if #available(macOS 14.0, *) { contentTransition(.numericText()) } else { self }
    }
}

// Menu bar icon colour: charging, on battery, low, or adapter plus battery together.
enum MenuIconState {
    case plain, charging, discharging, low, assisting
    init(_ b: BatterySnapshot) {
        guard b.available else { self = .plain; return }
        let draining = (b.current ?? 0) < -50
        if b.connected && draining { self = .assisting }
        else if b.charging { self = .charging }
        else if !b.connected { self = b.level <= 20 ? .low : .discharging }
        else { self = .plain }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = BatteryModel()
    let popover = NSPopover()
    var statusItem: NSStatusItem!
    private var outsideClickMonitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self; statusItem.button?.action = #selector(togglePopover)
        popover.behavior = .transient; popover.delegate = self
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { if self?.popover.isShown == true { self?.popover.performClose(nil) } }
        }
        let host = NSHostingController(rootView: Dashboard(model: model))
        // Let the popover track the SwiftUI panel's size so NSPopover places the window and arrow correctly.
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        model.onUpdate = { [weak self] in self?.updateStatus() }
        updateStatus()
        if CommandLine.arguments.contains("--preview") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.togglePopover() } }
    }
    func updateStatus() {
        let b = model.battery
        statusItem.button?.image = batteryIcon(level: b.level, charging: b.charging, available: b.available, state: model.colorMenuIcon ? MenuIconState(b) : .plain)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = model.menuBarTitle
    }
    func batteryIcon(level: Int, charging: Bool, available: Bool, state: MenuIconState = .plain) -> NSImage {
        let colored = state != .plain
        let image = NSImage(size: NSSize(width: 23, height: 13), flipped: false) { _ in
            let ink: NSColor = colored ? .labelColor : .black
            ink.setStroke()
            let outline = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 1.5, width: 19, height: 10), xRadius: 2.6, yRadius: 2.6)
            outline.lineWidth = 1.2
            outline.stroke()
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: 20.4, y: 4.5, width: 1.8, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
            let fillWidth = 16 * CGFloat(max(0, min(level, 100))) / 100
            if available && fillWidth > 0 {
                let rect = NSRect(x: 2.25, y: 3, width: fillWidth, height: 7)
                let bar = NSBezierPath(roundedRect: rect, xRadius: min(1.4, fillWidth / 2), yRadius: 1.4)
                switch state {
                case .plain: bar.fill()
                case .charging: NSColor.systemGreen.setFill(); bar.fill()
                case .discharging: NSColor.systemOrange.setFill(); bar.fill()
                case .low: NSColor.systemRed.setFill(); bar.fill()
                case .assisting: NSGradient(colors: [.systemGreen, .systemOrange])?.draw(in: bar, angle: 0)
                }
                ink.setFill()
            }
            if charging {
                // Clear a halo around the bolt so it stays legible over the fill.
                let bolt = NSBezierPath()
                bolt.move(to: NSPoint(x: 11.2, y: 10.5)); bolt.line(to: NSPoint(x: 7.8, y: 6.2))
                bolt.line(to: NSPoint(x: 10, y: 6.2)); bolt.line(to: NSPoint(x: 9.1, y: 2.5))
                bolt.line(to: NSPoint(x: 13, y: 7)); bolt.line(to: NSPoint(x: 10.7, y: 7)); bolt.close()
                NSGraphicsContext.current?.compositingOperation = .clear
                bolt.lineWidth = 1.4
                bolt.stroke()
                bolt.fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                bolt.fill()
            }
            return true
        }
        image.isTemplate = !colored
        image.accessibilityDescription = available ? "Battery \(level) percent\(charging ? ", charging" : "")" : "Battery unavailable"
        return image
    }
    func popoverDidClose(_ notification: Notification) { model.popoverVisible = false }
    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) } else if let button = statusItem.button { model.settingsOpen = false; model.historyOpen = false; model.detailsOpen = false; model.settingsSection = "Display"; model.refresh(); if let screen = button.window?.screen { model.availableSize = screen.visibleFrame.size }; model.popoverVisible = true
            // NSPopover keeps itself on screen and aims its arrow at the button. Don't move its window
            // afterwards: that shifts the arrow away from the icon. The panel height is already capped
            // to the screen via model.availableSize.
            if let view = popover.contentViewController?.view { view.layoutSubtreeIfNeeded(); popover.contentSize = view.fittingSize }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true)
        }
    }
}

MainActor.assumeIsolated {
    if let flag = CommandLine.arguments.firstIndex(of: "--render-previews"), CommandLine.arguments.count > flag + 1 {
        let output = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
        try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        // Fixture model: rendering never samples, writes preferences/history, or requests notifications.
        let model = BatteryModel(live: false)
        model.battery = BatteryModel.parseBattery(["CurrentCapacity": 72, "MaxCapacity": 100, "ExternalConnected": true, "IsCharging": true, "Amperage": 2000, "Voltage": 12000, "AppleRawCurrentCapacity": 3600, "AppleRawMaxCapacity": 5000, "DesignCapacity": 5400, "CycleCount": 124, "Temperature": 3150, "AvgTimeToFull": 48, "BatteryData": ["SystemPower": 18.4, "AdapterPower": 42.4], "AdapterDetails": ["Watts": 67]])!
        model.visualTheme = "Midnight"; model.flowStyle = "Sources"
        model.battery.updatedAt = Date(timeIntervalSince1970: 1793880000)
        let chargingFixture = model.battery
        model.recentPower = PowerReading.examples(ending: model.battery.updatedAt!)
        model.recentPower[model.recentPower.count - 1] = PowerReading(snapshot: model.battery, date: model.battery.updatedAt!)
        model.animateFlow = false
        model.energyMode = EnergyModeState(mode: .automatic, supportsHigh: true, usesPowerModeKey: true, onBattery: false)
        model.availableSize = CGSize(width: 1000, height: 1000)
        let thermalFixture = ThermalSnapshot(cpu: 64, cpuHottest: 78, cpuSensors: 12, gpu: 52, gpuHottest: 58, gpuSensors: 8, state: .nominal, pressure: 0)
        model.thermal = thermalFixture
        @MainActor func render(_ name: String, time: TimeInterval = 0.9, reduced: Bool = false) {
            let movie = CommandLine.arguments.contains("--motion-frames")
            let theme = BattTheme.make("Midnight", dark: true)
            let sheet = VStack(spacing: 18) {
                ForEach(0..<2) { row in
                    HStack(spacing: 24) {
                        ForEach(Array(PowerStyle.all[(row * 2)..<(row * 2 + 2)]), id: \.self) { style in
                            VStack(alignment: .leading, spacing: 14) {
                                Text(style).font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.ink)
                                PowerDiagram(battery: model.battery, style: style, moving: true, reduceMotion: false, samples: model.recentPower).frame(height: 156)
                            }.padding(16).frame(width: 340).background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }
            }.padding(18).background(theme.background).environment(\.battTheme, theme)
            let root = movie ? AnyView(sheet) : AnyView(Dashboard(model: model))
            let hosting = NSHostingView(rootView: root.environment(\.powerPreviewTime, time).environment(\.powerReduceMotion, reduced))
            let size = movie ? CGSize(width: 740, height: 490) : CGSize(width: 400, height: Dashboard(model: model).baseHeight)
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            window.appearance = NSAppearance(named: model.appearance == "Dark" ? .darkAqua : .aqua)
            window.orderFront(nil)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fatalError("Rendering failed") }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
            window.orderOut(nil)
            try! data.write(to: output.appendingPathComponent(name + ".png"))
        }
        if CommandLine.arguments.contains("--motion-frames") {
            model.appearance = "Dark"; model.animateFlow = true; model.popoverVisible = true
            for frame in 0..<80 { render(String(format: "frame-%03d", frame), time: Double(frame) / 20) }
            print("Rendered actual SwiftUI motion frames with illustrative readings")
            exit(0)
        }
        model.appearance = "Dark"; render("dashboard-dark")
        model.appearance = "Light"; render("dashboard-light")
        model.appearance = "Dark"; model.settingsOpen = true; model.settingsSection = "Animation"; render("animations")
        model.settingsSection = "Display"; render("settings-display")
        model.settingsSection = "Notifications"; render("settings-notifications")
        model.settingsOpen = false
        model.historyOpen = true; render("history-empty"); model.historyOpen = false
        model.thermal = ThermalSnapshot(cpu: 96, cpuHottest: 104, cpuSensors: 12, gpu: 88, gpuHottest: 93, gpuSensors: 8, state: .serious, pressure: 2)
        render("thermal-throttling"); model.thermal = thermalFixture
        model.battery = BatterySnapshot(); render("unavailable")
        model.battery = chargingFixture; model.battery.charging = false; model.battery.connected = false
        model.battery.current = -1500; model.battery.watts = 18; model.battery.adapterInput = nil; model.battery.minutes = 180; model.battery.drawMinutes = 144
        render("discharging")
        model.battery.connected = true; model.battery.minutes = nil; model.battery.adapterInput = 12; model.battery.systemWatts = 30
        render("battery-assisting")
        model.availableSize = CGSize(width: 1000, height: 600); render("short-display")
        model.detailsOpen = true; render("short-details"); model.detailsOpen = false
        model.availableSize = CGSize(width: 1000, height: 1000)
        model.battery = chargingFixture
        for name in ["Midnight", "Liquid Glass", "Clear Glass", "Expressive", "Aurora", "Ember", "Glacier", "Forest"] {
            model.visualTheme = name
            model.appearance = "Light"; render("theme-" + name + "-light")
            model.appearance = "Dark"; render("theme-" + name + "-dark")
        }
        model.visualTheme = "Midnight"; model.animateFlow = true; model.popoverVisible = true
        for style in PowerStyle.all {
            model.flowStyle = style
            render("motion-" + style + "-a", time: 0.9)
            render("motion-" + style + "-b", time: 1.8)
            render("reduced-" + style + "-a", time: 0.9, reduced: true)
            render("reduced-" + style + "-b", time: 1.8, reduced: true)
            model.popoverVisible = false
            render("hidden-" + style + "-a", time: 0.9)
            render("hidden-" + style + "-b", time: 1.8)
            model.popoverVisible = true
            model.animateFlow = false
            render("off-" + style + "-a", time: 0.9)
            render("off-" + style + "-b", time: 1.8)
            model.animateFlow = true
            model.battery = chargingFixture
            model.battery.current = -1500; model.battery.watts = 18; model.battery.charging = false; model.battery.systemWatts = 60
            model.recentPower.append(PowerReading(snapshot: model.battery, date: model.recentPower.last!.date.addingTimeInterval(5)))
            render("changed-" + style, reduced: true)
            model.battery = chargingFixture
            model.recentPower.removeLast()
        }
        model.flowStyle = "Trend"; model.recentPower = []; render("trend-empty")
        model.recentPower = PowerReading.examples(ending: Date()); model.history = model.recentPower.map {
            HistorySample(date: $0.date, level: 70, connected: true, batteryWatts: $0.battery, systemWatts: $0.system, source: "BattMan", state: nil)
        }
        model.historyOpen = true; model.historyMetric = "Power"; render("history-power")
        print("Rendered previews to \(output.path)")
    } else if CommandLine.arguments.contains("--inspect-thermal") {
        // Sample on the sampler's own queue and wait here; the completion never touches the main actor.
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var value = ThermalSnapshot() }
        let box = Box()
        ThermalSampler().sample { snapshot in box.value = snapshot; done.signal() }
        done.wait()
        let t = box.value
        func line(_ name: String, _ mean: Double?, _ hottest: Double?, _ count: Int) -> String {
            guard let mean, let hottest else { return "\(name): unavailable (0 plausible sensors)" }
            return String(format: "%@: mean %.1f °C, hottest %.1f °C, %d sensors", name, mean, hottest, count)
        }
        print(line("CPU", t.cpu, t.cpuHottest, t.cpuSensors))
        print(line("GPU", t.gpu, t.gpuHottest, t.gpuSensors))
        print("Thermal state: \(t.stateTitle) (ProcessInfo.ThermalState raw \(t.state.rawValue))")
        print("Thermal pressure: \(t.pressureName.map { "\($0) (level \(t.pressure!))" } ?? "unavailable")")
    } else if CommandLine.arguments.contains("--inspect-battery") {
        guard let read = BatteryModel.readBatteryProperties() else { print("AppleSmartBattery: not found"); exit(1) }
        print("AppleSmartBatteryPack child: \(read.pack == nil ? "not found" : "found")")
        guard let b = BatteryModel.parseBattery(read.battery, pack: read.pack) else { print("Parsed battery: unavailable"); exit(1) }
        func value(_ v: Double?, _ format: String) -> String { v.map { String(format: format, $0) } ?? "—" }
        print("Level: \(b.level)% · connected \(b.connected) · charging \(b.charging) · cycles \(b.cycles.map(String.init) ?? "—")")
        print("Capacity: remaining \(value(b.remainingCapacity, "%.0f mAh")) · full \(value(b.fullCapacity, "%.0f mAh")) · design \(value(b.designCapacity, "%.0f mAh")) · health \(b.health.map { "\($0)%" } ?? "—")")
        print("Temperature: \(value(b.temperature, "%.2f °C")) · voltage \(value(b.voltage, "%.3f V")) · current \(value(b.current, "%.0f mA")) · battery \(value(b.watts, "%.2f W"))")
        print("Adapter input: \(value(b.adapterInput, "%.2f W")) · rated \(value(b.adapterWatts, "%.0f W")) · Mac draw: \(value(b.systemWatts, "%.2f W")) · minutes \(b.minutes.map(String.init) ?? "—")")
    } else if CommandLine.arguments.contains("--inspect-system-history") {
        let result = BatteryModel.readSystemHistory()
        print("macOS history: \(result.samples.count) samples; \(result.message)")
    } else if CommandLine.arguments.contains("--self-test") {
        func snapshot(_ fields: [String: Any]) -> BatterySnapshot? { BatteryModel.parseBattery(fields) }
        let valid: [String: Any] = ["CurrentCapacity": 50, "MaxCapacity": 100, "ExternalConnected": true, "IsCharging": true, "Amperage": 1000, "Voltage": 12000]
        guard let charging = snapshot(valid), charging.available, charging.level == 50, charging.charging, charging.watts == 12 else { fatalError("Valid charging snapshot failed") }
        var missing = valid; missing.removeValue(forKey: "CurrentCapacity")
        guard snapshot(missing) == nil else { fatalError("Missing capacity must be unavailable") }
        var disconnected = valid; disconnected["ExternalConnected"] = false; disconnected["IsCharging"] = false; disconnected["Amperage"] = -500
        guard let unplugged = snapshot(disconnected), !unplugged.connected, !unplugged.charging, unplugged.current == -500 else { fatalError("Discharging snapshot failed") }
        var invalid = valid; invalid["CurrentCapacity"] = 101
        guard snapshot(invalid) == nil else { fatalError("Invalid capacity must be unavailable") }
        var unknownPower = valid; unknownPower.removeValue(forKey: "ExternalConnected")
        guard snapshot(unknownPower) == nil else { fatalError("Missing power state must be unavailable") }
        guard BatteryModel.estimatedRuntime(remainingMAh: 5000, dischargeMA: 1000) == 300,
              BatteryModel.estimatedRuntime(remainingMAh: 0, dischargeMA: 1000) == nil,
              BatteryModel.estimatedRuntime(remainingMAh: 5000, dischargeMA: 0) == nil else { fatalError("Runtime estimation failed") }
        let historyDate = Date(timeIntervalSince1970: 1_000_000)
        let sample = HistorySample(snapshot: unplugged, date: historyDate)
        guard sample.batteryWatts == -6, sample.level == 50, sample.connected == false,
              let data = try? JSONEncoder().encode([sample]),
              let decoded = try? JSONDecoder().decode([HistorySample].self, from: data),
              decoded.first?.batteryWatts == -6, decoded.first?.date == historyDate else { fatalError("History round-trip failed") }
        // Nonfinite sensor values must never reach Int conversion, Canvas or JSON.
        for key in ["CurrentCapacity", "MaxCapacity"] {
            for value in [Double.nan, Double.infinity, -Double.infinity] {
                var fields = valid; fields[key] = value
                guard snapshot(fields) == nil else { fatalError("Accepted nonfinite required field: \(key)") }
            }
        }
        var malformed = valid
        malformed["AppleRawMaxCapacity"] = Double.infinity
        malformed["DesignCapacity"] = 0
        malformed["CycleCount"] = -1
        malformed["Amperage"] = Double.nan
        malformed["BatteryData"] = ["SystemPower": Double.infinity, "AdapterPower": Double.nan]
        guard let sanitized = snapshot(malformed), sanitized.health == nil, sanitized.cycles == nil,
              sanitized.watts == nil, sanitized.adapterInput == nil, sanitized.systemWatts == nil else { fatalError("Optional sensor sanitization failed") }
        var zero = valid; zero["BatteryData"] = ["SystemPower": 0, "AdapterPower": 0]
        guard snapshot(zero)?.systemWatts == 0, snapshot(zero)?.adapterInput == 0 else { fatalError("Measured zero must remain distinct from unknown") }
        // Pre-27 layout: raw capacities and Temperature at the top level.
        var legacyLayout = valid
        legacyLayout["AppleRawCurrentCapacity"] = 4000; legacyLayout["AppleRawMaxCapacity"] = 8000; legacyLayout["DesignCapacity"] = 10000; legacyLayout["Temperature"] = 3050
        guard let old = snapshot(legacyLayout), old.remainingCapacity == 4000, old.fullCapacity == 8000, old.designCapacity == 10000,
              old.health == 80, old.temperature == 30.5 else { fatalError("Pre-macOS 27 battery layout failed") }
        // macOS 27.2 layout (sampled on Mac16,5): capacities only in BatteryData, Temperature only in the
        // AppleSmartBatteryPack child, power in PowerTelemetryData (mW), no SystemPower/AdapterPower.
        let tahoe27: [String: Any] = ["CurrentCapacity": 96, "MaxCapacity": 100, "ExternalConnected": true, "IsCharging": false,
            "Amperage": 0, "Voltage": 12935, "CycleCount": 85, "DesignCycleCount9C": 1000, "AdapterDetails": ["Watts": 140],
            "BatteryData": ["CurrentCapacity": 96, "MaxCapacity": 100, "AppleRawCurrentCapacity": 8107, "AppleRawMaxCapacity": 8464, "DesignCapacity": 8579, "FullChargeCapacity": 8464],
            "PowerTelemetryData": ["SystemPowerIn": 39299, "SystemLoad": 41000, "SystemVoltageIn": 27721, "SystemCurrentIn": 1418, "BatteryPower": 0]]
        // Pack values that differ from BatteryData prove the battery entry is read before the pack.
        let pack27: [String: Any] = ["BatteryData": ["Temperature": 3019, "VirtualTemperature": 3019, "AppleRawCurrentCapacity": 1, "DesignCapacity": 1, "NominalChargeCapacity": 8708]]
        guard let new = BatteryModel.parseBattery(tahoe27, pack: pack27), new.level == 96, new.cycles == 85,
              new.remainingCapacity == 8107, new.fullCapacity == 8464, new.designCapacity == 8579, new.health == 99,
              new.temperature == 30.19, new.adapterWatts == 140, abs((new.adapterInput ?? 0) - 39.299) < 0.0001,
              abs((new.systemWatts ?? 0) - 41.0) < 0.0001 else { fatalError("macOS 27 battery layout failed") }
        // Measured 2026-12-15 on macOS 27.2.1: AC with a full battery, and on battery with wrapped negative values.
        var ac27 = tahoe27; ac27["PowerTelemetryData"] = ["SystemPowerIn": 52618, "SystemLoad": 52618, "SystemVoltageIn": 27620, "SystemCurrentIn": 1905, "BatteryPower": 0]
        guard let ac = snapshot(ac27), abs((ac.systemWatts ?? 0) - 52.618) < 0.0001, abs((ac.adapterInput ?? 0) - 52.618) < 0.0001 else { fatalError("macOS 27 AC Mac draw failed") }
        var batt27 = tahoe27; batt27["ExternalConnected"] = false; batt27["Voltage"] = 12716
        batt27["Amperage"] = NSNumber(value: UInt64(bitPattern: -3668)); batt27["InstantAmperage"] = NSNumber(value: UInt64(bitPattern: -3668))
        batt27["PowerTelemetryData"] = ["SystemPowerIn": 0, "SystemLoad": 51457, "BatteryPower": NSNumber(value: UInt64(bitPattern: -51457))]
        guard let onBatt = snapshot(batt27), abs((onBatt.systemWatts ?? 0) - 51.457) < 0.0001, onBatt.adapterInput == nil else { fatalError("macOS 27 battery Mac draw failed") }
        var wrapped27 = tahoe27; wrapped27["PowerTelemetryData"] = ["SystemLoad": NSNumber(value: UInt64(bitPattern: -5)), "SystemPowerIn": 900_000]
        guard let bad = snapshot(wrapped27), bad.systemWatts == nil, bad.adapterInput == nil else { fatalError("Implausible telemetry must read as missing") }
        guard let noPack = snapshot(tahoe27), noPack.temperature == nil, noPack.health == 99 else { fatalError("Missing pack node must only drop temperature") }
        var unplugged27 = tahoe27; unplugged27["ExternalConnected"] = false
        guard let off27 = snapshot(unplugged27), off27.adapterInput == nil else { fatalError("Adapter input must stay empty when unplugged") }
        var both = legacyLayout; both["BatteryData"] = ["AppleRawMaxCapacity": 1, "Temperature": 1]
        guard let preferred = BatteryModel.parseBattery(both, pack: ["BatteryData": ["Temperature": 1]]), preferred.fullCapacity == 8000,
              preferred.temperature == 30.5 else { fatalError("Top-level keys must win over fallbacks") }
        var masked = tahoe27; masked["Temperature"] = 0; masked["AppleRawMaxCapacity"] = -1; masked["CycleCount"] = -1
        guard let unmasked = BatteryModel.parseBattery(masked, pack: pack27), unmasked.temperature == 30.19, unmasked.fullCapacity == 8464,
              unmasked.cycles == nil else { fatalError("Invalid top-level values must not hide valid fallbacks") }
        var noVoltage = tahoe27; noVoltage.removeValue(forKey: "Voltage"); noVoltage["BatteryData"] = ["Voltage": 12000]
        guard let unknownVoltage = snapshot(noVoltage), unknownVoltage.voltage == nil else { fatalError("Voltage must stay top-level only") }
        guard BatteryModel.estimatedRuntime(remainingMAh: .infinity, dischargeMA: 500) == nil,
              BatteryModel.estimatedRuntime(remainingMAh: 500, dischargeMA: .infinity) == nil,
              BatteryModel.estimatedRuntime(remainingMAh: 1, dischargeMA: 1000) == 1 else { fatalError("Runtime edge cases failed") }
        let testModel = BatteryModel(live: false)
        var runtime = unplugged; runtime.remainingCapacity = 5000
        testModel.updateDrawEstimate(&runtime)
        guard runtime.drawMinutes == 600 else { fatalError("Discharge averaging failed") }
        runtime.current = 0
        testModel.updateDrawEstimate(&runtime)
        guard runtime.drawMinutes == nil, runtime.averageDischarge == nil else { fatalError("Stale runtime must clear when discharge stops") }
        func point(_ seconds: Double, _ source: String) -> HistorySample {
            HistorySample(date: historyDate.addingTimeInterval(seconds), level: 50, connected: nil, batteryWatts: nil, systemWatts: nil, source: source, state: nil)
        }
        let merged = BatteryModel.mergeHistory(preferred: [point(100, "BattMan"), point(300, "BattMan")], fallback: [point(80, "macOS"), point(120, "macOS"), point(200, "macOS"), point(400, "macOS")])
        guard merged.map({ $0.date.timeIntervalSince(historyDate) }) == [100, 200, 300, 400] else { fatalError("History preference or gap preservation failed") }
        // Exercise the real SQLite reader with one missing table, then both tables.
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("battman-test-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: fixture) }
        var db: OpaquePointer?
        guard sqlite3_open(fixture.path, &db) == SQLITE_OK else { fatalError("SQLite fixture open failed") }
        let timestamp = Date().timeIntervalSince1970 - 60
        let sql = "CREATE TABLE PLBatteryAgent_EventBackward_BatteryUI (timestamp REAL, Level REAL, IsCharging INTEGER); INSERT INTO PLBatteryAgent_EventBackward_BatteryUI VALUES (\(timestamp), 50, 0);"
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { fatalError("SQLite fixture setup failed") }
        guard BatteryModel.readSystemHistory(path: fixture.path).samples.count == 1 else { fatalError("Summary table must survive missing detailed schema") }
        let detailedSQL = "CREATE TABLE PLBatteryAgent_EventBackward_Battery (timestamp REAL, Level REAL, IsCharging INTEGER, ExternalConnected INTEGER, InstantAmperage REAL, Voltage REAL, SystemPower REAL); INSERT INTO PLBatteryAgent_EventBackward_Battery VALUES (\(timestamp), 51, 0, 0, -500, 12000, 6);"
        guard sqlite3_exec(db, detailedSQL, nil, nil, nil) == SQLITE_OK else { fatalError("Detailed fixture setup failed") }
        let system = BatteryModel.readSystemHistory(path: fixture.path).samples
        guard system.count == 1, system.first?.level == 51, system.first?.batteryWatts == -6 else { fatalError("Detailed samples must supersede summary") }
        guard sqlite3_exec(db, "DROP TABLE PLBatteryAgent_EventBackward_BatteryUI", nil, nil, nil) == SQLITE_OK,
              BatteryModel.readSystemHistory(path: fixture.path).samples.count == 1 else { fatalError("Detailed-only schema must remain readable") }
        sqlite3_close(db)
        guard PowerStyle.migrate("Flow") == "Trend", PowerStyle.migrate("Ribbons") == "Meters", PowerStyle.migrate(nil) == "Sources" else { fatalError("Style migration failed") }
        guard charging.signedBatteryWatts == 12, unplugged.signedBatteryWatts == -6,
              BatterySnapshot().signedBatteryWatts == nil else { fatalError("Signed battery power failed") }
        let start = Date(timeIntervalSince1970: 1000)
        let points = [
            PowerReading(date: start, adapter: 0, battery: -6, system: 6),
            PowerReading(date: start.addingTimeInterval(5), adapter: nil, battery: nil, system: nil),
            PowerReading(date: start.addingTimeInterval(10), adapter: 0, battery: -9, system: 9),
            PowerReading(date: start.addingTimeInterval(60), adapter: 0, battery: -12, system: 12)
        ]
        guard PowerPlot.segments(points, key: \.system, gap: 15).map(\.count) == [1, 1, 1] else { fatalError("Power chart must preserve missing and sleep gaps") }
        let spike = (0..<2000).map { PowerPoint(date: start.addingTimeInterval(Double($0)), value: $0 == 831 ? 99 : 10) }
        let compressed = PowerPlot.simplified(spike)
        guard compressed.count <= 640, compressed.contains(where: { $0.value == 99 }), compressed.first?.date == spike.first?.date, compressed.last?.date == spike.last?.date else { fatalError("Chart compression erased extrema or endpoints") }
        testModel.recordPower(unplugged, now: start)
        testModel.recordPower(unplugged, now: start.addingTimeInterval(1))
        guard testModel.recentPower.count == 1 else { fatalError("Manual refresh must not flood live history") }
        testModel.recordPower(unplugged, now: start.addingTimeInterval(305))
        guard testModel.recentPower.count == 1 else { fatalError("Live history retention failed") }
        let legacy = "[{\"date\":0,\"level\":50,\"source\":\"BattMan\",\"systemWatts\":10}]".data(using: .utf8)!
        guard let legacySamples = try? JSONDecoder().decode([HistorySample].self, from: legacy), legacySamples.first?.adapterWatts == nil else { fatalError("Legacy history compatibility failed") }
        let modernMode = EnergyModeState.parse(settings: "System-wide power settings:\nCurrently in use:\n standby              1\n powermode            1\n", capabilities: "Capabilities for Battery Power:\n lowpowermode\n highpowermode\n", source: "Now drawing from 'Battery Power'\n")
        guard let modernMode, modernMode.mode == .low, modernMode.supportsHigh, modernMode.onBattery, modernMode.usesPowerModeKey,
              modernMode.arguments(for: .high) == ["-b", "powermode", "2"] else { fatalError("Modern energy mode parsing failed") }
        let legacyMode = EnergyModeState.parse(settings: "Currently in use:\n lowpowermode         0\n", capabilities: "Capabilities for AC Power:\n lowpowermode\n", source: "Now drawing from 'AC Power'\n")
        guard let legacyMode, legacyMode.mode == .automatic, !legacyMode.supportsHigh, !legacyMode.onBattery,
              legacyMode.arguments(for: .low) == ["-c", "lowpowermode", "1"] else { fatalError("Legacy energy mode parsing failed") }
        guard EnergyModeState.parse(settings: "Currently in use:\n sleep 1\n", capabilities: "", source: "") == nil else { fatalError("Missing energy mode must be unavailable") }
        let commands = EnergyModeControl.allowedCommands()
        guard commands.count == 16, commands.contains("/usr/bin/pmset -c powermode 2"), commands.contains("/usr/bin/pmset -b lowpowermode 0 highpowermode 1"),
              commands.allSatisfy({ $0.hasPrefix("/usr/bin/pmset -") }) else { fatalError("Helper command list failed: \(commands)") }
        guard EnergyModeControl.helperRule(user: "testuser")?.contains("testuser ALL=(root) NOPASSWD: /usr/bin/pmset -b powermode 1") == true,
              EnergyModeControl.helperRule(user: "a b") == nil, EnergyModeControl.helperRule(user: "") == nil else { fatalError("Helper rule failed") }
        print("BattMan: energy mode parsing checks passed")
        guard ThermalSnapshot.family(of: "Tp1x") == "CPU", ThermalSnapshot.family(of: "Te05") == "CPU",
              ThermalSnapshot.family(of: "Tg0K") == "GPU", ThermalSnapshot.family(of: "TB0T") == nil else { fatalError("Thermal sensor families failed") }
        guard !ThermalSnapshot.plausible(-4), !ThermalSnapshot.plausible(0), ThermalSnapshot.plausible(72), !ThermalSnapshot.plausible(130) else { fatalError("Thermal plausibility failed") }
        let thermalSummary = ThermalSnapshot.summarize([-4, 0, 70, 80])
        guard thermalSummary.mean == 75, thermalSummary.hottest == 80, thermalSummary.count == 2 else { fatalError("Thermal summary failed: \(thermalSummary)") }
        let coldSummary = ThermalSnapshot.summarize([0, 1.9])
        guard coldSummary.mean == nil, coldSummary.hottest == nil, coldSummary.count == 0 else { fatalError("Thermal summary of idle sensors failed") }
        guard BatteryModel(live: false).thermal.cpu == nil else { fatalError("Non-live model must not sample thermals") }
        print("BattMan: thermal sensor family, plausibility and summary checks passed")
        print("BattMan: battery, runtime, history, SQLite, signed power, live retention, chart gaps, spike preservation and migration checks passed")
    } else {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
