import Foundation
import Combine

struct PlayerProfile {
    let summonerID: Int64
    let name: String
    let level: Int
    let iconID: Int
    let backgroundID: Int?
}

struct ChatProfile {
    let status: String
    let availability: String
    let iconID: Int?
    let queue: String
    let tier: String
    let division: String
}

enum ProfileChange {
    case background(Int), icon(Int), chatIcon(Int), status(String), availability(String)
    case rank(queue: String, tier: String, division: String)

    var method: String {
        if case .background = self { return "POST" }
        return "PUT"
    }

    var path: String {
        switch self {
        case .background: return "/lol-summoner/v1/current-summoner/summoner-profile"
        case .icon: return "/lol-summoner/v1/current-summoner/icon"
        default: return "/lol-chat/v1/me"
        }
    }

    var usesChat: Bool { path == "/lol-chat/v1/me" }

    func payload() throws -> Data {
        let object: [String: Any]
        switch self {
        case .background(let id):
            guard id >= 0 else { throw ClientError(message: "Kostüm numarası geçersiz.") }
            object = ["key": "backgroundSkinId", "value": id]
        case .icon(let id), .chatIcon(let id):
            guard id >= 0 else { throw ClientError(message: "Simge numarası geçersiz.") }
            object = [usesChat ? "icon" : "profileIconId": id]
        case .status(let text): object = ["statusMessage": text]
        case .availability(let value):
            guard ["chat", "away"].contains(value) else { throw ClientError(message: "Görünürlük geçersiz.") }
            object = ["availability": value]
        case .rank(let queue, let tier, let division):
            guard ["RANKED_TFT", "RANKED_SOLO_5x5", "RANKED_FLEX_SR"].contains(queue),
                  ["IRON", "BRONZE", "SILVER", "GOLD", "PLATINUM", "EMERALD", "DIAMOND", "MASTER", "GRANDMASTER", "CHALLENGER"].contains(tier),
                  ["I", "II", "III", "IV"].contains(division) else { throw ClientError(message: "Derece seçimi geçersiz.") }
            object = ["lol": ["rankedLeagueQueue": queue, "rankedLeagueTier": tier, "rankedLeagueDivision": division]]
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    func matches(profile: PlayerProfile?, chat: ChatProfile?) -> Bool {
        switch self {
        case .background(let id): return profile?.backgroundID == id
        case .icon(let id): return profile?.iconID == id
        case .chatIcon(let id): return chat?.iconID == id
        case .status(let value): return chat?.status == value
        case .availability(let value): return chat?.availability == value
        case .rank(let queue, let tier, let division):
            return chat?.queue == queue && chat?.tier == tier && chat?.division == division
        }
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profile: PlayerProfile?
    @Published private(set) var chat: ChatProfile?
    @Published private(set) var identity: IdentitySnapshot?
    @Published private(set) var ownedIconIDs: Set<Int>?
    private var identityLoaded = false
    private var flagPayloads: [Int: [String: Any]] = [:]
    @Published private(set) var connectionText = "League istemcisi bekleniyor."
    @Published private(set) var busy = false
    @Published private(set) var feedback: String?
    @Published private(set) var feedbackIsError = false
    private let client: LocalClient
    private let discover: () throws -> LocalConnection
    private var connection: LocalConnection?
    private var started = false
    private static let profilePath = "/lol-summoner/v1/current-summoner/summoner-profile"

    init(client: LocalClient = LocalClient(), discover: @escaping () throws -> LocalConnection = LocalConnection.discover) {
        self.client = client
        self.discover = discover
    }

    func start() async {
        guard !started else { return }
        started = true
        defer { started = false }
        while !Task.isCancelled {
            if !busy {
                do {
                    let found = try discover()
                    if profile == nil || found != connection {
                        busy = true
                        defer { busy = false }
                        try await readProfile()
                    }
                } catch is CancellationError { return }
                catch { disconnect(error) }
            }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }

    func clearFeedback() { feedback = nil; feedbackIsError = false }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let reloadIdentity = identityLoaded
            try await readProfile()
            if reloadIdentity, profile != nil { try await readIdentity() }
        }
        catch { handle(error, disconnect: true) }
    }

    func apply(_ change: ProfileChange) async {
        guard !busy else { return }
        busy = true
        clearFeedback()
        defer { busy = false }
        do {
            let body = try change.payload()
            guard profile != nil, let connection else { throw ClientError(message: "Önce istemciye bağlanın.") }
            guard !change.usesChat || chat != nil else { throw ClientError(message: "Sohbet bağlantısı yok. Yenileyin.") }
            try verifySession(connection)
            _ = try await client.send(connection, method: change.method, path: change.path, body: body)
            for attempt in 0..<4 {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(300)) }
                try verifySession(connection)
                if change.usesChat {
                    do { try await readChat(connection) } catch { chat = nil; throw error }
                } else {
                    do { try await readProfile(includeChat: false) } catch { disconnect(error); throw error }
                }
                try verifySession(connection)
                if change.matches(profile: profile, chat: chat) {
                    feedback = change.usesChat ? "Sohbet profili güncellendi." : "Profil güncellendi."
                    return
                }
            }
            throw ClientError(message: "Değişiklik doğrulanamadı.")
        } catch { handle(error) }
    }

    private func verifySession(_ expected: LocalConnection) throws {
        do {
            guard try discover() == expected else { throw ClientError(message: "İstemci oturumu değişti. Yenileyin.") }
        } catch { disconnect(error); throw error }
    }

    private func currentConnection() throws -> LocalConnection {
        let found: LocalConnection
        do { found = try discover() } catch { disconnect(error); throw error }
        if found != connection { profile = nil; chat = nil; ownedIconIDs = nil; clearIdentity() }
        connection = found
        return found
    }

    private func readProfile(includeChat: Bool = true) async throws {
        let connection = try currentConnection()
        let summoner = try await client.send(connection, method: "GET", path: "/lol-summoner/v1/current-summoner")
        let metadata = try await client.send(connection, method: "GET", path: Self.profilePath)
        try verifySession(connection)
        let updatedProfile = try Self.parseProfile(summoner: summoner, metadata: metadata)
        if profile?.summonerID != updatedProfile.summonerID { chat = nil; ownedIconIDs = nil; clearIdentity() }
        profile = updatedProfile
        connectionText = "Bağlı"
        if includeChat {
            do {
                let data = try await client.send(connection, method: "GET", path: IdentityAPI.icons)
                guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ClientError(message: "Simge yanıtı geçersiz.") }
                try verifySession(connection)
                ownedIconIDs = Set(rows.compactMap { $0["ownershipType"] as? String == "OWNED" ? $0["itemId"] as? Int : nil })
            } catch is CancellationError { throw CancellationError() }
            catch { ownedIconIDs = nil }
            do { try await readChat(connection) }
            catch is CancellationError { throw CancellationError() }
            catch { chat = nil }
        }
    }

    private func readChat(_ connection: LocalConnection) async throws {
        let data = try await client.send(connection, method: "GET", path: "/lol-chat/v1/me")
        try verifySession(connection)
        chat = try Self.parseChat(data)
    }

    static func parseChat(_ data: Data) throws -> ChatProfile {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["statusMessage"] as? String,
              let availability = object["availability"] as? String else {
            throw ClientError(message: "Sohbet yanıtı geçersiz.")
        }
        let lol = object["lol"] as? [String: Any] ?? [:]
        return ChatProfile(status: status, availability: availability, iconID: object["icon"] as? Int,
                           queue: lol["rankedLeagueQueue"] as? String ?? "",
                           tier: lol["rankedLeagueTier"] as? String ?? "",
                           division: lol["rankedLeagueDivision"] as? String ?? "")
    }

    private func disconnect(_ error: Error) {
        connection = nil
        profile = nil
        chat = nil
        clearIdentity()
        ownedIconIDs = nil
        connectionText = error is ClientError ? error.localizedDescription : "İstemci bağlantısı kesildi."
    }

    private func handle(_ error: Error, disconnect shouldDisconnect: Bool = false) {
        if shouldDisconnect || (error as? URLError) != nil || (error as? ClientError)?.connectionLost == true { disconnect(error) }
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        feedbackIsError = true
        feedback = error is ClientError ? error.localizedDescription : "İşlem tamamlanamadı."
    }

    static func parseProfile(summoner: Data, metadata: Data) throws -> PlayerProfile {
        guard let s = try JSONSerialization.jsonObject(with: summoner) as? [String: Any],
              let id = (s["summonerId"] as? NSNumber)?.int64Value, id > 0,
              let name = (s["gameName"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? s["displayName"] as? String, !name.isEmpty else {
            throw ClientError(message: "Profil yanıtı geçersiz.")
        }
        let raw = try JSONSerialization.jsonObject(with: metadata)
        let value: Any?
        if let object = raw as? [String: Any] {
            value = object["backgroundSkinId"] ?? (object["key"] as? String == "backgroundSkinId" ? object["value"] : nil)
        } else if let rows = raw as? [[String: Any]] {
            value = rows.first(where: { $0["key"] as? String == "backgroundSkinId" })?["value"]
        } else { throw ClientError(message: "Arka plan yanıtı geçersiz.") }
        let backgroundID = value as? Int ?? (value as? String).flatMap(Int.init)
        let tag = s["tagLine"] as? String ?? ""
        return PlayerProfile(summonerID: id, name: name + (tag.isEmpty ? "" : "#" + tag), level: s["summonerLevel"] as? Int ?? 0, iconID: s["profileIconId"] as? Int ?? 0, backgroundID: backgroundID)
    }
}


extension ProfileStore {
    private func clearIdentity() {
        identity = nil
        identityLoaded = false
        flagPayloads = [:]
    }

    func loadIdentity() async {
        guard !busy else { return }
        busy = true
        clearFeedback()
        defer { busy = false }
        do { try await readIdentity() } catch { handle(error) }
    }

    private func identityAccount(_ expected: LocalConnection, id: Int64) async throws {
        try verifySession(expected)
        guard connection == expected, profile?.summonerID == id else { throw ClientError(message: "Hesap değişti. Yenileyin.") }
        let data = try await client.send(expected, method: "GET", path: "/lol-summoner/v1/current-summoner")
        try verifySession(expected)
        guard (try IdentityAPI.object(data)["summonerId"] as? NSNumber)?.int64Value == id else {
            let error = ClientError(message: "Hesap değişti. Yenileyin.")
            disconnect(error)
            throw error
        }
    }

    private func readIdentity() async throws {
        guard let connection, let profile else { throw ClientError(message: "Önce istemciye bağlanın.") }
        let accountID = profile.summonerID
        try await identityAccount(connection, id: accountID)
        var preferences: IdentityPreferences?
        var challenges: [PlayerChallenge] = []
        var titles: [PlayerTitle] = []
        var banners: [PlayerBanner] = []
        var regalia: RegaliaSelection?
        var flags: [PlayerFlag] = []
        var payloads: [Int: [String: Any]] = [:]
        var equipped: Int?
        var failures = 0
        func read<T>(_ path: String, parse: (Data) throws -> T) async throws -> T? {
            do {
                try verifySession(connection)
                let data = try await client.send(connection, method: "GET", path: path)
                try verifySession(connection)
                return try parse(data)
            } catch is CancellationError { throw CancellationError() }
            catch {
                if (error as? URLError)?.code == .cancelled { throw error }
                if (error as? ClientError)?.connectionLost == true { throw error }
                failures += 1
                return nil
            }
        }
        preferences = try await read(IdentityAPI.summary) { try IdentityPreferences.parse(IdentityAPI.object($0)) }
        challenges = try await read(IdentityAPI.challenges, parse: IdentityAPI.parseChallenges) ?? []
        titles = try await read(IdentityAPI.titles, parse: IdentityAPI.parseTitles) ?? []
        banners = try await read(IdentityAPI.banners, parse: IdentityAPI.parseBanners) ?? []
        regalia = try await read(IdentityAPI.regalia) { try RegaliaSelection.parse(IdentityAPI.object($0)) }
        if let parsed = try await read(IdentityAPI.flags, parse: IdentityAPI.parseFlags) { flags = parsed.flags; payloads = parsed.payloads }
        equipped = try await read(IdentityAPI.equipped) { try IdentityAPI.object($0)["itemId"] as? Int } ?? nil
        try await identityAccount(connection, id: accountID)
        flagPayloads = payloads
        identity = IdentitySnapshot(preferences: preferences, challenges: challenges, titles: titles, banners: banners, regalia: regalia, flags: flags, equippedFlagID: equipped)
        identityLoaded = true
        if failures > 0 {
            feedbackIsError = true
            feedback = "Bazı kimlik alanları yüklenemedi."
        }
    }

    func saveIdentity(_ edit: IdentityEdit) async {
        guard !busy else { return }
        busy = true
        clearFeedback()
        defer { busy = false }
        do {
            guard let connection, let profile, let identity else { throw ClientError(message: "Önce kimliği yükleyin.") }
            let accountID = profile.summonerID
            try await identityAccount(connection, id: accountID)
            let path: String
            let method: String
            let body: [String: Any]
            var expectedPreferences: IdentityPreferences?
            switch edit {
            case .tokens(let ids):
                guard ids.count <= 3, ids.allSatisfy({ id in identity.challenges.contains { $0.id == id } }) else { throw ClientError(message: "Sembol seçimi geçersiz.") }
                path = IdentityAPI.preferences; method = "POST"
                var current = try IdentityPreferences.parse(IdentityAPI.object(await client.send(connection, method: "GET", path: IdentityAPI.summary)))
                current.challengeIDs = ids
                expectedPreferences = current; body = current.payload
            case .title(let id):
                guard id == -1 || id == 0 || identity.titles.contains(where: { $0.id == id }) else { throw ClientError(message: "Unvan seçimi geçersiz.") }
                path = IdentityAPI.preferences; method = "POST"
                var current = try IdentityPreferences.parse(IdentityAPI.object(await client.send(connection, method: "GET", path: IdentityAPI.summary)))
                current.titleID = id
                expectedPreferences = current; body = current.payload
            case .banner(let id):
                guard let banner = identity.banners.first(where: { $0.id == id }) else { throw ClientError(message: "Sancak seçimi geçersiz.") }
                guard banner.isOwned else { throw ClientError(message: "Bu sancak kilitli.") }
                let inventory = try await client.send(connection, method: "GET", path: IdentityAPI.banners)
                guard try IdentityAPI.parseBanners(inventory).contains(where: { $0.id == id && $0.isOwned }) else {
                    throw ClientError(message: "Bu sancak artık seçilemiyor.")
                }
                path = IdentityAPI.preferences; method = "POST"
                var current = try IdentityPreferences.parse(IdentityAPI.object(await client.send(connection, method: "GET", path: IdentityAPI.summary)))
                current.bannerID = id
                expectedPreferences = current; body = current.payload
            case .regalia(let selection):
                guard identity.regalia != nil, ["none", "prestige", "ranked"].contains(selection.crest),
                      ["blank", "lastSeasonHighestRank"].contains(selection.banner), (1...21).contains(selection.prestige) else { throw ClientError(message: "Çerçeve seçimi geçersiz.") }
                path = IdentityAPI.regalia; method = "PUT"; body = selection.payload
            case .flag(let id):
                guard let selected = flagPayloads[id] else { throw ClientError(message: "Bayrak seçimi geçersiz.") }
                path = IdentityAPI.equipped; method = "PUT"; body = selected
            }
            // Check both lockfile and account after any preflight read, immediately before writing.
            try await identityAccount(connection, id: accountID)
            do {
                _ = try await client.send(connection, method: method, path: path, body: JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]))
            } catch let error as ClientError {
                guard case .banner(let id) = edit, let code = error.statusCode, code == 400 || code == 403,
                      let banner = identity.banners.first(where: { $0.id == id }) else { throw error }
                throw ClientError(message: "League “\(banner.name)” seçimini reddetti (\(code)).", statusCode: code)
            }
            try await identityAccount(connection, id: accountID)
            let readPath = path == IdentityAPI.preferences ? IdentityAPI.summary : path
            var updatedPreferences = identity.preferences
            var updatedRegalia = identity.regalia
            var updatedFlag = identity.equippedFlagID
            var applied = false
            for attempt in 0..<4 {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(300)) }
                try verifySession(connection)
                let result = try IdentityAPI.object(await client.send(connection, method: "GET", path: readPath))
                try await identityAccount(connection, id: accountID)
                if let expectedPreferences {
                    let actual = try IdentityPreferences.parse(result)
                    updatedPreferences = actual
                    applied = actual == expectedPreferences
                } else {
                    switch edit {
                    case .regalia(let value):
                        let actual = try RegaliaSelection.parse(result)
                        updatedRegalia = actual; applied = actual == value
                    case .flag(let id):
                        updatedFlag = result["itemId"] as? Int
                        applied = updatedFlag == id && NSDictionary(dictionary: result).isEqual(to: body)
                    default: break
                    }
                }
                if applied { break }
            }
            self.identity = IdentitySnapshot(preferences: updatedPreferences, challenges: identity.challenges, titles: identity.titles, banners: identity.banners, regalia: updatedRegalia, flags: identity.flags, equippedFlagID: updatedFlag)
            guard applied else {
                if case .banner(let id) = edit, updatedPreferences?.bannerID != id {
                    throw ClientError(message: "League seçilen sancağı uygulamadı.")
                }
                if case .tokens(let ids) = edit, Set(ids).count < ids.count, updatedPreferences?.challengeIDs != ids {
                    throw ClientError(message: "İstemci yinelenen sembol yuvalarını uygulamadı.")
                }
                throw ClientError(message: "Kimlik değişikliği doğrulanamadı.")
            }
            if case .banner = edit { feedback = "Sancak değiştirildi." }
            else { feedback = "Kimlik güncellendi." }
        } catch { handle(error) }
    }
}
