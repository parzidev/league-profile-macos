import Foundation
import XCTest
@testable import LeagueProfile

final class CatalogTests: XCTestCase {
    func testParsesSkinNumberIntoSplashURLWithoutAssumingSequentialIDs() {
        let skins = Catalog.parseSkins([
            ["id": "103000", "num": 0, "name": "default"],
            ["id": "103088", "num": 88, "name": "Special Skin"],
            ["id": "103089", "num": 89, "name": "Recolor", "parentSkin": 88],
            ["id": "103090", "num": 90, "name": "Zero parent", "parentSkin": 0],
            ["num": 91, "name": "Missing full ID"]
        ], championID: "Ahri")

        XCTAssertEqual(skins.map(\.id), [0, 88])
        XCTAssertEqual(skins.map(\.name), ["default", "Special Skin"])
        XCTAssertEqual(skins.map(\.backgroundID), [103000, 103088])
        XCTAssertEqual(skins[1].imageURL.absoluteString,
                       "https://ddragon.leagueoflegends.com/cdn/img/champion/splash/Ahri_88.jpg")
    }

    func testCurrentPlayerIconURL() {
        XCTAssertEqual(Catalog.iconURL(29).absoluteString,
                       "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/profile-icons/29.jpg")
    }

    func testParsesTurkishIconTitlesAndSearchesWithoutDiacriticSensitivity() throws {
        let icons = try Catalog.parseIcons([
            ["id": 29, "title": "Chibi source icon", "imagePath": "/lol-game-data/assets/v1/profile-icons/29.jpg"],
            ["id": 42, "title": "Şampiyonluk Simgesi", "imagePath": "/lol-game-data/assets/v1/profile-icons/42.jpg"],
            ["id": 43, "title": "  ", "imagePath": "/lol-game-data/assets/v1/profile-icons/43.jpg"],
            ["id": 44, "title": "Invalid path", "imagePath": "not a URL"],
            ["id": -1, "title": "Invalid"],
            ["title": "Missing ID"]
        ])

        let searchIcon = try XCTUnwrap(icons.first { $0.id == 42 })
        XCTAssertEqual(searchIcon.name, "Şampiyonluk Simgesi")
        XCTAssertEqual(icons.first { $0.id == 43 }?.name, "Simge 43")
        XCTAssertNil(icons.first { $0.id == 44 })
        XCTAssertTrue(searchIcon.matches("sampiyonluk"))
        XCTAssertTrue(searchIcon.matches("42"))
        XCTAssertFalse(searchIcon.matches("Ahri"))
        XCTAssertEqual(searchIcon.imageURL.absoluteString,
                       "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/profile-icons/42.jpg")
        XCTAssertEqual(icons.filter { $0.id == 29 }.count, 1)
        XCTAssertTrue((50...78).allSatisfy { id in icons.contains { $0.id == id } })
    }

    func testChibiCatalogUsesPackagedOriginalIDs() {
        XCTAssertEqual(Catalog.chibiIcons.map(\.id), [29] + Array(50...78))
        XCTAssertTrue(Catalog.chibiIcons.allSatisfy { $0.imageURL.isFileURL })
        XCTAssertEqual(Catalog.iconURL(50), Catalog.chibiIcons[1].imageURL)
    }
}
