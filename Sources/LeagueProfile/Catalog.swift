import Foundation

struct Champion: Identifiable, Hashable {
    let id: String
    let key: Int
    let name: String
    let imageURL: URL
}

struct Skin: Identifiable, Hashable {
    let id: Int
    let backgroundID: Int
    let name: String
    let imageURL: URL
}

struct ProfileIcon: Identifiable, Hashable {
    let id: Int
    let name: String
    let imageURL: URL

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil || String(id).contains(query)
    }
}

actor Catalog {
    static let shared = Catalog()
    private let session: URLSession
    private var championCache: [Champion]?
    private var skinCache: [String: [Skin]] = [:]
    private var dataDragonVersion: String?
    private var iconCache: [ProfileIcon]?

    init(session: URLSession = .shared) { self.session = session }

    func champions() async throws -> [Champion] {
        if let championCache { return championCache }
        let version = try await currentVersion()
        let url = URL(string: "https://ddragon.leagueoflegends.com/cdn/\(version)/data/tr_TR/champion.json")!
        let json = try await localizedJSON(turkishURL: url, englishURL: URL(string: "https://ddragon.leagueoflegends.com/cdn/\(version)/data/en_US/champion.json")!) as? [String: Any]
        guard let entries = json?["data"] as? [String: [String: Any]] else { throw CatalogError.invalidResponse }
        championCache = entries.compactMap { key, value in
            guard let id = value["id"] as? String, let keyString = value["key"] as? String, let key = Int(keyString), let name = value["name"] as? String,
                  let imageURL = URL(string: "https://ddragon.leagueoflegends.com/cdn/\(version)/img/champion/\(id).png") else { return nil }
            return Champion(id: id, key: key, name: name, imageURL: imageURL)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return championCache!
    }

    func skins(for champion: Champion) async throws -> [Skin] {
        if let cached = skinCache[champion.id] { return cached }
        let version = try await currentVersion()
        let url = URL(string: "https://ddragon.leagueoflegends.com/cdn/\(version)/data/tr_TR/champion/\(champion.id).json")!
        let root = try await localizedJSON(turkishURL: url, englishURL: URL(string: "https://ddragon.leagueoflegends.com/cdn/\(version)/data/en_US/champion/\(champion.id).json")!) as? [String: Any]
        let data = root?["data"] as? [String: [String: Any]]
        let details = data?[champion.id] ?? data?.values.first
        guard let rawSkins = details?["skins"] as? [[String: Any]] else { throw CatalogError.invalidResponse }
        let skins = Self.parseSkins(rawSkins, championID: champion.id)
        skinCache[champion.id] = skins
        return skins
    }

    func icons() async throws -> [ProfileIcon] {
        if let iconCache { return iconCache }
        let turkishURL = URL(string: "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/tr_tr/v1/summoner-icons.json")!
        let englishURL = URL(string: "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/summoner-icons.json")!
        let catalog: [ProfileIcon]
        do {
            catalog = try Self.parseIcons(try JSONSerialization.jsonObject(with: await data(from: turkishURL)))
        } catch {
            catalog = try Self.parseIcons(try JSONSerialization.jsonObject(with: await data(from: englishURL)))
        }
        iconCache = catalog
        return catalog
    }

    nonisolated static func parseSkins(_ rawSkins: [[String: Any]], championID: String) -> [Skin] {
        rawSkins.compactMap { item -> Skin? in
            guard item["parentSkin"] == nil,
                  let id = item["num"] as? Int,
                  let backgroundID = Int(item["id"] as? String ?? ""),
                  let name = item["name"] as? String else { return nil }
            return Skin(id: id, backgroundID: backgroundID, name: name, imageURL: splashURL(championID: championID, skinNumber: id))
        }
    }

    nonisolated static func iconURL(_ id: Int) -> URL {
        if isLegacyChibiID(id), let url = chibiURL(id) { return url }
        return iconURLForCDN(id)
    }

    nonisolated static var chibiIcons: [ProfileIcon] {
        ([29] + Array(50...78)).map { id in
            ProfileIcon(id: id, name: "Chibi \(id)", imageURL: chibiURL(id) ?? iconURLForCDN(id))
        }
    }

    nonisolated static func parseIcons(_ json: Any) throws -> [ProfileIcon] {
        guard let entries = json as? [[String: Any]] else { throw CatalogError.invalidResponse }
        var icons = entries.compactMap { entry -> ProfileIcon? in
            guard let id = entry["id"] as? Int, id >= 0,
                  let imagePath = entry["imagePath"] as? String,
                  imagePath.hasSuffix("/profile-icons/\(id).jpg") else { return nil }
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (title?.isEmpty == false ? title! : "Simge \(id)")
            return ProfileIcon(id: id, name: name, imageURL: iconURLForCDN(id))
        }
        let knownIDs = Set(icons.map(\.id))
        icons.append(contentsOf: chibiIcons.filter { (50...78).contains($0.id) && !knownIDs.contains($0.id) })
        return icons.sorted { $0.id < $1.id }
    }

    nonisolated static func splashURL(championID: String, skinNumber: Int) -> URL {
        URL(string: "https://ddragon.leagueoflegends.com/cdn/img/champion/splash/\(championID)_\(skinNumber).jpg")!
    }

    private nonisolated static func isLegacyChibiID(_ id: Int) -> Bool {
        (50...78).contains(id)
    }

    private nonisolated static func chibiURL(_ id: Int) -> URL? {
        guard id == 29 || isLegacyChibiID(id) else { return nil }
        if let bundled = Bundle.main.url(forResource: String(id), withExtension: "png", subdirectory: "Chibi") {
            return bundled
        }
        let sourceDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let projectURL = sourceDirectory.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packaging/Chibi/\(id).png")
        return FileManager.default.fileExists(atPath: projectURL.path) ? projectURL : nil
    }

    private nonisolated static func iconURLForCDN(_ id: Int) -> URL {
        URL(string: "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/profile-icons/\(id).jpg")!
    }

    private func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CatalogError.invalidResponse }
        return data
    }

    private func currentVersion() async throws -> String {
        if let dataDragonVersion { return dataDragonVersion }
        let versionData = try await data(from: URL(string: "https://ddragon.leagueoflegends.com/api/versions.json")!)
        guard let versions = try JSONSerialization.jsonObject(with: versionData) as? [String], let version = versions.first else {
            throw CatalogError.invalidResponse
        }
        dataDragonVersion = version
        return version
    }

    private func localizedJSON(turkishURL: URL, englishURL: URL) async throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: await data(from: turkishURL))
        } catch {
            return try JSONSerialization.jsonObject(with: await data(from: englishURL))
        }
    }
}

private enum CatalogError: Error { case invalidResponse }
