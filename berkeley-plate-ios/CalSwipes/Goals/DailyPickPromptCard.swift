import SwiftUI

/// One-time card on the Today tab asking whether the user wants the 11 AM daily pick.
/// Disappears for good once they tap either button (they can still change it in Profile).
struct DailyPickPromptCard: View {
    var store: AppStore
    @AppStorage(DailyNotification.promptHandledKey) private var handled = false
    @State private var working = false

    var body: some View {
        if !handled {
            VStack(alignment: .leading, spacing: CP.sp12) {
                HStack(alignment: .top, spacing: CP.sp12) {
                    Image(systemName: "bell.badge.fill")
                        .font(.title3)
                        .foregroundStyle(CP.navy)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Get today's best pick at 11 AM?")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CP.text)
                        Text("One notification a day with the top high-protein option at your dining hall. Only on days the hall is open.")
                            .font(.caption)
                            .foregroundStyle(CP.textSec)
                    }
                }
                HStack(spacing: CP.sp12) {
                    Button {
                        working = true
                        Task {
                            await DailyNotification.shared.enable(hall: store.selectedHall)
                            working = false
                            handled = true
                        }
                    } label: {
                        Text(working ? "Turning on…" : "Turn on")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, CP.sp8)
                            .foregroundStyle(.white)
                            .background(CP.navy, in: RoundedRectangle(cornerRadius: CP.r8))
                    }
                    .buttonStyle(CPPressStyle())
                    .disabled(working)

                    Button {
                        handled = true
                        Analytics.track("daily_pick_prompt_dismissed")
                    } label: {
                        Text("Not now")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, CP.sp8)
                            .foregroundStyle(CP.navy)
                            .background(CP.navy.opacity(0.08), in: RoundedRectangle(cornerRadius: CP.r8))
                    }
                    .buttonStyle(CPPressStyle())
                    .disabled(working)
                }
            }
            .cpCard()
        }
    }
}
