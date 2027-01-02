import Foundation
import UserNotifications
import AppKit

/// Posts a macOS notification when a run finishes while Candy is in the
/// background, and opens that session when the banner is clicked.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    var onOpenSession: ((String) -> Void)?
    private var authorized = false

    func setup() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in Notifier.shared.authorized = granted }
        }
    }

    /// First readable line of a reply: markdown markers dropped, whitespace
    /// collapsed, clipped to 120 characters.
    static func firstLine(_ text: String) -> String {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#>-*+|".contains(first) {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }
            if line.isEmpty || line.hasPrefix("```") { continue }
            line = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            if line.count > 120 { line = String(line.prefix(119)) + "…" }
            return line
        }
        return ""
    }

    func notifyFinished(sessionID: String, title: String, body: String) {
        guard authorized, Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "回答完成"
        content.subtitle = title
        content.body = body
        content.sound = .default
        content.userInfo = ["session": sessionID]
        let req = UNNotificationRequest(identifier: "candy-" + sessionID + "-" + UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let sid = response.notification.request.content.userInfo["session"] as? String {
            Task { @MainActor in
                NSApp.activate(ignoringOtherApps: true)
                Notifier.shared.onOpenSession?(sid)
            }
        }
        completionHandler()
    }
}

/// Unread count shown as the Dock tile badge; cleared when Candy becomes active.
@MainActor
final class DockBadge {
    static var count = 0

    /// Kept for call-site compatibility; the activation-time clear lives in
    /// CandyApp's didBecomeActive handler where the AppStore is in scope.
    static func install() {}

    static func set(_ n: Int) {
        // @MainActor: always called from the main actor.
        count = max(0, n)
        // Only badgeLabel is supported for the application dock tile:
        // showsApplicationBadge is not implemented there on macOS 27 (it logs
        // "not yet implemented for the NSApp dockTile"), and setting the label
        // alone updates the badge.
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        NSApp.dockTile.display()
    }

    static func increment() { set(count + 1) }

    static func clear() { set(0) }
}
