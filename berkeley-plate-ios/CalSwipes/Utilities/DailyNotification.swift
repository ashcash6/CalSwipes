import Foundation
import UserNotifications
import os

private let notifLog = Logger(subsystem: "CalSwipes", category: "DailyNotification")

/// One local notification per day, at 11:00 AM Berkeley time, with the best lunch pick
/// at the user's usual dining hall.
///
/// Rules (by design):
/// - Never more than one per day: there is only ever ONE pending request, under a single
///   fixed identifier, and it is only scheduled for a time that hasn't passed yet.
/// - Only sent on days with a real published menu. Nothing is sent when the halls are
///   closed (breaks, holidays) or the menu isn't out yet — no generic filler.
/// - Off until the user opts in (Today-tab card or Profile toggle).
/// - Purely local (no server, no push certificates).
@MainActor
final class DailyNotification: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DailyNotification()

    nonisolated static let enabledKey = "dailyPickNotif.enabled"
    nonisolated static let promptHandledKey = "dailyPickNotif.promptHandled"
    nonisolated static let hallKey = "dailyPickNotif.hall"
    private nonisolated static let requestId = "calswipes.dailyPick"
    private nonisolated static let notifyHour = 11

    private let center = UNUserNotificationCenter.current()

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// Call once at launch so taps on the notification are counted and it shows while the app is open.
    func install() {
        center.delegate = self
    }

    /// Ask iOS for permission and turn the daily pick on. Returns whether it ended up enabled.
    @discardableResult
    func enable(hall: Hall) async -> Bool {
        UserDefaults.standard.set(true, forKey: Self.promptHandledKey)
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        isEnabled = granted
        Analytics.track("daily_pick_notifications_toggled", ["enabled": granted])
        if granted { await refresh(hall: hall) }
        return granted
    }

    func disable() {
        isEnabled = false
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestId])
        Analytics.track("daily_pick_notifications_toggled", ["enabled": false])
    }

    /// Re-plan today's notification. Safe to call often (app foreground, background prefetch).
    /// `hall`: the dining hall the user is looking at; remembered for background runs.
    func refresh(hall: Hall? = nil) async {
        if let hall, hall.isDiningHall {
            UserDefaults.standard.set(hall.rawValue, forKey: Self.hallKey)
        }
        guard isEnabled else { return }

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.requestId])
            return
        }

        let now = Date()
        let cal = BerkeleyClock.calendar
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = Self.notifyHour
        comps.minute = 0
        guard let fireDate = cal.date(from: comps), fireDate > now else {
            // Today's 11 AM has passed. Tomorrow's menu isn't published yet, so the
            // 5:30 AM background prefetch (or the next app open) will schedule it.
            return
        }

        let savedHall = UserDefaults.standard.string(forKey: Self.hallKey).flatMap(Hall.init(rawValue:))
        let targetHall = savedHall ?? .crossroads
        let date = BerkeleyClock.serviceDate(fireDate)

        guard let menu = await Self.lunchMenu(hall: targetHall, date: date) else {
            // No published menu today (closed / not out yet) → send nothing today.
            center.removePendingNotificationRequests(withIdentifiers: [Self.requestId])
            notifLog.info("No published lunch menu for \(targetHall.rawValue) on \(date); nothing scheduled")
            return
        }

        let content = UNMutableNotificationContent()
        content.sound = .default
        content.userInfo = ["hall": targetHall.rawValue, "date": date]
        if let pick = Self.bestPick(in: menu.items, goal: Self.savedGoal()), let m = pick.macros {
            content.title = "Best pick at \(targetHall.title) today"
            content.body = "\(pick.name): \(Int(m.proteinG.rounded()))g protein, \(Int(m.caloriesKcal.rounded())) cal. Tap for meals that fit your goals."
        } else {
            content.title = "\(menu.meal.title) is up at \(targetHall.title)"
            content.body = "Tap to see today's menu and what fits your goals."
        }

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: cal.dateComponents(in: cal.timeZone, from: fireDate)
                .filteredToMinute(),
            repeats: false
        )
        // Same identifier every time → replaces any earlier pending one, so at most one exists.
        let request = UNNotificationRequest(identifier: Self.requestId, content: content, trigger: trigger)
        do {
            try await center.add(request)
            notifLog.info("Daily pick scheduled for \(fireDate) at \(targetHall.rawValue)")
        } catch {
            notifLog.error("Failed to schedule daily pick: \(error.localizedDescription)")
        }
    }

    // MARK: - Menu + pick

    private static func lunchMenu(hall: Hall, date: String) async -> MenuEnvelope? {
        let baseURL = (Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String)
            .flatMap { URL(string: $0) } ?? URL(string: "https://api.example.invalid")!
        let repo = MenuRepository(api: APIClient(baseURL: baseURL))
        // Weekdays have lunch; weekends usually brunch.
        for meal in [Meal.lunch, .brunch, .allDay] {
            if let loaded = try? await repo.load(MenuKey(hall: hall, date: date, meal: meal)),
               loaded.menu.status == "published",
               loaded.menu.items.contains(where: { $0.macros != nil }) {
                return loaded.menu
            }
        }
        return nil
    }

    private static func savedGoal() -> UserGoal? {
        guard let data = UserDefaults.standard.data(forKey: "userGoal_v1") else { return nil }
        return try? JSONCoding.decoder().decode(UserGoal.self, from: data)
    }

    /// Highest-protein-per-calorie real entrée that respects the user's allergens and diet.
    static func bestPick(in items: [MenuItem], goal: UserGoal?) -> MenuItem? {
        let allergens = Set((goal?.allergens ?? []).map { $0.lowercased() })
        let tags = Set((goal?.dietaryTags ?? []).map { dietaryTagToBackend[$0] ?? $0 })
        return items
            .filter { item in
                guard let m = item.macros, m.caloriesKcal >= 150, m.proteinG >= 15 else { return false }
                if LocalRecommender.isAccessoryItem(item) || LocalRecommender.isDessertItem(item) { return false }
                if item.allergens.contains(where: { allergens.contains($0.lowercased()) }) { return false }
                if !tags.isEmpty {
                    let ok = item.dietaryTags.contains(where: { tags.contains($0) })
                        || LocalRecommender.passesInferredDietaryCheck(item, preferredTags: tags)
                    if !ok { return false }
                }
                return true
            }
            .max { a, b in
                let da = a.macros!.proteinG / max(a.macros!.caloriesKcal, 1)
                let db = b.macros!.proteinG / max(b.macros!.caloriesKcal, 1)
                return da < db
            }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let hall = response.notification.request.content.userInfo["hall"] as? String ?? ""
        await MainActor.run { Analytics.track("daily_pick_notification_opened", ["hall": hall]) }
    }
}

private extension DateComponents {
    /// Keep only the fields a calendar trigger needs (avoids nanosecond/weekday mismatches).
    func filteredToMinute() -> DateComponents {
        var c = DateComponents()
        c.calendar = calendar
        c.timeZone = timeZone
        c.year = year; c.month = month; c.day = day
        c.hour = hour; c.minute = minute
        return c
    }
}
