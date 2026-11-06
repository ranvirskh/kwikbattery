//
//  IslandLink.swift
//  KwikBattery
//
//  The pure half of KwikBattery's connection to Isle (the notch app). Foundation and CoreGraphics only, so
//  `bash build.sh --test` can compile and check it on its own. The app half is IslandBridge.swift.
//
//  Two messages, both DistributedNotificationCenter notifications. Any process can post those, so both directions validate
//  everything and the worst a stranger can do is show a short line (to Isle) or open the battery panel (here).
//    KwikBattery -> Isle: a pop-up for a battery alert ("Battery Low", "Charging Slowly", …).
//    Isle -> KwikBattery: "open the panel", with where Isle's battery icon is so the panel can hang from it.
//

import Foundation
import CoreGraphics

enum IslandLink {
    static let isleBundleID = "local.isle.app"
    static let popupNotification = "com.ranvirskh.island.popup"
    static let showPanelNotification = "com.kwikbattery.showPanel"
    /// Isle asks for a fresh snapshot of the battery summary it draws in its island.
    static let summaryRequestNotification = "com.kwikbattery.requestSummary"
    /// KwikBattery's answer; Isle validates it (see KwikBatterySummary there).
    static let summaryNotification = "com.ranvirskh.island.battery"
    static let version = 1
    /// Info.plist key under which an app says which version of this protocol it understands (Isle, KwikBattery and Glance 2 all use it).
    static let integrationKey = "IslandIntegration"

    /// True when the app's Info.plist says it understands this protocol. An older Isle that doesn't would just drop our messages.
    static func supportsIntegration(_ infoDictionary: [String: Any]?) -> Bool {
        ((infoDictionary?[integrationKey] as? Int) ?? 0) >= version
    }

    // MARK: - Isle asks KwikBattery to open its panel

    struct PanelRequest: Equatable {
        /// Where Isle's battery icon is, in AppKit screen coordinates. nil: open the panel from the menu bar item as usual.
        var anchor: CGRect?
    }

    /// nil unless the message is a version 1 request. A malformed or absurd anchor is dropped, not rejected: the panel still opens.
    static func parsePanelRequest(_ info: [AnyHashable: Any]?) -> PanelRequest? {
        guard (info?["v"] as? Int) == version else { return nil }
        guard let x = info?["x"] as? Double, let y = info?["y"] as? Double,
              let w = info?["w"] as? Double, let h = info?["h"] as? Double,
              [x, y, w, h].allSatisfy(\.isFinite),
              abs(x) < 100_000, abs(y) < 100_000, (1...2_000).contains(w), (1...1_000).contains(h)
        else { return PanelRequest(anchor: nil) }
        return PanelRequest(anchor: CGRect(x: x, y: y, width: w, height: h))
    }

    // MARK: - Isle asks for the battery summary

    static func isSummaryRequest(_ info: [AnyHashable: Any]?) -> Bool { (info?["v"] as? Int) == version }

    /// The snapshot Isle draws as its battery card: level, time left and power flow. All strings are short and plain, because Isle
    /// shows them as they are. `state` is one of charging, discharging, full, onAC, noBattery.
    static func summaryInfo(percent: Int, state: String, timeTitle: String, timeValue: String, watts: Double?,
                            pluggedIn: Bool, adapterWatts: Int?) -> [String: Any] {
        var info: [String: Any] = [
            "v": version,
            "source": "kwikbattery",
            "percent": min(100, max(0, percent)),
            "state": state,
            "timeTitle": String(timeTitle.prefix(12)),
            "timeValue": String(timeValue.prefix(12)),
            "sourceTitle": pluggedIn ? "Adapter" : "Battery",
            "sourceDetail": pluggedIn ? (adapterWatts.map { "\($0) W" } ?? "Plugged in") : "\(min(100, max(0, percent)))%",
        ]
        if let watts, watts.isFinite, watts >= 0, watts < 1_000 { info["watts"] = watts }
        return info
    }

    // MARK: - KwikBattery tells Isle about an alert

    /// The userInfo for an Isle pop-up showing one of KwikBattery's alerts. `alertID` is the alert's own id ("low", "full", …).
    static func popupInfo(alertID: String, title: String, body: String) -> [String: Any] {
        var info: [String: Any] = [
            "v": version,
            "source": "kwikbattery",
            "id": sanitizedID(alertID),
            "symbol": symbol(forAlert: alertID),
            "title": String(title.prefix(40)),
        ]
        let subtitle = String(body.prefix(80))
        if !subtitle.isEmpty { info["subtitle"] = subtitle }
        return info
    }

    /// Isle accepts 1–64 of A–Z a–z 0–9 . _ - ; anything else becomes "-".
    static func sanitizedID(_ id: String) -> String {
        let cleaned = String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) ? $0 : "-" }.prefix(64))
        return cleaned.isEmpty ? "alert" : cleaned
    }

    static func symbol(forAlert id: String) -> String {
        switch id {
        case "full": return "battery.100percent.bolt"
        case "low": return "battery.25percent"
        case "health": return "heart.text.square"
        case "slow": return "tortoise.fill"
        case "hot": return "thermometer.high"
        case "weak-charger": return "bolt.slash.fill"
        case "paused": return "pause.circle.fill"
        default: return "battery.100percent"
        }
    }
}
