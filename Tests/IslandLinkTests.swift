//
//  IslandLinkTests.swift
//  KwikBattery
//
//  Checks for KwikBattery's connection to Isle (IslandLink.swift). Run with:
//      bash build.sh --test
//

import Foundation
import CoreGraphics

@main
struct IslandLinkTests {
    static var checks = 0
    static var failures = 0

    static func check(_ ok: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
        checks += 1
        if !ok() {
            failures += 1
            print("  FAIL (line \(line)): \(message)")
        }
    }

    static func main() {
        // --- Isle asks for the panel ---------------------------------------------------------------------------------
        let good = IslandLink.parsePanelRequest(["v": 1, "source": "isle", "x": 100.0, "y": 800.0, "w": 40.0, "h": 14.0])
        check(good?.anchor == CGRect(x: 100, y: 800, width: 40, height: 14), "a version 1 request carries its anchor")

        check(IslandLink.parsePanelRequest(["v": 1])?.anchor == nil, "no rectangle: panel still opens, from the menu bar item")
        check(IslandLink.parsePanelRequest(["v": 1, "x": 1.0, "y": 1.0, "w": 0.0, "h": 10.0]) == IslandLink.PanelRequest(anchor: nil),
              "a zero-width anchor is dropped, not trusted")
        check(IslandLink.parsePanelRequest(["v": 1, "x": Double.nan, "y": 1.0, "w": 5.0, "h": 5.0])?.anchor == nil, "NaN anchor is dropped")
        check(IslandLink.parsePanelRequest(["v": 1, "x": 1.0, "y": 1.0, "w": 99_999.0, "h": 5.0])?.anchor == nil, "an absurdly wide anchor is dropped")
        check(IslandLink.parsePanelRequest(["v": 1, "x": 9_999_999.0, "y": 1.0, "w": 5.0, "h": 5.0])?.anchor == nil, "an off-the-map anchor is dropped")
        check(IslandLink.parsePanelRequest(["v": 2, "x": 1.0, "y": 1.0, "w": 5.0, "h": 5.0]) == nil, "an unknown version is ignored entirely")
        check(IslandLink.parsePanelRequest(nil) == nil, "a message with no payload is ignored")
        check(IslandLink.parsePanelRequest(["x": 1.0, "y": 1.0, "w": 5.0, "h": 5.0]) == nil, "a message with no version is ignored")

        // --- Isle asks for the battery summary -----------------------------------------------------------------------------
        check(IslandLink.isSummaryRequest(["v": 1]), "a version 1 summary request is answered")
        check(!IslandLink.isSummaryRequest(["v": 2]) && !IslandLink.isSummaryRequest(nil) && !IslandLink.isSummaryRequest([:]),
              "anything else is not")
        let summary = IslandLink.summaryInfo(percent: 33, state: "discharging", timeTitle: "TIME LEFT", timeValue: "56m",
                                             watts: 14.1, pluggedIn: false, adapterWatts: nil)
        check(summary["percent"] as? Int == 33 && summary["state"] as? String == "discharging", "summary carries level and state")
        check(summary["timeTitle"] as? String == "TIME LEFT" && summary["timeValue"] as? String == "56m", "summary carries time left")
        check(summary["watts"] as? Double == 14.1 && summary["sourceTitle"] as? String == "Battery" && summary["sourceDetail"] as? String == "33%",
              "on battery the source is the battery at its level")
        let plugged = IslandLink.summaryInfo(percent: 80, state: "charging", timeTitle: "UNTIL FULL", timeValue: "40m",
                                             watts: 60, pluggedIn: true, adapterWatts: 96)
        check(plugged["sourceTitle"] as? String == "Adapter" && plugged["sourceDetail"] as? String == "96 W", "plugged in the source is the adapter")
        check(IslandLink.summaryInfo(percent: 80, state: "full", timeTitle: "T", timeValue: "V", watts: nil, pluggedIn: true,
                                     adapterWatts: nil)["sourceDetail"] as? String == "Plugged in", "an adapter with no rating still reads sensibly")
        check(IslandLink.summaryInfo(percent: 150, state: "full", timeTitle: "T", timeValue: "V", watts: nil, pluggedIn: false, adapterWatts: nil)["percent"] as? Int == 100,
              "a level above 100 is clamped")
        check(IslandLink.summaryInfo(percent: -4, state: "full", timeTitle: "T", timeValue: "V", watts: nil, pluggedIn: false, adapterWatts: nil)["percent"] as? Int == 0,
              "a negative level is clamped")
        check(IslandLink.summaryInfo(percent: 5, state: "full", timeTitle: "T", timeValue: "V", watts: .nan, pluggedIn: false, adapterWatts: nil)["watts"] == nil,
              "a NaN wattage is left out")
        check(IslandLink.summaryInfo(percent: 5, state: "full", timeTitle: "T", timeValue: "V", watts: 5_000, pluggedIn: false, adapterWatts: nil)["watts"] == nil,
              "an absurd wattage is left out")
        check((IslandLink.summaryInfo(percent: 5, state: "full", timeTitle: String(repeating: "t", count: 40), timeValue: "V",
                                      watts: nil, pluggedIn: false, adapterWatts: nil)["timeTitle"] as? String)?.count == 12, "long text is cut short")

        // --- KwikBattery tells Isle about an alert --------------------------------------------------------------------
        let low = IslandLink.popupInfo(alertID: "low", title: "Battery Low", body: "20% left")
        check(low["v"] as? Int == 1 && low["source"] as? String == "kwikbattery", "pop-up names its version and sender")
        check(low["id"] as? String == "low" && low["symbol"] as? String == "battery.25percent", "low battery gets its id and icon")
        check(low["title"] as? String == "Battery Low" && low["subtitle"] as? String == "20% left", "title and body carry over")

        check(IslandLink.popupInfo(alertID: "low", title: "T", body: "")["subtitle"] == nil, "an empty body sends no subtitle")
        check((IslandLink.popupInfo(alertID: "x", title: String(repeating: "t", count: 90), body: "")["title"] as? String)?.count == 40, "title is cut to 40")
        check((IslandLink.popupInfo(alertID: "x", title: "T", body: String(repeating: "b", count: 200))["subtitle"] as? String)?.count == 80, "body is cut to 80")

        check(IslandLink.sanitizedID("test-3F2A") == "test-3F2A", "a plain id is kept")
        check(IslandLink.sanitizedID("sleep drain/now é") == "sleep-drain-now--", "spaces, slashes and non-ASCII become dashes")
        check(IslandLink.sanitizedID("").isEmpty == false, "an empty id still yields a valid one")
        check(IslandLink.sanitizedID(String(repeating: "a", count: 100)).count == 64, "ids are cut to 64")

        for id in ["full", "low", "health", "slow", "hot", "weak-charger", "paused", "something-new"] {
            let symbol = IslandLink.symbol(forAlert: id)
            check(!symbol.isEmpty && symbol.allSatisfy { $0.isASCII && (($0.isLetter && $0.isLowercase) || $0.isNumber || $0 == ".") },
                  "icon for \(id) is a plain symbol name (Isle's rule)")
        }

        // --- Which apps understand the protocol -----------------------------------------------------------------------------
        check(IslandLink.supportsIntegration(["IslandIntegration": 1]), "an app that declares version 1 is supported")
        check(IslandLink.supportsIntegration(["IslandIntegration": 3]), "a newer version is supported")
        check(!IslandLink.supportsIntegration(["IslandIntegration": 0]), "version 0 is not")
        check(!IslandLink.supportsIntegration(["IslandIntegration": "1"]), "a non-number is not")
        check(!IslandLink.supportsIntegration([:]) && !IslandLink.supportsIntegration(nil), "an app that says nothing is an older app")

        print("\n\(checks) checks, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
