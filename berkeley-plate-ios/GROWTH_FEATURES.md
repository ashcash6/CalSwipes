# Growth features (branch `growth-features`)

Everything here was added on top of the existing app. Nothing was removed.

## What's new

| Feature | Where | Notes |
|---|---|---|
| Analytics (PostHog) | `CalSwipes/Utilities/Analytics.swift` | Anonymous events only, no names/weights/meal contents. Off in Debug builds. Dashboard: us.posthog.com, project 805849. |
| Daily best-pick notification | `CalSwipes/Utilities/DailyNotification.swift` | **Max one per day** at 11:00 AM PT, local (no server). Only on days the hall has a published lunch/brunch menu, so nothing goes out during breaks. Off until the user opts in. |
| Opt-in card | `CalSwipes/Goals/DailyPickPromptCard.swift`, on the Today tab under the progress card | Shown once; gone after "Turn on" or "Not now". |
| Profile rows | `ProfileScreen.swift` → App section | "Daily best pick" toggle and "Invite a friend" share link. |
| App Store review prompt | `CalSwipesApp.swift` → `MainTabView` | Once per app version, when the user hits a 3-day logging streak. iOS also limits it to 3 times a year. |
| Home screen widget | `CalSwipesWidget/` | Next meal at a chosen hall (Crossroads, Café 3, Foothill or Clark Kerr), with the top high-protein items. Small and medium sizes. Fetches the API directly, so it needs no App Group. |

Events sent: `tab_viewed`, `menu_loaded`, `meal_logged` (source), `onboarding_completed` / `onboarding_skipped`, `daily_pick_notifications_toggled`, `daily_pick_notification_opened`, `daily_pick_prompt_dismissed`, `invite_share_opened`, `review_prompt_shown`, plus PostHog's automatic Application Installed/Opened/Backgrounded events (these drive the retention charts).

## Setup in Xcode

`project.yml` already declares the PostHog package and the widget target, so `xcodegen generate` will add both.

⚠️ Before you run `xcodegen generate`: the `info.properties` for the CalSwipes target in `project.yml` still say version 1.0.0 and don't list the background-task, location and fetch keys that `Config/Info.plist` has. That was already the case before this branch. Regenerating could rewrite `Config/Info.plist` from those properties. Back up `Config/Info.plist` first, or add the widget by hand instead:

1. **PostHog:** File → Add Package Dependencies → `https://github.com/PostHog/posthog-ios` (3.x) → add to the CalSwipes target. Until you do this, analytics calls just do nothing, and the app still builds.
2. **Widget:** File → New → Target → Widget Extension. Name it `CalSwipesWidget` and untick "Include Configuration App Intent" and "Include Live Activity". Delete the template Swift file Xcode makes, then add `CalSwipesWidget/CalSwipesWidget.swift` to the target and set its Info.plist to `CalSwipesWidget/Info.plist`. The bundle ID should be `com.ashkon.calswipes.widget`.
3. Keep the widget's `CFBundleShortVersionString` and `CFBundleVersion` the same as the app's every time you bump the version. App Store upload rejects a mismatch.

## Test checklist

- Today tab: the card appears once. "Turn on" shows the iOS permission prompt; "Not now" hides the card for good.
- Profile → Daily best pick toggle turns on and off. If permission was denied, it offers to open Settings.
- To check the notification without waiting for 11 AM, temporarily set `notifyHour` to a minute or two ahead.
- Widget: long-press the home screen → add CalSwipes → Edit Widget to choose a hall.
- Analytics: build in Release (TestFlight), open the app, and events show up under Activity in PostHog within a minute.
