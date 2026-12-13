import XCTest
@testable import LeagueProfile

final class CoreTests: XCTestCase {
    private let summoner = Data(#"{"summonerId":12345678901,"gameName":"Oyuncu","tagLine":"TR1","summonerLevel":42,"profileIconId":7}"#.utf8)
    private func connection() throws -> LocalConnection { try LocalConnection(lockfile: "LeagueClient:12:54321:test-secret:https") }

    func testLockfileValidation() throws {
        XCTAssertEqual(try connection().port, 54321)
        for value in ["", "LeagueClient:12:0:secret:https", "LeagueClient:12:65536:secret:https", "LeagueClient:12:42::https", "LeagueClient:12:42:secret:http", "Other:12:42:secret:https"] {
            XCTAssertThrowsError(try LocalConnection(lockfile: value))
        }
    }

    func testDestinationValidation() throws {
        try LocalClient.validate(path: "/lol-summoner/v1/current-summoner/summoner-profile")
        for value in ["https://example.com", "//example.com", "/lol-summoner/v1/current-summoner?x=y", "/lol-summoner/v1/current-summoner/../auth", "/lol-summoner/v1/current-summoner/%2e%2e", "/lol-lobby/v2/lobby", "/lol-summoner/v1/current-summoner/other"] {
            XCTAssertThrowsError(try LocalClient.validate(path: value))
        }
    }

    func testPayloadAndLocalRequest() async throws {
        let payload = try ProfileChange.background(523001).payload()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(object["key"] as? String, "backgroundSkinId")
        XCTAssertEqual(object["value"] as? Int, 523001)
        XCTAssertThrowsError(try ProfileChange.background(-1).payload())
        let client = LocalClient { request in
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertEqual(request.url?.host, "127.0.0.1")
            XCTAssertEqual(request.url?.port, 54321)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.httpBody, payload)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("riot:test-secret".utf8).base64EncodedString())
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!)
        }
        let result = try await client.send(connection(), method: "POST", path: "/lol-summoner/v1/current-summoner/summoner-profile", body: payload)
        XCTAssertTrue(result.isEmpty)
    }

    func testNonSuccessAndRedirectRejected() async throws {
        for status in [302, 401, 404, 500] {
            let client = LocalClient { request in (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
            do {
                _ = try await client.send(connection(), method: "GET", path: "/lol-summoner/v1/current-summoner")
                XCTFail("Non-2xx accepted")
            } catch { XCTAssertTrue(error.localizedDescription.contains(String(status))) }
        }
    }

    @MainActor func testProfileParsing() throws {
        let profile = try ProfileStore.parseProfile(summoner: summoner, metadata: Data(#"{"backgroundSkinId":523001}"#.utf8))
        XCTAssertEqual(profile.summonerID, 12345678901)
        XCTAssertEqual(profile.name, "Oyuncu#TR1")
        XCTAssertEqual(profile.backgroundID, 523001)
        XCTAssertEqual(profile.level, 42)
        XCTAssertEqual(profile.iconID, 7)
        XCTAssertThrowsError(try ProfileStore.parseProfile(summoner: Data(), metadata: Data()))
        XCTAssertThrowsError(try ProfileStore.parseProfile(summoner: summoner, metadata: Data()))
    }

    @MainActor func testApplyVerifiesReadback() async throws {
        for matches in [true, false] {
            let summoner = self.summoner
            var methods: [String] = []
            let client = LocalClient { request in
                methods.append(request.httpMethod!)
                let data: Data
                if request.httpMethod == "POST" { data = Data() }
                else if request.url!.path.hasSuffix("summoner-profile") { data = Data("{\"backgroundSkinId\":\(matches ? 523001 : 1)}".utf8) }
                else { data = summoner }
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let local = try connection()
            let store = ProfileStore(client: client, discover: { local })
            await store.refresh()
            methods = []
            await store.apply(.background(523001))
            XCTAssertEqual(methods.first, "POST")
            XCTAssertEqual(methods.filter { $0 == "POST" }.count, 1)
            XCTAssertEqual(store.feedbackIsError, !matches)
            XCTAssertFalse(store.busy)
        }
    }

    @MainActor func testLostSessionClearsProfile() async throws {
        let local = try connection()
        let summoner = self.summoner
        var available = true
        let store = ProfileStore(client: LocalClient { request in
            let data = request.url!.path.hasSuffix("summoner-profile") ? Data(#"{"backgroundSkinId":1}"#.utf8) : summoner
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: {
            guard available else { throw ClientError(message: "League istemcisi bekleniyor.") }
            return local
        })
        await store.refresh()
        XCTAssertNotNil(store.profile)
        available = false
        await store.refresh()
        XCTAssertNil(store.profile)
        XCTAssertTrue(store.feedbackIsError)
    }

    @MainActor func testChangedSessionDoesNotWrite() async throws {
        var local = try connection()
        let summoner = self.summoner
        var posts = 0
        let store = ProfileStore(client: LocalClient { request in
            if request.httpMethod == "POST" { posts += 1 }
            let data = request.url!.path.hasSuffix("summoner-profile") ? Data(#"{"backgroundSkinId":1}"#.utf8) : summoner
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await store.refresh()
        local = try LocalConnection(lockfile: "LeagueClient:13:54322:another-secret:https")
        await store.apply(.background(2))
        XCTAssertEqual(posts, 0)
        XCTAssertNil(store.profile)
        XCTAssertTrue(store.feedbackIsError)
    }

    @MainActor func testCancellationDoesNotReportSuccess() async throws {
        let local = try connection()
        let summoner = self.summoner
        let store = ProfileStore(client: LocalClient { request in
            if request.httpMethod == "POST" { throw CancellationError() }
            let data = request.url!.path.hasSuffix("summoner-profile") ? Data(#"{"backgroundSkinId":1}"#.utf8) : summoner
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await store.refresh()
        await store.apply(.background(2))
        XCTAssertNil(store.feedback)
        XCTAssertFalse(store.busy)
    }
}
