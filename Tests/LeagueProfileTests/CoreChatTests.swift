import XCTest
@testable import LeagueProfile

final class CoreChatTests: XCTestCase {
    private let summoner: [String: Any] = ["summonerId": 42, "displayName": "Oyuncu", "summonerLevel": 10, "profileIconId": 7]
    private let initialChat: [String: Any] = ["statusMessage": "önce", "availability": "chat", "icon": 7,
        "lol": ["rankedLeagueQueue": "RANKED_SOLO_5x5", "rankedLeagueTier": "GOLD", "rankedLeagueDivision": "IV"]]
    private let changes: [ProfileChange] = [.icon(50), .chatIcon(51), .status(""), .availability("away"), .rank(queue: "RANKED_TFT", tier: "EMERALD", division: "II")]
    private func local() throws -> LocalConnection { try LocalConnection(lockfile: "LeagueClient:1:54321:test:https") }

    func testPayloadsContainOnlyRequestedFields() throws {
        let keys = ["profileIconId", "icon", "statusMessage", "availability", "lol"]
        for (change, key) in zip(changes, keys) {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: change.payload()) as? [String: Any])
            XCTAssertEqual(Set(object.keys), [key])
            XCTAssertEqual(change.method, "PUT")
            XCTAssertEqual(change.path, key == "profileIconId" ? "/lol-summoner/v1/current-summoner/icon" : "/lol-chat/v1/me")
            if key == "statusMessage" { XCTAssertEqual(object[key] as? String, "") }
            if key == "lol" {
                XCTAssertEqual(Set((object[key] as! [String: Any]).keys), ["rankedLeagueQueue", "rankedLeagueTier", "rankedLeagueDivision"])
            }
        }
        XCTAssertThrowsError(try ProfileChange.availability("offline").payload())
        XCTAssertThrowsError(try ProfileChange.icon(-1).payload())
        XCTAssertThrowsError(try ProfileChange.rank(queue: "invalid", tier: "GOLD", division: "I").payload())
    }

    @MainActor func testAllEditsVerifyReadbackAndWriteOnce() async throws {
        let local = try local()
        for change in changes {
            var summoner = self.summoner
            var chat = initialChat
            var writes = 0
            let store = ProfileStore(client: LocalClient { request in
                if request.httpMethod == "PUT" {
                    writes += 1
                    let object = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                    if request.url!.path.hasSuffix("/icon") { summoner["profileIconId"] = object["profileIconId"] }
                    else { chat.merge(object) { _, new in new } }
                }
                let object: [String: Any]
                switch request.url!.path {
                case "/lol-chat/v1/me": object = chat
                case "/lol-summoner/v1/current-summoner": object = summoner
                default: object = ["backgroundSkinId": 1]
                }
                return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, discover: { local })
            await store.refresh()
            await store.apply(change)
            XCTAssertTrue(change.matches(profile: store.profile, chat: store.chat))
            XCTAssertFalse(store.feedbackIsError)
            XCTAssertEqual(writes, 1)
        }
    }

    @MainActor func testRejectedAndUnappliedChatEditsNeverSucceed() async throws {
        let local = try local()
        for status in [200, 403, 401] {
            let summoner = self.summoner
            let chat = initialChat
            var writes = 0
            let store = ProfileStore(client: LocalClient { request in
                let writing = request.httpMethod == "PUT"
                if writing { writes += 1 }
                let object = request.url!.path == "/lol-chat/v1/me" ? chat : request.url!.path.hasSuffix("summoner-profile") ? ["backgroundSkinId": 1] : summoner
                return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: writing ? status : 200, httpVersion: nil, headerFields: nil)!)
            }, discover: { local })
            await store.refresh()
            await store.apply(.status("sonra"))
            XCTAssertTrue(store.feedbackIsError)
            XCTAssertEqual(writes, 1)
            if status == 403 {
                XCTAssertNotNil(store.profile)
                XCTAssertTrue(store.feedback?.contains("403") == true)
            }
            if status == 401 { XCTAssertNil(store.profile); XCTAssertNil(store.chat) }
        }
    }

    @MainActor func testChatOutagePreservesBackgroundAndSummoner() async throws {
        let local = try local()
        let summoner = self.summoner
        let chat = initialChat
        var chatAvailable = false
        var chatWrites = 0
        let store = ProfileStore(client: LocalClient { request in
            if request.httpMethod == "PUT" { chatWrites += 1 }
            let isChat = request.url!.path == "/lol-chat/v1/me"
            let object = isChat ? chat : request.url!.path.hasSuffix("summoner-profile") ? ["backgroundSkinId": 1] : summoner
            return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: isChat && !chatAvailable ? 503 : 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await store.refresh()
        XCTAssertNotNil(store.profile)
        XCTAssertNil(store.chat)
        await store.apply(.background(1))
        XCTAssertFalse(store.feedbackIsError)
        await store.apply(.status("sonra"))
        XCTAssertTrue(store.feedbackIsError)
        XCTAssertEqual(chatWrites, 0)
        chatAvailable = true
        await store.refresh()
        XCTAssertNotNil(store.chat)
    }

    @MainActor func testAccountChangeClearsChatBeforePublishingProfile() async throws {
        let local = try local()
        var summoner = self.summoner
        let chat = initialChat
        let store = ProfileStore(client: LocalClient { request in
            let object = request.url!.path == "/lol-chat/v1/me" ? chat : request.url!.path.hasSuffix("summoner-profile") ? ["backgroundSkinId": 1] : summoner
            return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await store.refresh()
        let subscription = store.$profile.sink { newProfile in
            if newProfile?.summonerID == 43 { XCTAssertNil(store.chat) }
        }
        summoner["summonerId"] = 43
        await store.refresh()
        XCTAssertEqual(store.profile?.summonerID, 43)
        withExtendedLifetime(subscription) {}
    }

    @MainActor func testNewEditsCannotWriteToChangedSession() async throws {
        for change in changes {
            var local = try local()
            let summoner = self.summoner
            let chat = initialChat
            var writes = 0
            let store = ProfileStore(client: LocalClient { request in
                if request.httpMethod != "GET" { writes += 1 }
                let object = request.url!.path == "/lol-chat/v1/me" ? chat : request.url!.path.hasSuffix("summoner-profile") ? ["backgroundSkinId": 1] : summoner
                return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, discover: { local })
            await store.refresh()
            local = try LocalConnection(lockfile: "LeagueClient:2:54322:changed:https")
            await store.apply(change)
            XCTAssertEqual(writes, 0)
            XCTAssertTrue(store.feedbackIsError)
        }
    }

    @MainActor func testCancelledChatWriteNeverSucceeds() async throws {
        let local = try local()
        let summoner = self.summoner
        let chat = initialChat
        let store = ProfileStore(client: LocalClient { request in
            if request.httpMethod == "PUT" { throw CancellationError() }
            let object = request.url!.path == "/lol-chat/v1/me" ? chat : request.url!.path.hasSuffix("summoner-profile") ? ["backgroundSkinId": 1] : summoner
            return (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, discover: { local })
        await store.refresh()
        await store.apply(.status("sonra"))
        XCTAssertNil(store.feedback)
        XCTAssertEqual(store.chat?.status, "önce")
        XCTAssertFalse(store.busy)
    }

    @MainActor func testChatParsingRejectsEmptyReply() throws {
        let parsed = try ProfileStore.parseChat(JSONSerialization.data(withJSONObject: initialChat))
        XCTAssertEqual(parsed.status, "önce")
        XCTAssertEqual(parsed.queue, "RANKED_SOLO_5x5")
        XCTAssertThrowsError(try ProfileStore.parseChat(Data()))
        XCTAssertThrowsError(try ProfileStore.parseChat(Data("{}".utf8)))
    }

    func testWrongMethodPathDoesNotReachTransport() async throws {
        let client = LocalClient { _ in XCTFail("Unexpected transport"); throw CancellationError() }
        for (method, path) in [("POST", "/lol-chat/v1/me"), ("PUT", "/lol-summoner/v1/current-summoner"), ("DELETE", "/lol-chat/v1/me")] {
            do { _ = try await client.send(local(), method: method, path: path); XCTFail("Accepted") }
            catch { XCTAssertTrue(error is ClientError) }
        }
    }
}
