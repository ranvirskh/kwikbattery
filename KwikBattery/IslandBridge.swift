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

    /// Calls `open` whenever Isle (or anyone) asks for the panel: where to hang it, and whether to show just the summary.
    static func onPanelRequest(_ open: @escaping @MainActor (IslandLink.PanelRequest) -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(IslandLink.showPanelNotification), object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let request = IslandLink.parsePanelRequest(note.userInfo) else { return }
                open(request)
            }
        }
    }

    /// Calls `close` when Isle says its island has closed, so the summary it asked for doesn't outlive it.
    static func onPanelHide(_ close: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(IslandLink.hidePanelNotification), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { close() }
        }
    }
}
