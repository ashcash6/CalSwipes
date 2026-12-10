import AppIntents
import SwiftUI
import WidgetKit

// Home-screen widget: the next meal at a chosen dining hall, with the top
// high-protein items and their macros. Self-contained on purpose: it fetches
// the menu straight from the CalSwipes API, so it needs no App Group or shared
// container, and it shares no code with the app target.

// MARK: - Configuration (long-press the widget → Edit Widget → pick a hall)

enum WidgetHall: String, AppEnum {
    case crossroads
    case cafe3 = "cafe-3"
    case foothill
    case clarkKerr = "clark-kerr"

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dining hall"
    static var caseDisplayRepresentations: [WidgetHall: DisplayRepresentation] = [
        .crossroads: "Crossroads",
        .cafe3: "Café 3",
        .foothill: "Foothill",
        .clarkKerr: "Clark Kerr",
    ]

    var title: String {
        switch self {
        case .crossroads: return "Crossroads"
        case .cafe3: return "Café 3"
        case .foothill: return "Foothill"
        case .clarkKerr: return "Clark Kerr"
        }
    }
}

struct SelectHallIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Dining hall"
    static var description = IntentDescription("Choose which dining hall to show.")

    @Parameter(title: "Dining hall", default: .crossroads)
    var hall: WidgetHall
}

// MARK: - Data

struct WidgetItem: Hashable {
    let name: String
    let calories: Int
    let protein: Int
}

struct MealEntry: TimelineEntry {
    let date: Date
    let hall: WidgetHall
    let mealTitle: String?      // nil → hall closed / no menu
    let items: [WidgetItem]
    let failed: Bool

    static func placeholder(_ hall: WidgetHall) -> MealEntry {
        MealEntry(date: .now, hall: hall, mealTitle: "Lunch", items: [
            WidgetItem(name: "Grilled Chicken", calories: 320, protein: 38),
            WidgetItem(name: "Tofu Stir Fry", calories: 410, protein: 24),
            WidgetItem(name: "Turkey Burger", calories: 480, protein: 29),
        ], failed: false)
    }
}

private struct APIMenu: Decodable {
    let status: String
    let items: [APIItem]
}
private struct APIItem: Decodable {
    let name: String
    let macros: APIMacros?
}
private struct APIMacros: Decodable {
    let caloriesKcal: Double
    let proteinG: Double
}
private struct APIAvailable: Decodable {
    let available: [String]
}

enum MenuFetcher {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    /// Same rule as the app's BerkeleyClock: after 10 PM it's already "tomorrow's" menu day.
    static func serviceDate(_ now: Date) -> String {
        let hour = calendar.component(.hour, from: now)
        let day = hour >= 22 ? calendar.date(byAdding: .day, value: 1, to: now)! : now
        let p = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    /// Minute of the day (PT) at which each meal is considered over.
    static let mealEnds: [String: Int] = [
        "breakfast": 10 * 60 + 30, "brunch": 14 * 60, "lunch": 15 * 60,
        "all-day": 21 * 60, "dinner": 21 * 60, "late-night": 24 * 60,
    ]
    static let mealOrder = ["breakfast", "brunch", "lunch", "all-day", "dinner", "late-night"]

    static var baseURL: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String).flatMap(URL.init(string:))
    }

    private static func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        guard let base = baseURL, base.scheme == "https" else { throw URLError(.badURL) }
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var request = URLRequest(url: comps.url!, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    /// Returns (entry, when to refresh next).
    static func load(hall: WidgetHall, now: Date = .now) async -> (MealEntry, Date) {
        let date = serviceDate(now)
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        do {
            let available: APIAvailable = try await get("v1/available-meals", [
                URLQueryItem(name: "hall", value: hall.rawValue),
                URLQueryItem(name: "date", value: date),
            ])
            // Next meal that hasn't ended yet (or the first one, once the day rolls over at 10 PM).
            let rolled = calendar.component(.hour, from: now) >= 22
            let upcoming = mealOrder
                .filter { available.available.contains($0) }
                .first { rolled || minute < (mealEnds[$0] ?? 0) }
            guard let meal = upcoming else {
                return (MealEntry(date: now, hall: hall, mealTitle: nil, items: [], failed: false),
                        now.addingTimeInterval(3 * 3600))
            }
            let menu: APIMenu = try await get("v1/menu", [
                URLQueryItem(name: "hall", value: hall.rawValue),
                URLQueryItem(name: "date", value: date),
                URLQueryItem(name: "meal", value: meal),
            ])
            var seen = Set<String>()
            let items = menu.items
                .compactMap { item -> WidgetItem? in
                    guard let m = item.macros, m.caloriesKcal >= 150, m.proteinG >= 8 else { return nil }
                    return WidgetItem(name: item.name, calories: Int(m.caloriesKcal.rounded()),
                                      protein: Int(m.proteinG.rounded()))
                }
                .sorted { $0.protein > $1.protein }
                .filter { seen.insert($0.name).inserted }
                .prefix(4)
            let title = meal.replacingOccurrences(of: "-", with: " ").capitalized
            let entry = MealEntry(date: now, hall: hall,
                                  mealTitle: menu.status == "published" ? title : nil,
                                  items: Array(items), failed: false)
            // Refresh when this meal ends, but at least every 2 hours.
            let endMinute = mealEnds[meal] ?? (minute + 120)
            let untilEnd = rolled ? 2 * 3600 : max(15 * 60, (endMinute - minute) * 60)
            return (entry, now.addingTimeInterval(TimeInterval(min(untilEnd, 2 * 3600))))
        } catch {
            return (MealEntry(date: now, hall: hall, mealTitle: nil, items: [], failed: true),
                    now.addingTimeInterval(30 * 60))
        }
    }
}

// MARK: - Timeline

struct MealProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MealEntry { .placeholder(.crossroads) }

    func snapshot(for configuration: SelectHallIntent, in context: Context) async -> MealEntry {
        if context.isPreview { return .placeholder(configuration.hall) }
        return await MenuFetcher.load(hall: configuration.hall).0
    }

    func timeline(for configuration: SelectHallIntent, in context: Context) async -> Timeline<MealEntry> {
        let (entry, next) = await MenuFetcher.load(hall: configuration.hall)
        return Timeline(entries: [entry], policy: .after(next))
    }
}

// MARK: - Views

private let navy = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0x6E / 255, green: 0xA8 / 255, blue: 0xD8 / 255, alpha: 1)
        : UIColor(red: 0x12 / 255, green: 0x31 / 255, blue: 0x5B / 255, alpha: 1)
})

struct MealWidgetView: View {
    var entry: MealEntry
    @Environment(\.widgetFamily) private var family

    private var maxItems: Int { family == .systemSmall ? 2 : 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "fork.knife")
                    .font(.caption2.weight(.bold))
                Text(entry.hall.title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let meal = entry.mealTitle, family != .systemSmall {
                    Text(meal.uppercased())
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(navy)

            if let meal = entry.mealTitle, !entry.items.isEmpty {
                if family == .systemSmall {
                    Text(meal)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                ForEach(entry.items.prefix(maxItems), id: \.self) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("\(item.protein)g protein · \(item.calories) cal")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                Text(entry.failed ? "Couldn't load the menu" : "No menu right now")
                    .font(.caption.weight(.semibold))
                Text(entry.failed ? "Will try again soon." : "Check back later.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }
}

// MARK: - Widget

struct NextMealWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CalSwipesNextMeal", intent: SelectHallIntent.self,
                               provider: MealProvider()) { entry in
            MealWidgetView(entry: entry)
        }
        .configurationDisplayName("Next meal")
        .description("Top high-protein picks at your dining hall's next meal.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct CalSwipesWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextMealWidget()
    }
}
