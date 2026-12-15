import SwiftUI
import AppKit
import IOKit
import IOKit.ps
import UserNotifications
import SQLite3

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
}

struct HistorySample: Codable {
    let date: Date
    let level: Int
    let connected: Bool?
    let batteryWatts: Double?
    let systemWatts: Double?
    let source: String?
    let state: String?
    init(snapshot: BatterySnapshot, date: Date) {
        self.date = date
        level = snapshot.level
        connected = snapshot.connected
        if let current = snapshot.current, let power = snapshot.watts { batteryWatts = current < -50 ? -power : current > 50 ? power : 0 }
        else { batteryWatts = nil }
        systemWatts = snapshot.systemWatts
        source = "BattMan"
        state = nil
    }
    init(date: Date, level: Int, connected: Bool?, batteryWatts: Double?, systemWatts: Double?, source: String, state: String?) {
        self.date = date; self.level = level; self.connected = connected
        self.batteryWatts = batteryWatts; self.systemWatts = systemWatts
        self.source = source; self.state = state
    }
}

@MainActor final class BatteryModel: ObservableObject {
    @Published var battery = BatterySnapshot()
    @Published var layoutScale: CGFloat = 1
    @Published var popoverVisible = false
    @Published var settingsOpen = false
    @Published var historyOpen = false
    @Published var historyPeriod = 24
    @Published var history: [HistorySample] = []
    @Published var systemHistory: [HistorySample] = []
    @Published var systemHistoryStatus = ""
    @Published var historyError: String?
    private var historyWritable = true
    private let historyInterval: TimeInterval = 60
    private let historyRetention: TimeInterval = 30 * 24 * 60 * 60
    @Published var settingsSection = "Display"
    @Published var visualTheme = UserDefaults.standard.string(forKey: "visualTheme") ?? "Midnight" { didSet { UserDefaults.standard.set(visualTheme, forKey: "visualTheme") } }
    @Published var flowStyle = UserDefaults.standard.string(forKey: "flowStyle") ?? "Ribbons" { didSet { UserDefaults.standard.set(flowStyle, forKey: "flowStyle") } }
    @Published var detailsOpen = false
    @Published var availableSize: CGSize = CGSize(width: 1000, height: 1000)
    @Published var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "System" { didSet { UserDefaults.standard.set(appearance, forKey: "appearance") } }
    @Published var animateFlow = UserDefaults.standard.object(forKey: "animateFlow") as? Bool ?? true { didSet { UserDefaults.standard.set(animateFlow, forKey: "animateFlow") } }
    @Published var showPercentage = UserDefaults.standard.object(forKey: "showPercentage") as? Bool ?? true { didSet { UserDefaults.standard.set(showPercentage, forKey: "showPercentage"); onUpdate?() } }
    @Published var alertsEnabled = UserDefaults.standard.object(forKey: "alertsEnabled") as? Bool ?? false { didSet { UserDefaults.standard.set(alertsEnabled, forKey: "alertsEnabled"); if alertsEnabled { requestNotifications() }; checkNotificationStatus() } }
    @Published var lowEnabled = UserDefaults.standard.object(forKey: "lowEnabled") as? Bool ?? true { didSet { UserDefaults.standard.set(lowEnabled, forKey: "lowEnabled") } }
    @Published var highEnabled = UserDefaults.standard.object(forKey: "highEnabled") as? Bool ?? true { didSet { UserDefaults.standard.set(highEnabled, forKey: "highEnabled") } }
    @Published var alertSound = UserDefaults.standard.object(forKey: "alertSound") as? Bool ?? true { didSet { UserDefaults.standard.set(alertSound, forKey: "alertSound") } }
    @Published var lowLevel = UserDefaults.standard.object(forKey: "lowLevel") as? Int ?? 20 { didSet { UserDefaults.standard.set(lowLevel, forKey: "lowLevel") } }
    @Published var highLevel = UserDefaults.standard.object(forKey: "highLevel") as? Int ?? 80 { didSet { UserDefaults.standard.set(highLevel, forKey: "highLevel") } }
    @Published var notificationStatus = ""
    @Published var notificationFeedback = ""
    private var previous: BatterySnapshot?
    private var dischargeSamples: [(date: Date, milliamps: Double)] = []
    private var timer: Timer?
    var onUpdate: (() -> Void)?

    init() {
        loadHistory()
        refresh()
        checkNotificationStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }
    func refresh() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { markUnavailable(); return }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = properties?.takeRetainedValue() as? [String: Any] else { markUnavailable(); return }
        guard var next = Self.parseBattery(dict) else { markUnavailable(); return }
        updateDrawEstimate(&next)
        if alertsEnabled, let old = previous, old.available {
            if lowEnabled && !next.connected && old.level > lowLevel && next.level <= lowLevel { sendNotification("Battery running low", "Your Mac is at \(next.level)%.") }
            if highEnabled && next.connected && old.level < highLevel && next.level >= highLevel { sendNotification("Charge reminder", "Your battery reached \(next.level)%. BattMan does not stop charging.") }
        }
        previous = next
        battery = next
        recordHistory(next)
        onUpdate?()
    }
    private var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BattMan Compare", isDirectory: true).appendingPathComponent("battery-history.json")
    }
    func loadHistory() {
        let url = historyURL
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
        systemHistoryStatus = "Loading macOS history…"
        Task.detached(priority: .utility) {
            let result = Self.readSystemHistory()
            await MainActor.run {
                self.systemHistory = result.samples
                self.systemHistoryStatus = result.message
            }
        }
    }
    nonisolated static func readSystemHistory() -> (samples: [HistorySample], message: String) {
        let path = "/var/db/powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL"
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
                                watts = current * voltage / 1_000_000
                                state = current > 50 ? "charging" : current < -50 ? "discharging" : "steady"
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
        guard let ui, let detailed else { return ([], "macOS history unavailable; showing BattMan samples.") }
        let detailedStart = detailed.first?.date ?? .distantFuture
        let result = ui.filter { $0.date < detailedStart } + detailed
        return (result, result.isEmpty ? "No macOS history available yet." : "macOS power log + BattMan samples")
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
    nonisolated static func parseBattery(_ dict: [String: Any]) -> BatterySnapshot? {
        func number(_ key: String) -> Double? { (dict[key] as? NSNumber)?.doubleValue }
        let nested = dict["BatteryData"] as? [String: Any] ?? [:]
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
        next.cycles = (dict["CycleCount"] as? NSNumber)?.intValue
        next.remainingCapacity = number("AppleRawCurrentCapacity")
        next.fullCapacity = number("AppleRawMaxCapacity")
        next.designCapacity = number("DesignCapacity")
        next.designCycles = (dict["DesignCycleCount9C"] as? NSNumber)?.intValue
        let full = number("AppleRawMaxCapacity"), design = number("DesignCapacity")
        if let full, let design, design > 0 { next.health = Int((full / design * 100).rounded()) }
        if let t = number("Temperature"), t > 0 { next.temperature = t / 100 }
        if let v = number("Voltage"), v > 0 { next.voltage = v / 1000; if let a = number("Amperage") { next.current = a; next.watts = abs(a * v / 1_000_000) } }
        if let p = (nested["SystemPower"] as? NSNumber)?.doubleValue, p > 0 { next.systemWatts = p }
        if next.connected, let input = (nested["AdapterPower"] as? NSNumber)?.doubleValue, input > 0.1 { next.adapterInput = input }
        if next.connected, let adapter = dict["AdapterDetails"] as? [String: Any], let watts = (adapter["Watts"] as? NSNumber)?.doubleValue, watts > 0 { next.adapterWatts = watts }
        let timeKey = next.charging ? "AvgTimeToFull" : "AvgTimeToEmpty"
        if let time = number(timeKey), time > 0, time < 6000, (next.charging || !next.connected) { next.minutes = Int(time) }
        return next
    }
    func updateDrawEstimate(_ next: inout BatterySnapshot) {
        let now = Date()
        guard let current = next.current, current < -50, let remaining = next.remainingCapacity, remaining > 0 else {
            dischargeSamples.removeAll(); return
        }
        dischargeSamples.append((now, -current))
        dischargeSamples.removeAll { now.timeIntervalSince($0.date) > 60 }
        let average = dischargeSamples.map(\.milliamps).reduce(0, +) / Double(dischargeSamples.count)
        guard let minutes = Self.estimatedRuntime(remainingMAh: remaining, dischargeMA: average) else { return }
        next.averageDischarge = average
        next.drawMinutes = minutes
    }
    nonisolated static func estimatedRuntime(remainingMAh: Double, dischargeMA: Double) -> Int? {
        guard remainingMAh > 0, dischargeMA > 50 else { return nil }
        let minutes = remainingMAh / dischargeMA * 60
        guard minutes.isFinite, minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
        return Int(minutes.rounded())
    }
    func markUnavailable() {
        dischargeSamples.removeAll()
        battery = BatterySnapshot()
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
    static func rgb(_ hex: UInt) -> Color { Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
    static func make(_ name: String, dark: Bool) -> BattTheme {
        let foreground: UInt = dark ? 0xF2F6F7 : 0x18212A
        let secondary: UInt = dark ? 0xB5C2C8 : 0x485B65
        switch name {
        case "Aurora": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xD0A2FF : 0x7541AD), background: rgb(dark ? 0x171021 : 0xF5EFFA), surface: rgb(dark ? 0x30213F : 0xE8DDF2), system: rgb(dark ? 0x94C9FF : 0x226C9B), radius: 24, font: .rounded)
        case "Ember": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xFFB064 : 0x9F4E13), background: rgb(dark ? 0x211715 : 0xFFF5E9), surface: rgb(dark ? 0x3A2823 : 0xF0E0D0), system: rgb(dark ? 0x8CBED4 : 0x33667D), radius: 8, font: .serif)
        case "Glacier": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0x80D7FF : 0x00648E), background: rgb(dark ? 0x0B1925 : 0xEFF8FC), surface: rgb(dark ? 0x1A3445 : 0xD8EAF1), system: rgb(dark ? 0xB8A8FF : 0x5E4D9A), radius: 4, font: .monospaced)
        case "Forest": return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0xB9D77B : 0x4C6C19), background: rgb(dark ? 0x141D18 : 0xF3F7E9), surface: rgb(dark ? 0x26382C : 0xE2EBD3), system: rgb(dark ? 0x8DBAC4 : 0x346E79), radius: 18, font: .serif)
        default: return BattTheme(ink: rgb(foreground), muted: rgb(secondary), accent: rgb(dark ? 0x57E0B3 : 0x087557), background: rgb(dark ? 0x121A26 : 0xEDF3F6), surface: rgb(dark ? 0x222E3A : 0xFFFFFF), system: rgb(dark ? 0x86BCEB : 0x276A9E), radius: 16, font: .rounded)
        }
    }
}
struct BattThemeKey: EnvironmentKey { static let defaultValue = BattTheme.make("Midnight", dark: true) }
extension EnvironmentValues { var battTheme: BattTheme { get { self[BattThemeKey.self] } set { self[BattThemeKey.self] = newValue } } }

struct Dashboard: View {
    @ObservedObject var model: BatteryModel
    @Environment(\.colorScheme) private var systemScheme
    var theme: BattTheme { BattTheme.make(model.visualTheme, dark: model.appearance == "Dark" || (model.appearance == "System" && systemScheme == .dark)) }
    var ink: Color { theme.ink }; var muted: Color { theme.muted }; var green: Color { theme.accent }; var pale: Color { theme.background }; var surface: Color { theme.surface }
    var b: BatterySnapshot { model.battery }
    var compactDetails: Bool { model.detailsOpen && model.availableSize.height < 750 }
    var baseHeight: CGFloat { model.historyOpen ? 530 : model.settingsOpen ? 460 : compactDetails ? 430 : model.detailsOpen ? 775 : 685 }
    var scale: CGFloat { max(0.3, min(1, (model.availableSize.height - 30) / baseHeight, (model.availableSize.width - 30) / 400)) }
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
    var body: some View {
        panel.environment(\.battTheme, theme).preferredColorScheme(model.appearance == "Dark" ? .dark : model.appearance == "Light" ? .light : nil)
            .frame(width: 400, height: baseHeight)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: 400 * scale, height: baseHeight * scale, alignment: .topLeading)
            .background(pale)
    }
    var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SmallBattManLogo().frame(width: 28, height: 28)
                Text("BattMan").font(.system(size: 15, weight: .semibold))
                Text("Preview").font(.system(size: 9, weight: .semibold)).foregroundStyle(muted).foregroundStyle(ink)
                Spacer()
                if model.settingsOpen || model.historyOpen {
                    Button("Done") { model.settingsOpen = false; model.historyOpen = false }.buttonStyle(.plain).foregroundStyle(green).font(.system(size: 12, weight: .semibold))
                } else {
                    if b.available {
                        HStack(spacing: 5) { Circle().fill(b.connected ? green : muted).frame(width: 5, height: 5); Text(b.connected ? "Connected" : "On battery").font(.system(size: 10)).foregroundStyle(muted) }.padding(.trailing, 5)
                    }
                    Menu {
                        Button("History…") { model.historyOpen = true; model.loadSystemHistory() }
                        Button("Settings…") { model.settingsOpen = true; model.checkNotificationStatus() }
                        Button("Refresh") { model.refresh() }
                        Button("Battery settings…") { openBatterySettings() }
                        Divider()
                        Button("Quit BattMan") { NSApp.terminate(nil) }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundStyle(muted).frame(width: 28, height: 28).contentShape(Rectangle())
                    }.menuStyle(.borderlessButton).fixedSize().help("BattMan menu")
                }
            }.padding(.bottom, (model.settingsOpen || model.historyOpen) ? 12 : 25)
            if model.historyOpen { historyView } else if model.settingsOpen { settingsView } else if compactDetails { compactDetailsView } else { dashboardContent }
            Spacer(minLength: 0)
        }.padding(18).background(pale)
    }
    var dashboardContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Battery status").font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(b.available ? "\(b.level)" : "—").font(.system(size: 57, weight: .semibold, design: theme.font)).monospacedDigit().foregroundStyle(ink)
                        if b.available { Text("%").font(.system(size: 24, weight: .regular)).foregroundStyle(muted) }
                    }
                    HStack(spacing: 6) {
                        Circle().fill(b.charging ? green : muted).frame(width: 6, height: 6)
                        Text(status).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                    }
                    if let time = remaining { Text("macOS: about \(time)").font(.system(size: 10)).foregroundStyle(muted).monospacedDigit().lineLimit(1) }
                }
                Spacer(minLength: 5)
                ZStack {
                    Circle().stroke(green.opacity(0.12), lineWidth: 6)
                    if b.available { Circle().trim(from: 0, to: CGFloat(max(0, min(100, b.level))) / 100).stroke(green, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90)) }
                    VStack(spacing: 4) {
                        if let minutes = b.drawMinutes {
                            Text(duration(minutes)).font(.system(size: 13, weight: .semibold, design: theme.font)).foregroundStyle(ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Text("at current draw").font(.system(size: 7, weight: .medium)).foregroundStyle(muted).lineLimit(1)
                        } else if let minutes = b.minutes {
                            Text(duration(minutes)).font(.system(size: 13, weight: .semibold, design: theme.font)).foregroundStyle(ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Text(b.charging ? "until full" : "macOS estimate").font(.system(size: 7, weight: .medium)).foregroundStyle(muted).lineLimit(1)
                        } else {
                            SmallBattManLogo().frame(width: 26, height: 26)
                            Text(b.available ? "\(b.level)%" : "—").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted).monospacedDigit()
                        }
                    }
                }.frame(width: 94, height: 94).padding(.trailing, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(b.drawMinutes.map { "Estimated \(duration($0)) remaining at the current average battery draw" } ?? (b.minutes.map { "macOS estimate: \(duration($0))" } ?? "Runtime estimate unavailable"))
                    .help("Runtime uses average battery current over up to the last 60 seconds. Actual runtime changes with workload.")
            }.padding(16).frame(maxWidth: .infinity, minHeight: 145, alignment: .leading).background(surface, in: RoundedRectangle(cornerRadius: theme.radius))
            QuietPowerFlow(battery: b, animate: model.animateFlow && model.popoverVisible, style: model.flowStyle).padding(.top, 12)
            if let warning {
                HStack(spacing: 6) { Image(systemName: "exclamationmark.circle"); Text(warning) }
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Color(red: 0.83, green: 0.48, blue: 0.23)).lineLimit(1).minimumScaleFactor(0.85).padding(.top, 8)
            }
            HStack(spacing: 0) {
                compactStat("Health · estimated", b.health.map { "\($0)%" } ?? "—")
                compactStat("Temperature", b.temperature.map { String(format: "%.1f °C", $0) } ?? "—")
                compactStat("Cycles", b.cycles.map { "\($0)" } ?? "—")
            }.padding(.top, 16).padding(.bottom, 13)
            Divider().overlay(muted.opacity(0.12))
            Button { model.detailsOpen.toggle() } label: {
                HStack { Text("Battery details").font(.system(size: 11, weight: .medium)); Spacer(); Image(systemName: model.detailsOpen ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)) }
                    .foregroundStyle(muted).contentShape(Rectangle()).padding(.vertical, 12)
            }.buttonStyle(.plain)
            if model.detailsOpen {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 10) {
                    compactStat("Voltage", b.voltage.map { String(format: "%.2f V", $0) } ?? "—")
                    compactStat("Current", b.current.map { String(format: "%+.0f mA", $0) } ?? "—")
                    compactStat("Cycle rating", b.designCycles.map { "\($0)" } ?? "—")
                    compactStat("Remaining", capacity(b.remainingCapacity))
                    compactStat("Full capacity", capacity(b.fullCapacity))
                    compactStat("Design capacity", capacity(b.designCapacity))
                }.padding(.bottom, 12)
            }
            Divider().overlay(muted.opacity(0.12))
            HStack(spacing: 6) { Image(systemName: "info.circle"); Text("Adapter rating is a specification, not live output.") }.font(.system(size: 9)).foregroundStyle(muted).padding(.top, 12).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }
    var compactDetailsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { model.detailsOpen = false } label: { Label("Overview", systemImage: "chevron.left") }.buttonStyle(.plain).foregroundStyle(green).font(.system(size: 12, weight: .semibold))
            Text("Battery details").font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(ink)
            if let warning { Text(warning).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(red: 0.83, green: 0.48, blue: 0.23)) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2), alignment: .leading, spacing: 20) {
                compactStat("Voltage", b.voltage.map { String(format: "%.2f V", $0) } ?? "—")
                compactStat("Current", b.current.map { String(format: "%+.0f mA", $0) } ?? "—")
                compactStat("Cycle rating", b.designCycles.map { "\($0)" } ?? "—")
                compactStat("Remaining", capacity(b.remainingCapacity))
                compactStat("Full capacity", capacity(b.fullCapacity))
                compactStat("Design capacity", capacity(b.designCapacity))
            }
            Spacer(minLength: 0)
        }
    }
    func compactStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(muted)
            Text(value).font(.system(size: 17, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func duration(_ minutes: Int) -> String { "\(minutes / 60 > 0 ? "\(minutes / 60)h " : "")\(minutes % 60)m" }
    func capacity(_ value: Double?) -> String { value.map { String(format: "%.0f mAh", $0) } ?? "—" }
    func openBatterySettings() { if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) } }
    var visibleHistory: [HistorySample] {
        let cutoff = Date().addingTimeInterval(-Double(model.historyPeriod) * 3600)
        let own = model.history.filter { $0.date >= cutoff && $0.date <= Date() }
        let system = model.systemHistory.filter { $0.date >= cutoff && $0.date <= Date() }
        // Prefer BattMan samples within 30 seconds of a system point, retaining both sources across gaps.
        var merged: [HistorySample] = []
        var ownIndex = 0
        for sample in system {
            while ownIndex < own.count && own[ownIndex].date < sample.date.addingTimeInterval(-30) { merged.append(own[ownIndex]); ownIndex += 1 }
            if ownIndex < own.count && abs(own[ownIndex].date.timeIntervalSince(sample.date)) <= 30 { continue }
            merged.append(sample)
        }
        if ownIndex < own.count { merged.append(contentsOf: own[ownIndex...]) }
        return merged.sorted { $0.date < $1.date }
    }
    var historyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Battery history").font(.system(size: 23, weight: .semibold, design: theme.font)).foregroundStyle(ink)
                Spacer()
            }
            Picker("History period", selection: $model.historyPeriod) {
                Text("24 hours").tag(24); Text("7 days").tag(168); Text("30 days").tag(720)
            }.pickerStyle(.segmented).labelsHidden()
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
                    historyLegend("Discharging", Color(red: 0.92, green: 0.58, blue: 0.32))
                    historyLegend("Mixed / unknown", muted)
                }
            }.padding(14).background(surface, in: RoundedRectangle(cornerRadius: theme.radius))
            if let error = model.historyError {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 10)).foregroundStyle(Color(red: 0.83, green: 0.48, blue: 0.23)).fixedSize(horizontal: false, vertical: true)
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
            Text("Settings").font(.system(size: 23, weight: .semibold, design: theme.font)).foregroundStyle(ink)
            Picker("Settings section", selection: $model.settingsSection) { Text("Display").tag("Display"); Text("Notifications").tag("Notifications") }.pickerStyle(.segmented).labelsHidden()
            if model.settingsSection == "Display" {
                VStack(alignment: .leading, spacing: 13) {
                    settingsHeader("Appearance", icon: "paintpalette")
                    HStack {
                        Text("Visual theme").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Visual theme", selection: $model.visualTheme) { ForEach(["Midnight", "Aurora", "Ember", "Glacier", "Forest"], id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 160)
                    }
                    HStack {
                        Text("Appearance").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Appearance", selection: $model.appearance) { Text("System").tag("System"); Text("Light").tag("Light"); Text("Dark").tag("Dark") }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
                    }
                    Divider()
                    HStack {
                        Text("Power animation").font(.system(size: 11)).foregroundStyle(ink); Spacer()
                        Picker("Power animation", selection: $model.flowStyle) { Text("Ribbons").tag("Ribbons"); Text("Nodes").tag("Nodes"); Text("Balance").tag("Balance") }.labelsHidden().frame(width: 160)
                    }
                    settingsToggle("Animate power flow", value: $model.animateFlow)
                    settingsToggle("Show percentage in menu bar", value: $model.showPercentage)
                    Text("Motion follows power direction; wattage remains visible when motion is off.").font(.system(size: 10)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }.padding(14).background(surface, in: RoundedRectangle(cornerRadius: theme.radius))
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
            }.padding(12).background(surface, in: RoundedRectangle(cornerRadius: 15))
            }
            Spacer(minLength: 0)
        }
    }
    func settingsHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).foregroundStyle(green); Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(muted) }
    }
    func settingsToggle(_ title: String, value: Binding<Bool>) -> some View {
        HStack { Text(title).font(.system(size: 11)).foregroundStyle(ink); Spacer(); Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(green) }
    }

}

// A simplified emblem designed to remain legible at menu-panel size.
struct SmallBattManLogo: View {
    var body: some View {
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
struct QuietPowerFlow: View {
    let battery: BatterySnapshot
    let animate: Bool
    let style: String
    @Environment(\.battTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var ink: Color { theme.ink }; var muted: Color { theme.muted }; var green: Color { theme.accent }; var surface: Color { theme.surface }
    private var draining: Bool { (battery.current ?? 0) < -50 }
    private var drawColor: Color { theme.system }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Power balance").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                Spacer()
                if let updated = battery.updatedAt { Text("Updated " + updated.formatted(date: .omitted, time: .standard)).font(.system(size: 9)).foregroundStyle(muted).monospacedDigit() }
                else { Text("Unavailable").font(.system(size: 9)).foregroundStyle(muted) }
            }.padding(.bottom, 9)
            powerRow(battery.connected ? "Adapter input" : "Adapter disconnected", battery.connected ? battery.adapterInput : nil, "powerplug", muted, battery.connected ? (battery.adapterWatts.map { String(format: "%.0f W rated", $0) } ?? "Rating unavailable") : "")
            Divider().overlay(muted.opacity(0.10))
            powerRow(!battery.available || battery.current == nil ? "Battery flow" : draining ? "From battery" : battery.charging ? "To battery" : "Battery flow", battery.watts, "battery.100.bolt", green, draining ? "Battery supplying power" : "")
            Divider().overlay(muted.opacity(0.10))
            powerRow("System draw", battery.systemWatts, "laptopcomputer", drawColor, "")
            PowerDiagram(battery: battery, style: style, moving: animate && !reduceMotion, reduceMotion: reduceMotion).frame(height: 60).padding(.top, 8)
            if draining && battery.connected { Text("Battery is supporting your Mac while plugged in.").font(.system(size: 9)).foregroundStyle(muted).padding(.top, 3) }
        }.padding(14).background(surface.opacity(0.72), in: RoundedRectangle(cornerRadius: theme.radius))
        .accessibilityElement(children: .combine)
    }
    func powerRow(_ title: String, _ value: Double?, _ icon: String, _ color: Color, _ subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(ink)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 9)).foregroundStyle(muted).lineLimit(1) }
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.map { String(format: "%.1f", $0) } ?? "—").font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(ink)
                Text("W").font(.system(size: 10)).foregroundStyle(muted)
            }.fixedSize()
        }.frame(height: 42)
    }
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
                else if counts[1] * 2 > total { color = Color(red: 0.92, green: 0.58, blue: 0.32) }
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
    @Environment(\.battTheme) private var theme
    private var charge: Bool { battery.available && battery.charging && (battery.current ?? 0) > 50 }
    private var drain: Bool { battery.available && (battery.current ?? 0) < -50 }
    private var scale: Double { max(20, (max(battery.watts ?? 0, battery.systemWatts ?? 0) / 20).rounded(.up) * 20) }
    var body: some View {
        VStack(spacing: 5) {
            switch style {
            case "Nodes":
                NodeTopology(battery: battery, moving: moving, reduceMotion: reduceMotion)
            case "Balance":
                FlowLane(source: drain ? "Discharge" : "Charge", target: "Battery", value: battery.watts, scale: scale, color: theme.accent, mode: "Balance", moving: moving && (charge || drain), reverse: drain, reduceMotion: reduceMotion)
                FlowLane(source: "System", target: "Draw", value: battery.systemWatts, scale: scale, color: theme.system, mode: "Bars", moving: moving && battery.available && battery.systemWatts != nil, reverse: false, reduceMotion: reduceMotion)
            default:
                FlowLane(source: drain ? "Battery → Mac" : "To battery", target: battery.watts.map { String(format: "%.1f W", $0) } ?? "—", value: battery.watts, scale: scale, color: theme.accent, mode: "Ribbons", moving: moving && (charge || drain), reverse: false, reduceMotion: reduceMotion)
                FlowLane(source: "System draw", target: battery.systemWatts.map { String(format: "%.1f W", $0) } ?? "—", value: battery.systemWatts, scale: scale, color: theme.system, mode: "Ribbons", moving: moving && battery.available && battery.systemWatts != nil, reverse: false, reduceMotion: reduceMotion)
            }
        }.accessibilityElement(children: .ignore)
         .accessibilityLabel("Power diagram, \(style). Battery \(drain ? "discharging" : charge ? "charging" : "steady or unavailable"). Values are shown above.")
    }
}
struct NodeTopology: View {
    let battery: BatterySnapshot
    let moving: Bool
    let reduceMotion: Bool
    @Environment(\.battTheme) private var theme
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let adapter = CGPoint(x: w * 0.5, y: 10)
            let batteryPoint = CGPoint(x: w * 0.18, y: h - 15)
            let mac = CGPoint(x: w * 0.82, y: h - 15)
            let charging = battery.connected && battery.charging && (battery.current ?? 0) > 50
            let draining = battery.available && (battery.current ?? 0) < -50
            let adapterActive = battery.connected && (battery.adapterInput ?? 0) > 0.1
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving || (!charging && !draining && !adapterActive))) { timeline in
                    Canvas { context, _ in
                        func line(_ from: CGPoint, _ to: CGPoint, _ color: Color, _ active: Bool) {
                            var p = Path(); p.move(to: from); p.addLine(to: to)
                            context.stroke(p, with: .color(active ? color.opacity(0.5) : theme.muted.opacity(0.16)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            if active && moving {
                                let cycle = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.0)
                                if cycle < 3.2 {
                                    let t = cycle / 3.2, fade = min(1, t * 7, (1 - t) * 7)
                                    let x = from.x + (to.x - from.x) * t, y = from.y + (to.y - from.y) * t
                                    context.fill(Path(ellipseIn: CGRect(x: x-3, y: y-3, width: 6, height: 6)), with: .color(color.opacity(fade)))
                                }
                            }
                        }
                        line(adapter, batteryPoint, theme.accent, charging)
                        line(adapter, mac, theme.system, adapterActive)
                        line(batteryPoint, mac, theme.accent, draining)
                    }
                }
                node("Adapter", active: battery.connected).position(adapter)
                node("Battery", active: battery.available).position(batteryPoint)
                node("Mac", active: battery.available).position(mac)
            }
        }.accessibilityElement(children: .ignore)
         .accessibilityLabel("Adapter, battery and Mac. \(battery.charging ? "Charging battery." : (battery.current ?? 0) < -50 ? "Battery supplying Mac." : "Battery flow is steady.")")
    }
    func node(_ title: String, active: Bool) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(active ? theme.ink : theme.muted)
            .padding(.horizontal, 7).padding(.vertical, 4).background(theme.surface, in: Capsule())
    }
}
struct FlowLane: View {
    let source: String
    let target: String
    let value: Double?
    let scale: Double
    let color: Color
    let mode: String
    let moving: Bool
    let reverse: Bool
    let reduceMotion: Bool
    @Environment(\.battTheme) private var theme
    var fraction: CGFloat { CGFloat(max(0, min(1, (value ?? 0) / max(scale, 1)))) }
    var body: some View {
        HStack(spacing: 6) {
            Text(source).font(.system(size: 9, weight: .medium)).foregroundStyle(theme.muted).lineLimit(1).frame(width: mode == "Ribbons" ? 100 : 60, alignment: .leading).minimumScaleFactor(0.8)
            GeometryReader { geo in
                let width = max(0, geo.size.width)
                let midpoint = width / 2
                let amount = mode == "Balance" ? fraction * midpoint : fraction * width
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.muted.opacity(0.16)).frame(height: mode == "Ribbons" ? 11 : 4)
                    if mode == "Balance" {
                        Rectangle().fill(theme.muted.opacity(0.6)).frame(width: 1, height: 14).offset(x: midpoint)
                        Capsule().fill(color.opacity(0.70)).frame(width: amount, height: 6).offset(x: reverse ? midpoint - amount : midpoint)
                    } else if mode == "Nodes" {
                        Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(color).offset(x: 0)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(color).offset(x: max(0, width - 7))
                    } else {
                        Capsule().fill(color.opacity(mode == "Ribbons" ? 0.42 : 0.7)).frame(width: mode == "Ribbons" && fraction > 0 ? width : amount, height: mode == "Ribbons" ? max(2, 2 + fraction * 10) : 5)
                    }
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving)) { timeline in
                        Canvas { context, size in
                            let cycle = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.0)
                            if cycle < 3.2 {
                                let t = cycle / 3.2
                                let start: CGFloat = mode == "Balance" ? (reverse ? midpoint : midpoint) : 0
                                let length: CGFloat = mode == "Balance" ? amount : mode == "Nodes" || mode == "Ribbons" ? width : amount
                                let point = start + (reverse ? -1 : 1) * length * t
                                let fade = min(1, t * 7, (1-t) * 7)
                                let glow = CGRect(x: point - (reverse ? 0 : 20), y: size.height / 2 - 4, width: 20, height: 8)
                                context.fill(Path(roundedRect: glow, cornerRadius: 4), with: .color(color.opacity(0.24 * fade)))
                                context.fill(Path(ellipseIn: CGRect(x: point - 3, y: size.height/2 - 3, width: 6, height: 6)), with: .color(color.opacity(fade)))
                            }
                        }
                    }.opacity(moving ? 1 : 0).animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: moving)
                }.frame(height: geo.size.height)
            }.frame(height: 20)
            Text(target).font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.muted).monospacedDigit().lineLimit(1).frame(width: 55, alignment: .trailing).minimumScaleFactor(0.8)
        }.frame(height: 25)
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
        popover.contentViewController = NSHostingController(rootView: Dashboard(model: model))
        model.onUpdate = { [weak self] in self?.updateStatus() }
        updateStatus()
        if CommandLine.arguments.contains("--preview") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.togglePopover() } }
    }
    func updateStatus() {
        let b = model.battery
        statusItem.button?.image = batteryIcon(level: b.level, charging: b.charging, available: b.available)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = model.showPercentage ? (b.available ? " \(b.level)% · Preview" : " — · Preview") : " Preview"
    }
    func batteryIcon(level: Int, charging: Bool, available: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 23, height: 13), flipped: false) { _ in
            NSColor.black.setStroke()
            let outline = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 1.5, width: 19, height: 10), xRadius: 2.6, yRadius: 2.6)
            outline.lineWidth = 1.2
            outline.stroke()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 20.4, y: 4.5, width: 1.8, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
            let fillWidth = 16 * CGFloat(max(0, min(level, 100))) / 100
            if available && fillWidth > 0 {
                NSBezierPath(roundedRect: NSRect(x: 2.25, y: 3, width: fillWidth, height: 7), xRadius: min(1.4, fillWidth / 2), yRadius: 1.4).fill()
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
        image.isTemplate = true
        image.accessibilityDescription = available ? "Battery \(level) percent\(charging ? ", charging" : "")" : "Battery unavailable"
        return image
    }
    func popoverDidClose(_ notification: Notification) { model.popoverVisible = false }
    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) } else if let button = statusItem.button { model.refresh(); if let screen = button.window?.screen { model.availableSize = screen.visibleFrame.size }; model.popoverVisible = true; popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { [weak self, weak button] in
                guard let window = self?.popover.contentViewController?.view.window,
                      let screen = button?.window?.screen else { return }
                let visible = screen.visibleFrame
                let frame = window.frame
                let x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
                let y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
                window.setFrameOrigin(NSPoint(x: x, y: y))
            } }
    }
}

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--inspect-system-history") {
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
        print("BattMan Compare: battery, runtime, and history checks passed")
    } else {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
