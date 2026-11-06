//
//  IslandBridge.swift
//  KwikBattery
//
//  The app half of KwikBattery's connection to Isle (see IslandLink for the messages). It only ever does anything when Isle is
//  installed and running; without Isle KwikBattery behaves exactly as before.
//

import AppKit

@MainActor
enum IslandBridge {
    /// Isle is running and new enough to understand our messages.
    static var isleIsRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: IslandLink.isleBundleID).contains {
            $0.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary }.map { IslandLink.supportsIntegration($0) } ?? false
        }
    }

    /// Mirrors one of KwikBattery's alerts as an Isle pop-up. No-op when Isle isn't running or the user switched it off.
    static func forward(alertID: String, title: String, body: String) {
        guard AppSettings.showAlertsInIsle, isleIsRunning else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(IslandLink.popupNotification), object: nil,
            userInfo: IslandLink.popupInfo(alertID: alertID, title: title, body: body), deliverImmediately: true)
    }

    private static var summaryLiveWork: DispatchWorkItem?

    /// Sends Isle the current battery summary (level, time left, power flow) and keeps live 1-second readings going for a few
    /// seconds, so the card Isle draws moves like KwikBattery's own panel. Isle asks again every couple of seconds while its card is open.
    static func publishSummary() {
        guard AppSettings.showAlertsInIsle, isleIsRunning else { return }
        BatteryMonitor.shared.setLiveUpdates(true)
        summaryLiveWork?.cancel()
        let stop = DispatchWorkItem { BatteryMonitor.shared.setLiveUpdates(false) }
        summaryLiveWork = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: stop)

        let info = BatteryMonitor.shared.info
        guard info.hasBattery else { return }
        let time = timeText(for: info)
        let state: String
        switch info.state {
        case .charging: state = "charging"
        case .discharging: state = "discharging"
        case .full: state = "full"
        case .notCharging: state = "onAC"
        case .noBattery: state = "noBattery"
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(IslandLink.summaryNotification), object: nil,
            userInfo: IslandLink.summaryInfo(percent: info.percentage, state: state, timeTitle: time.title, timeValue: time.value,
                                             watts: info.systemLoadWatts, pluggedIn: info.isPluggedIn, adapterWatts: info.adapterWatts),
            deliverImmediately: true)
    }

    /// The same "time left" / "until full" the panel's headline card shows.
    private static func timeText(for info: BatteryInfo) -> (title: String, value: String) {
        let title = info.state == .charging ? "UNTIL FULL" : "TIME LEFT"
        switch info.state {
        case .charging:
            return (title, info.timeToFullMinutes.map { Format.duration(minutes: $0) } ?? "Calculating")
        case .discharging:
            let minutes = RunTimeStore.shared.timeToEmpty(for: info, smooth: AppSettings.smoothTimeEstimate)
            return (title, minutes.map { Format.duration(minutes: $0) } ?? "Calculating")
        case .full: return (title, "Full")
        case .notCharging: return (title, "On AC")
        case .noBattery: return (title, "—")
        }
    }

    /// Answers Isle's request for a battery summary.
    static func onSummaryRequest() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(IslandLink.summaryRequestNotification), object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard IslandLink.isSummaryRequest(note.userInfo) else { return }
                publishSummary()
            }
        }
    }

    /// Calls `open` whenever Isle (or anyone) asks for the panel. `anchor` is where to hang it, when Isle said where its icon is.
    static func onPanelRequest(_ open: @escaping @MainActor (CGRect?) -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(IslandLink.showPanelNotification), object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let request = IslandLink.parsePanelRequest(note.userInfo) else { return }
                open(request.anchor)
            }
        }
    }
}
