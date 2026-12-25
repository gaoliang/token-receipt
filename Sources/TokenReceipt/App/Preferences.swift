import Foundation
import ReceiptCore

struct Preferences: Codable {
    static let intervals = [5, 10, 15, 30, 60]
    static let thresholds = [0, 5, 10, 20, 25]
    var skin: Skin = .ivory
    var roll: Roll = .warm
    var destination: Destination = .both
    var sound = true
    var pinned = false
    var taught = false
    var items = Item.normal
    var mode = DisplayMode.today
    var dayPercent = false
    var monthPercent = false
    var minutes = 5
    var hour: Int?
    var calibration: DockPosition?
    var alert = 1
    var dollars = 100
    var percentage = 10
    var auto = true
    var installWhenIdle = false
    var lowQuota = 0
    var agents: Set<LocalAgent> = []
    var agentFolders = [String: URL]()
    var display = OverviewDisplay()
    var thermalPrinterID: String?
    var thermalPrinterName: String?
    var thermalDensity: X6Protocol.Density = .normal
    var thermalPrintOnTear = false
}

// Prior builds encoded Chinese UI labels. Accept them on read and always
// write stable identifiers. Unknown values reset only the affected setting.
extension Preferences {
    private enum LegacyDisplay: CodingKey { case grouping, showAccountWeek, showAgentHours }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decode(T.self, forKey: key)) ?? fallback
        }
        let oldSkin = read(.skin, "")
        let oldRoll = read(.roll, "")
        let oldDestination = read(.destination, "")
        skin = Skin.allCases.first { $0.rawValue == oldSkin || $0.chineseTitle == oldSkin } ?? skin
        roll = Roll.allCases.first { $0.rawValue == oldRoll || $0.chineseTitle == oldRoll } ?? roll
        destination =
            Destination.allCases.first {
                $0.rawValue == oldDestination || $0.chineseTitle == oldDestination
            } ?? destination
        if let stored = try? c.decode([String].self, forKey: .items) {
            items = Set(
                Item.allCases.filter { stored.contains($0.rawValue) || stored.contains($0.chineseTitle) })
        }
        sound = read(.sound, sound)
        pinned = read(.pinned, pinned)
        taught = read(.taught, taught)
        mode = read(.mode, mode)
        dayPercent = read(.dayPercent, dayPercent)
        monthPercent = read(.monthPercent, monthPercent)
        let interval = read(.minutes, minutes)
        if Self.intervals.contains(interval) { minutes = interval }
        if let h = try? c.decode(Int.self, forKey: .hour), (0...23).contains(h) { hour = h }
        calibration = try? c.decode(DockPosition.self, forKey: .calibration)
        let choice = read(.alert, alert)
        if (0...2).contains(choice) { alert = choice }
        let amount = read(.dollars, dollars)
        if (1...1_000_000).contains(amount) { dollars = amount }
        let step = read(.percentage, percentage)
        if (1...100).contains(step) { percentage = step }
        auto = read(.auto, auto)
        installWhenIdle = read(.installWhenIdle, installWhenIdle)
        agents = Set(read(.agents, [String]()).compactMap(LocalAgent.init(rawValue:)))
        agentFolders = read(.agentFolders, agentFolders).filter { $0.value.isFileURL }
        display = read(.display, display)
        if !c.contains(.display), let old = try? decoder.container(keyedBy: LegacyDisplay.self) {
            if let grouping = try? old.decode(AgentGrouping.self, forKey: .grouping), grouping != .agent {
                display.grouping = grouping
                display.sections.insert(.models)
            }
            if (try? old.decode(Bool.self, forKey: .showAccountWeek)) == true {
                display.charts.insert(.accountWeek)
            }
            if (try? old.decode(Bool.self, forKey: .showAgentHours)) == true {
                display.charts.formUnion(agents.map(OverviewChart.hours))
            }
        }
        let threshold = read(.lowQuota, lowQuota)
        if Self.thresholds.contains(threshold) { lowQuota = threshold }
        thermalPrinterID = try? c.decode(String.self, forKey: .thermalPrinterID)
        thermalPrinterName = try? c.decode(String.self, forKey: .thermalPrinterName)
        thermalDensity = read(.thermalDensity, thermalDensity)
        thermalPrintOnTear = read(.thermalPrintOnTear, thermalPrintOnTear)
    }
}
