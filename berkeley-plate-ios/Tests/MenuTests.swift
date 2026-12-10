import XCTest
@testable import CalSwipes

final class MenuTests: XCTestCase {
    func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "menu", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testRealBackendContract() throws {
        let menu = try JSONCoding.decoder().decode(MenuEnvelope.self, from: fixture())
        XCTAssertEqual(menu.hall, .foothill)
        XCTAssertEqual(menu.date, "2026-09-14")
        XCTAssertEqual(menu.items.count, 17)
        let croissant = try XCTUnwrap(menu.items.first { $0.id == "1542" })
        XCTAssertEqual(croissant.macros?.caloriesKcal, 173.18)
        XCTAssertEqual(croissant.macros?.proteinG, 4.25)
        XCTAssertEqual(try XCTUnwrap(croissant.serving.weightG), 42.5242846875, accuracy: 0.0001)
        XCTAssertTrue(menu.isFresh(at: menu.fetchedAt))
        XCTAssertFalse(menu.isFresh(at: menu.expiresAt))
    }

    func testBerkeleyDateAcrossUTCMidnight() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-15T01:00:00Z"))
        XCTAssertEqual(BerkeleyClock.serviceDate(instant), "2026-09-14")
        XCTAssertEqual(BerkeleyClock.suggestedMeal(instant), .dinner)
    }

    func testNextDayMenuStartsAt11PMPacific() throws {
        let f = ISO8601DateFormatter()
        // 10:30 PM PST Dec 9 (06:30 UTC Dec 10): still today's menu.
        let beforeCutoff = try XCTUnwrap(f.date(from: "2026-12-10T06:30:00Z"))
        XCTAssertEqual(BerkeleyClock.serviceDate(beforeCutoff), "2026-12-09")
        // 11:15 PM PST Dec 9 (07:15 UTC Dec 10): tomorrow's menu, starting with breakfast.
        let afterCutoff = try XCTUnwrap(f.date(from: "2026-12-10T07:15:00Z"))
        XCTAssertEqual(BerkeleyClock.serviceDate(afterCutoff), "2026-12-10")
        XCTAssertEqual(BerkeleyClock.suggestedMeal(afterCutoff), .breakfast)
    }

    func testCacheRoundTripAndKeyIsolation() throws {
        let menu = try JSONCoding.decoder().decode(MenuEnvelope.self, from: fixture())
        let cached = CachedMenu(menu: menu, etag: "\"test\"")
        let data = try JSONCoding.encoder().encode(cached)
        let decoded = try JSONCoding.decoder().decode(CachedMenu.self, from: data)
        XCTAssertEqual(decoded.etag, cached.etag)
        XCTAssertTrue(decoded.menu.matches(MenuKey(hall: .foothill, date: "2026-09-14", meal: .breakfast)))
        XCTAssertFalse(decoded.menu.matches(MenuKey(hall: .crossroads, date: "2026-09-14", meal: .breakfast)))
        XCTAssertFalse(decoded.menu.matches(MenuKey(hall: .foothill, date: "2026-09-15", meal: .breakfast)))
    }

    func testNullableNutritionAndWeight() throws {
        let data = Data("""
        {"id":"unknown","name":"Side dish","categories":[],"serving":{"quantity":1,"unit":"cup","weight_g":null,"description":null,"weight_basis":"unknown"},"macros":null,"nutrition_status":"missing","reference_image_url":null,"warnings":["serving_weight_unknown"]}
        """.utf8)
        let item = try JSONCoding.decoder().decode(MenuItem.self, from: data)
        XCTAssertNil(item.macros)
        XCTAssertNil(item.serving.weightG)
    }

}
