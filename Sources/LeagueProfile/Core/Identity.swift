import Foundation

struct IdentitySnapshot {
    let preferences: IdentityPreferences?
    let challenges: [PlayerChallenge]
    let titles: [PlayerTitle]
    let banners: [PlayerBanner]
    let regalia: RegaliaSelection?
    let flags: [PlayerFlag]
    let equippedFlagID: Int?
}
struct IdentityPreferences: Equatable {
    var challengeIDs: [Int]
    var titleID: Int
    var bannerID: String
    var crestID: String
    var prestigeLevel: Int

    static func parse(_ object: [String: Any]) throws -> Self {
        let titleID: Int
        if object["title"] == nil || object["title"] is NSNull { titleID = 0 }
        else if let title = object["title"] as? [String: Any] {
            if title.isEmpty { titleID = 0 }
            else if let id = title["itemId"] as? Int { titleID = id }
            else { throw ClientError(message: "Unvan yanıtı geçersiz.") }
        } else { throw ClientError(message: "Unvan yanıtı geçersiz.") }
        guard let banner = object["bannerId"] as? String, let crest = object["crestId"] as? String,
              let prestige = object["prestigeCrestBorderLevel"] as? Int else { throw ClientError(message: "Kimlik yanıtı geçersiz.") }
        let ids: [Int]
        if let selected = object["selectedChallengesString"] as? String {
            let parts = selected.split(separator: ",", omittingEmptySubsequences: false)
            if selected.isEmpty { ids = [] }
            else {
                let parsed = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                guard parsed.count == parts.count else { throw ClientError(message: "Sembol yanıtı geçersiz.") }
                ids = parsed
            }
        } else if let top = object["topChallenges"] as? [[String: Any]] { ids = top.compactMap { $0["id"] as? Int } }
        else { throw ClientError(message: "Sembol yanıtı geçersiz.") }
        return Self(challengeIDs: ids, titleID: titleID, bannerID: banner, crestID: crest, prestigeLevel: prestige)
    }
    var payload: [String: Any] {
        ["challengeIds": challengeIDs, "title": String(titleID), "bannerAccent": bannerID,
         "crestBorder": crestID, "prestigeCrestBorderLevel": prestigeLevel]
    }
}
struct PlayerChallenge: Identifiable, Hashable {
    let id: Int
    let name: String
    let level: String
    let description: String
    let imageURL: URL?
}
struct PlayerTitle: Identifiable, Hashable { let id: Int; let name: String }
struct PlayerBanner: Identifiable, Hashable {
    let id: String
    let name: String
    let imageURL: URL?
    let isOwned: Bool
}
struct PlayerFlag: Identifiable, Hashable { let id: Int; let theme: String; let level: Int; let seasonID: Int }
struct RegaliaSelection: Equatable {
    var crest: String
    var banner: String
    var prestige: Int
    static func parse(_ object: [String: Any]) throws -> Self {
        guard let crest = object["preferredCrestType"] as? String, let banner = object["preferredBannerType"] as? String,
              let prestige = object["selectedPrestigeCrest"] as? Int else { throw ClientError(message: "Çerçeve yanıtı geçersiz.") }
        return Self(crest: crest, banner: banner, prestige: prestige)
    }
    var payload: [String: Any] { ["preferredCrestType": crest, "preferredBannerType": banner, "selectedPrestigeCrest": prestige] }
}
enum IdentityEdit { case tokens([Int]), title(Int), banner(String), regalia(RegaliaSelection), flag(Int) }

enum IdentityAPI {
    static let icons = "/lol-inventory/v2/inventory/SUMMONER_ICON"
    static let summary = "/lol-challenges/v1/summary-player-data/local-player"
    static let challenges = "/lol-challenges/v1/challenges/local-player"
    static let titles = "/lol-challenges/v2/titles/local-player"
    static let banners = "/lol-regalia/v3/inventory/REGALIA_BANNER"
    static let preferences = "/lol-challenges/v1/update-player-preferences"
    static let regalia = "/lol-regalia/v2/current-summoner/regalia"
    static let flags = "/lol-banners/v1/current-summoner/flags"
    static let equipped = "/lol-banners/v1/current-summoner/flags/equipped"
    static let reads = [icons, summary, challenges, titles, banners, regalia, flags, equipped]
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClientError(message: "Kimlik yanıtı geçersiz.") }
        return object
    }
    static func asset(_ path: String?) -> URL? {
        guard let path, path.hasPrefix("/lol-game-data/assets/") else { return nil }
        let suffix = String(path.dropFirst("/lol-game-data/assets/".count)).lowercased()
        guard !suffix.contains(".."), !suffix.contains("?"), !suffix.contains("#"), !suffix.contains("\\") else { return nil }
        return URL(string: "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/" + suffix)
    }
    static func parseChallenges(_ data: Data) throws -> [PlayerChallenge] {
        try object(data).values.compactMap { value in
            guard let row = value as? [String: Any], let id = row["id"] as? Int,
                  let name = row["name"] as? String, let level = row["currentLevel"] as? String, !level.isEmpty, level != "NONE" else { return nil }
            let icons = row["levelToIconPath"] as? [String: String]
            return PlayerChallenge(id: id, name: name, level: level, description: row["descriptionShort"] as? String ?? row["description"] as? String ?? "", imageURL: asset(icons?[level]))
        }.sorted { $0.id < $1.id }
    }
    static func parseTitles(_ data: Data) throws -> [PlayerTitle] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ClientError(message: "Unvan yanıtı geçersiz.") }
        return rows.compactMap { row in
            guard let id = row["itemId"] as? Int, let name = row["name"] as? String else { return nil }
            return PlayerTitle(id: id, name: name)
        }
    }
    static func parseBanners(_ data: Data) throws -> [PlayerBanner] {
        var result: [String: PlayerBanner] = [:]
        for value in try object(data).values {
            guard let group = value as? [String: Any] else { continue }
            let isOwned = group["isOwned"] as? Bool == true
            for row in group["items"] as? [[String: Any]] ?? [] {
                guard row["isSelectable"] as? Bool == true, let id = row["id"] as? String, !id.isEmpty else { continue }
                if let existing = result[id], existing.isOwned || !isOwned { continue }
                let localized = (row["localizedName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = localized.isEmpty ? (id == "1" ? "Varsayılan" : id == "2" ? "Dereceli" : "Sancak \(id)") : localized
                result[id] = PlayerBanner(id: id, name: name, imageURL: asset(row["assetPath"] as? String), isOwned: isOwned)
            }
        }
        return result.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    static func parseFlags(_ data: Data) throws -> (flags: [PlayerFlag], payloads: [Int: [String: Any]]) {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ClientError(message: "Bayrak yanıtı geçersiz.") }
        var flags: [PlayerFlag] = []; var payloads: [Int: [String: Any]] = [:]
        for row in rows {
            guard let id = row["itemId"] as? Int, let theme = row["theme"] as? String,
                  let level = row["level"] as? Int, let season = row["seasonId"] as? Int,
                  let earned = row["earnedDateIso8601"] as? String else { continue }
            flags.append(PlayerFlag(id: id, theme: theme, level: level, seasonID: season))
            payloads[id] = ["itemId": id, "theme": theme, "level": level, "seasonId": season, "earnedDateIso8601": earned]
        }
        return (flags, payloads)
    }
}
