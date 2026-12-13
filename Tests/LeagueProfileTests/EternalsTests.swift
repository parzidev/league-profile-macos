import XCTest
@testable import LeagueProfile

final class EternalsTests: XCTestCase {
    private let first = "11111111-1111-1111-1111-111111111111"
    private let second = "22222222-2222-2222-2222-222222222222"
    private func stone(_ id: String, entitled: Bool = true) -> [String: Any] {
        ["statstoneId": id, "boundChampionItemId": 20, "name": "Ebedi", "formattedValue": "42", "formattedMilestoneLevel": "3", "playerRecord": ["entitled": entitled, "value": 42], "category": "Support_Common"]
    }
    private func data(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

    func testRouteScope() {
        XCTAssertTrue(EternalsRoute.permits(method: "GET", path: "/lol-statstones/v2/player-statstones-self/20"))
        XCTAssertTrue(EternalsRoute.permits(method: "GET", path: "/lol-statstones/v1/featured-champion-statstones/20"))
        XCTAssertTrue(EternalsRoute.permits(method: "POST", path: "/lol-statstones/v1/featured-champion-statstones/20/\(first)"))
        for path in ["/lol-statstones/v2/player-statstones-self/0", "/lol-statstones/v2/player-statstones-self/-1", "/lol-statstones/v2/player-statstones-self/20?x=y", "/lol-statstones/v2/player-statstones-self/20/", "/lol-statstones/v2/player-statstones-self/../20", "/lol-statstones/v1/featured-champion-statstones/20/not-uuid"] {
            XCTAssertFalse(EternalsRoute.permits(method: "GET", path: path))
            XCTAssertFalse(EternalsRoute.permits(method: "POST", path: path))
        }
        XCTAssertFalse(EternalsRoute.permits(method: "PUT", path: "/lol-statstones/v1/featured-champion-statstones/20/\(first)"))
        XCTAssertFalse(EternalsRoute.permits(method: "POST", path: "/lol-statstones/v2/player-statstones-self/20"))
        XCTAssertFalse(EternalsRoute.permits(method: "GET", path: "/lol-statstones/v1/featured-champion-statstones/20/\(first)"))
    }

    func testOwnedAndPayloadPreserveFeatured() throws {
        let rows = [stone(first), stone(second, entitled: false)]
        let owned = try EternalsData.owned(data([["statstones": rows, "stonesOwned": 2]]), champion: 20)
        XCTAssertEqual(owned.map(\.id), [first])
        let featured = try EternalsData.featured(data([stone(second)]), champion: 20)
        let payload = try EternalsData.payload(slot: 0, replacement: first, owned: owned, featured: featured)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(object["index"] as? Int, 0)
        XCTAssertEqual((object["existingFeatured"] as? [[String: Any]])?.first as NSDictionary?, stone(second) as NSDictionary)
        XCTAssertThrowsError(try EternalsData.payload(slot: 3, replacement: first, owned: owned, featured: featured))
        XCTAssertThrowsError(try EternalsData.payload(slot: 0, replacement: second, owned: owned, featured: featured))
        XCTAssertThrowsError(try EternalsData.payload(slot: 0, replacement: first, owned: [], featured: featured))
        XCTAssertThrowsError(try EternalsData.featured(data([stone(first)]), champion: 25))
    }

    @MainActor func testSingleWriteReadbackAndAccountGuard() async throws {
        for matches in [true, false] {
            let local = try LocalConnection(lockfile: "LeagueClient:12:54321:fake:https")
            let owned = try data([["statstones": [stone(first), stone(second)]]])
            let initial = try data([stone(first)])
            let changed = try data([stone(second)])
            var posts = 0
            var account: Int64 = 1
            let model = EternalsModel(client: LocalClient { request in
                let result: Data
                if request.httpMethod == "POST" { posts += 1; result = Data() }
                else if request.url!.path == "/lol-summoner/v1/current-summoner" { result = Data("{\"summonerId\":\(account)}".utf8) }
                else if request.url!.path.contains("player-statstones-self") { result = owned }
                else { result = posts > 0 && matches ? changed : initial }
                return (result, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, discover: { local })
            await model.load(champion: 20, account: 1)
            XCTAssertEqual(model.featured.map(\.id), [first])
            await model.apply(slot: 0, replacement: second, currentAccount: { 1 })
            XCTAssertEqual(posts, 1)
            XCTAssertEqual(model.isError, !matches)
            XCTAssertEqual(model.featured.map(\.id), [matches ? second : first])
            account = 2
            await model.apply(slot: 0, replacement: second, currentAccount: { 1 })
            XCTAssertEqual(posts, 1)
            XCTAssertTrue(model.isError)
        }
    }

    @MainActor func testChangedSessionDoesNotWrite() async throws {
        var local = try LocalConnection(lockfile: "LeagueClient:12:54321:fake:https")
        let owned = try data([["statstones": [stone(first), stone(second)]]])
        let featured = try data([stone(first)])
        var posts = 0
        let model = EternalsModel(client: LocalClient { request in
            if request.httpMethod == "POST" { posts += 1 }
            let body = request.url!.path.contains("player-statstones-self") ? owned : request.url!.path.contains("featured-champion") ? featured : Data(#"{"summonerId":1}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await model.load(champion: 20, account: 1)
        local = try LocalConnection(lockfile: "LeagueClient:13:54322:changed:https")
        await model.apply(slot: 0, replacement: second, currentAccount: { 1 })
        XCTAssertEqual(posts, 0)
        XCTAssertTrue(model.isError)
    }
}
