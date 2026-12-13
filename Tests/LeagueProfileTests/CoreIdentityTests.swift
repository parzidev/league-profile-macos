import XCTest
@testable import LeagueProfile

@MainActor
final class CoreIdentityTests: XCTestCase {
    @MainActor
    final class Fixture {
        var session = try! LocalConnection(lockfile: "LeagueClient:1:54321:test:https")
        var account = 42
        var writes: [(String, String, [String: Any])] = []
        var rejectionStatus: Int?
        var bannerSelectable = true
        var bannerOwned = true
        var ignoreBanner = false
        var normalizeTokens = false
        var switchBeforeWrite = false
        var failChallenges = false
        var delayedReadback = false
        var pendingSummary: [String: Any]?
        var summary: [String: Any] = ["selectedChallengesString": "10,20", "title": ["itemId": 5], "bannerId": "1", "crestId": "9", "prestigeCrestBorderLevel": 500]
        var regalia: [String: Any] = ["preferredCrestType": "none", "preferredBannerType": "blank", "selectedPrestigeCrest": 1]
        var flag: [String: Any] = ["itemId": 100, "theme": "test", "level": 2, "seasonId": 14, "earnedDateIso8601": "2025-01-01T00:00:00Z"]
        var equipped: [String: Any] = ["itemId": 0]
        lazy var store = ProfileStore(client: LocalClient { [self] request in
            let path = request.url!.path
            var status = 200
            if request.httpMethod != "GET" {
                let body = try IdentityAPI.object(request.httpBody!)
                writes.append((request.httpMethod!, path, body))
                if let rejectionStatus { status = rejectionStatus }
                else if path == IdentityAPI.preferences && !ignoreBanner {
                    var ids = body["challengeIds"] as! [Int]
                    if normalizeTokens { ids = Array(Set(ids)).sorted() }
                    let updated: [String: Any] = ["selectedChallengesString": ids.map(String.init).joined(separator: ","), "title": ["itemId": Int(body["title"] as! String)!], "bannerId": body["bannerAccent"]!, "crestId": body["crestBorder"]!, "prestigeCrestBorderLevel": body["prestigeCrestBorderLevel"]!]
                    if delayedReadback { pendingSummary = updated } else { summary = updated }
                } else if path == IdentityAPI.regalia { regalia = body }
                else if path == IdentityAPI.equipped { equipped = body }
            }
            let value: Any
            switch path {
            case "/lol-summoner/v1/current-summoner": value = ["summonerId": account, "displayName": "Test", "profileIconId": 1]
            case "/lol-summoner/v1/current-summoner/summoner-profile": value = ["backgroundSkinId": 1]
            case "/lol-chat/v1/me": value = ["statusMessage": "", "availability": "chat"]
            case IdentityAPI.icons: value = [["itemId": 1, "ownershipType": "OWNED"], ["itemId": 2, "ownershipType": "RENTED"]]
            case IdentityAPI.preferences: value = [:] as [String: Any]
            case IdentityAPI.summary:
                value = summary
                if let pendingSummary { summary = pendingSummary; self.pendingSummary = nil }
                if switchBeforeWrite { account = 99 }
            case IdentityAPI.challenges:
                if failChallenges { status = 503 }
                value = ["10": ["id": 10, "name": "Test", "currentLevel": "MASTER", "levelToIconPath": ["MASTER": "/lol-game-data/assets/ASSETS/Test.PNG"]], "20": ["id": 20, "name": "Other", "currentLevel": "GOLD"], "30": ["id": 30, "name": "Locked", "currentLevel": "NONE"]]
            case IdentityAPI.titles: value = [["itemId": 5, "name": "First"], ["itemId": 6, "name": "Second"]]
            case IdentityAPI.banners: value = ["1": ["isOwned": true, "items": [["id": "1", "localizedName": "", "isSelectable": true]]], "2": ["isOwned": bannerOwned, "items": [["id": "2", "localizedName": "Ranked", "isSelectable": bannerSelectable]]], "3": ["isOwned": false, "items": [["id": "3", "isSelectable": true], ["id": "4", "isSelectable": false]]]]
            case IdentityAPI.regalia: value = regalia
            case IdentityAPI.flags: value = [flag]
            case IdentityAPI.equipped: value = equipped
            default: throw ClientError(message: "Unexpected path")
            }
            return (try JSONSerialization.data(withJSONObject: value), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, discover: { [self] in session })
        func load() async { await store.refresh(); await store.loadIdentity() }
    }

    func testDuplicateSlotsPreserveFreshUnrelatedPreferences() async throws {
        let f = Fixture(); await f.load()
        f.summary["title"] = ["itemId": 6]
        f.summary["bannerId"] = "2"
        f.summary["signedJWTPayload"] = "must-not-forward"
        await f.store.saveIdentity(.tokens([10, 10, 10]))
        XCTAssertFalse(f.store.feedbackIsError)
        XCTAssertEqual(f.writes.count, 1)
        let payload = f.writes[0].2
        XCTAssertEqual(payload["challengeIds"] as? [Int], [10, 10, 10])
        XCTAssertEqual(payload["title"] as? String, "6")
        XCTAssertEqual(payload["bannerAccent"] as? String, "2")
        XCTAssertEqual(payload["crestBorder"] as? String, "9")
        XCTAssertEqual(Set(payload.keys), ["challengeIds", "title", "bannerAccent", "crestBorder", "prestigeCrestBorderLevel"])
        XCTAssertEqual(f.store.identity?.preferences?.challengeIDs, [10, 10, 10])
    }

    func testDelayedReadbackDoesNotRepeatWrite() async {
        let f = Fixture(); await f.load(); f.delayedReadback = true
        await f.store.saveIdentity(.tokens([10, 10, 10]))
        XCTAssertEqual(f.writes.count, 1)
        XCTAssertFalse(f.store.feedbackIsError)
        XCTAssertEqual(f.store.identity?.preferences?.challengeIDs, [10, 10, 10])
    }

    func testEveryIdentityEditVerifiesOnce() async {
        for edit in [IdentityEdit.tokens([]), .title(6), .banner("2"), .regalia(RegaliaSelection(crest: "prestige", banner: "lastSeasonHighestRank", prestige: 21)), .flag(100)] {
            let f = Fixture(); await f.load(); await f.store.saveIdentity(edit)
            XCTAssertFalse(f.store.feedbackIsError, f.store.feedback ?? "")
            XCTAssertEqual(f.writes.count, 1)
            if case .flag = edit { XCTAssertEqual(Set(f.writes[0].2.keys), ["itemId", "theme", "level", "seasonId", "earnedDateIso8601"]) }
        }
    }

    func testNormalizedDuplicatesAndRejectionAreErrors() async {
        let f = Fixture(); await f.load(); f.normalizeTokens = true
        await f.store.saveIdentity(.tokens([10, 10, 10]))
        XCTAssertTrue(f.store.feedbackIsError)
        XCTAssertTrue(f.store.feedback?.contains("yinelenen") == true)
        XCTAssertEqual(f.store.identity?.preferences?.challengeIDs, [10])
        XCTAssertEqual(f.writes.count, 1)
        let rejected = Fixture(); await rejected.load(); rejected.rejectionStatus = 403
        await rejected.store.saveIdentity(.title(6))
        XCTAssertTrue(rejected.store.feedbackIsError)
        XCTAssertTrue(rejected.store.feedback?.contains("403") == true)
        XCTAssertNotNil(rejected.store.profile)
    }

    func testLockedBannerIsPreviewOnlyAndOwnedSelectionPreservesOtherFields() async throws {
        let f = Fixture()
        await f.load()
        let banners = try XCTUnwrap(f.store.identity?.banners)
        XCTAssertEqual(banners.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(banners.filter(\.isOwned).map(\.id), ["1", "2"])
        XCTAssertTrue(f.writes.isEmpty)
        let before = f.store.identity?.preferences
        await f.store.saveIdentity(.banner("3"))
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertEqual(f.store.identity?.preferences, before)
        XCTAssertTrue(f.store.feedbackIsError)

        f.summary["selectedChallengesString"] = "10,10,10"
        await f.store.saveIdentity(.banner("2"))
        XCTAssertEqual(f.writes.count, 1)
        let write = try XCTUnwrap(f.writes.first)
        XCTAssertEqual(write.0, "POST")
        XCTAssertEqual(write.1, IdentityAPI.preferences)
        XCTAssertEqual(write.2["bannerAccent"] as? String, "2")
        XCTAssertEqual(write.2["challengeIds"] as? [Int], [10, 10, 10])
        XCTAssertEqual(write.2["title"] as? String, "5")
        XCTAssertEqual(write.2["crestBorder"] as? String, "9")
        XCTAssertEqual(f.store.identity?.preferences?.bannerID, "2")
        XCTAssertFalse(f.store.feedbackIsError)
        XCTAssertEqual(f.store.identity?.banners.last?.isOwned, false)
    }

    func testOwnedBannerDenialOrIgnoredWriteDoesNotReportSuccess() async {
        for status in [400, 403, nil] {
            let f = Fixture(); await f.load()
            f.rejectionStatus = status
            f.ignoreBanner = status == nil
            let before = f.store.identity?.preferences
            await f.store.saveIdentity(.banner("2"))
            XCTAssertEqual(f.writes.count, 1)
            XCTAssertTrue(f.store.feedbackIsError)
            XCTAssertEqual(f.store.identity?.preferences, before)
            if let status {
                XCTAssertEqual(f.store.feedback, "League “Ranked” seçimini reddetti (\(status)).")
            } else {
                XCTAssertTrue(f.store.feedback?.contains("uygulamadı") == true)
            }
            XCTAssertNotNil(f.store.profile)
        }
    }

    func testNoWriteWhenBannerOwnershipChanges() async {
        let f = Fixture(); await f.load()
        f.bannerOwned = false
        await f.store.saveIdentity(.banner("2"))
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertTrue(f.store.feedbackIsError)
        XCTAssertEqual(f.store.identity?.preferences?.bannerID, "1")
    }

    func testNoWriteWhenBannerIsNoLongerSelectable() async {
        let f = Fixture(); await f.load()
        f.bannerSelectable = false
        await f.store.saveIdentity(.banner("2"))
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertTrue(f.store.feedbackIsError)
        XCTAssertEqual(f.store.identity?.preferences?.bannerID, "1")
    }

    func testInvalidSelectionsNeverWrite() async {
        for edit in [IdentityEdit.tokens([10, 10, 10, 10]), .tokens([30]), .title(999), .banner("999"), .flag(999), .regalia(RegaliaSelection(crest: "invalid", banner: "blank", prestige: 22))] {
            let f = Fixture(); await f.load(); await f.store.saveIdentity(edit)
            XCTAssertTrue(f.store.feedbackIsError)
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    func testAccountAndSessionSwitchNeverWrite() async {
        let f = Fixture(); await f.load(); f.switchBeforeWrite = true
        await f.store.saveIdentity(.title(6))
        XCTAssertTrue(f.writes.isEmpty)
        XCTAssertNil(f.store.identity)
        let other = Fixture(); await other.load()
        other.session = try! LocalConnection(lockfile: "LeagueClient:2:54322:other:https")
        await other.store.saveIdentity(.flag(100))
        XCTAssertTrue(other.writes.isEmpty)
        XCTAssertNil(other.store.identity)
    }

    func testIndependentFailuresAndRefresh() async {
        let f = Fixture(); f.failChallenges = true; await f.load()
        XCTAssertEqual(f.store.identity?.titles.count, 2)
        XCTAssertEqual(f.store.identity?.banners.first?.name, "Varsayılan")
        XCTAssertTrue(f.store.identity?.challenges.isEmpty == true)
        XCTAssertEqual(f.store.ownedIconIDs, [1])
        f.failChallenges = false
        await f.store.refresh()
        XCTAssertEqual(f.store.identity?.challenges.count, 2)
        f.account = 99
        await f.store.refresh()
        XCTAssertEqual(f.store.profile?.summonerID, 99)
        XCTAssertEqual(f.store.identity?.preferences?.titleID, 5)
    }

    func testNoTitleParsingAndMalformedTitle() throws {
        let f = Fixture()
        for empty in [NSNull(), [:]] as [Any] {
            var object = f.summary
            object["title"] = empty
            XCTAssertEqual(try IdentityPreferences.parse(object).titleID, 0)
        }
        var malformed = f.summary
        malformed["title"] = ["itemId": "bad"]
        XCTAssertThrowsError(try IdentityPreferences.parse(malformed))
    }

    func testAssetHostAndPaths() {
        XCTAssertEqual(IdentityAPI.asset("/lol-game-data/assets/ASSETS/Test.PNG")?.absoluteString, "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/assets/test.png")
        XCTAssertNil(IdentityAPI.asset("https://example.com/test.png"))
        XCTAssertNil(IdentityAPI.asset("/lol-game-data/assets/../secret"))
    }
}
