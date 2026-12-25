import SwiftUI
import UserNotifications

// The phone speaks up once before each saved event. It does this alone: nothing is sent anywhere.

extension GuideEvent {
    /// Three hours before the start. For a morning event that is 18:00 the evening before, and
    /// without a listed time 10:00 that day. A midnight opening still belongs to its evening: 21:00.
    var reminder: Date? {
        guard let start else { return IslandDay.clock(openingDay,"10:00") }
        let morning = programme.nextDay != true && IslandDay.calendar.component(.hour,from:start) < 12
        return morning ? IslandDay.clock(IslandDay.shift(openingDay,-1),"18:00") : start.addingTimeInterval(-3 * 3600)
    }

    var reminderTitle: String { title.localizedStandardContains(place.name) ? title : title + ", " + place.name }

    /// Read when the reminder arrives. The listed time can have changed by then.
    var reminderText: String {
        let time = if let start = programme.start {
            if programme.nextDay == true {
                (programme.tags.contains("dance") ? "Doors from " : "At ") + (start == "00:00" ? "midnight" : start)
            } else { (start < "12:00" ? "Tomorrow from " : "Today from ") + start }
        } else { "Today. Time unconfirmed" }
        return time + ". Check the time before you go."
    }
}

@Observable @MainActor
final class PlanReminders {
    static let shared = PlanReminders()

    /// The answer was no, then or later in Settings.
    private(set) var refused = false
    /// The event of a tapped reminder, until the guide has opened it.
    var tapped: String?
    @ObservationIgnored private let taps = ReminderTaps()
    @ObservationIgnored private var last: Task<Void,Never>?
    /// iOS keeps no more than this many waiting.
    private static let limit = 64

    /// Has to happen before the app has started, or the tap that starts it goes unheard.
    func listen() {
        guard GuideStore.live else { return }
        UNUserNotificationCenter.current().delegate = taps
    }

    /// Makes what waits on the phone match the plans: added, moved and removed. In order, so the last call counts.
    func match(_ plans: [GuideEvent], asking: Bool) {
        #if DEBUG
        if GuideStore.testing { refused = ProcessInfo.processInfo.environment["LOFFICIEL_REMINDERS"] == "off" }
        #endif
        guard GuideStore.live else { return }
        last = Task { [last] in
            await last?.value
            await arrange(plans,asking:asking)
        }
    }

    private func arrange(_ plans: [GuideEvent], asking: Bool) async {
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined, asking {
            do { _ = try await center.requestAuthorization(options:[.alert,.sound]) }
            catch { Diagnostics.degraded("reminders",subject:"permission",error) }
            status = await center.notificationSettings().authorizationStatus
        }
        refused = status == .denied

        let ahead = plans.compactMap { event in event.reminder.map { (event:event,at:$0) } }
            .filter { $0.at > .now }.sorted { $0.at < $1.at }.prefix(Self.limit)
        let wanted = Set(ahead.map { $0.event.id })
        // The app leaves no other notices, so whatever isn't in the plans goes.
        let waiting = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers:waiting.filter { !wanted.contains($0) })
        guard status == .authorized else { return }
        for (event,at) in ahead {
            let notice = UNMutableNotificationContent()
            notice.title = event.reminderTitle
            notice.body = event.reminderText
            notice.sound = .default
            // Time to go, not a clock time: plans are often made before the flight, in another time zone.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval:max(1,at.timeIntervalSinceNow),repeats:false)
            do { try await center.add(UNNotificationRequest(identifier:event.id,content:notice,trigger:trigger)) }
            catch { Diagnostics.degraded("reminders",subject:event.id,error) }
        }
    }
}

/// iOS calls this from any thread, so only the event's id crosses over.
private final class ReminderTaps: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.identifier
        Task { @MainActor in
            PlanReminders.shared.tapped = id
            done()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void) {
        show([.banner,.list,.sound])
    }
}
