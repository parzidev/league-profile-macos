import SwiftUI

// Restrict the local client to champion-specific featured Eternals operations.
enum EternalsRoute {
    static func permits(method: String, path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.first == "", !path.contains("//") else { return false }
        func positive(_ value: Substring) -> Bool {
            !value.isEmpty && value.allSatisfy { $0.isASCII && $0.isNumber } && (Int(value) ?? 0) > 0
        }
        if parts.count == 5, method == "GET", parts[1] == "lol-statstones", positive(parts[4]) {
            return (parts[2] == "v2" && parts[3] == "player-statstones-self") ||
                (parts[2] == "v1" && parts[3] == "featured-champion-statstones")
        }
        return parts.count == 6 && method == "POST" && parts[1] == "lol-statstones" &&
            parts[2] == "v1" && parts[3] == "featured-champion-statstones" && positive(parts[4]) &&
            parts[5].count == 36 && UUID(uuidString: String(parts[5])) != nil
    }
}

struct EternalStone: Identifiable {
    let id: String
    let name: String
    let value: String
    let milestone: String
    let raw: [String: Any]

    init?(_ raw: [String: Any], champion: Int) {
        guard let id = raw["statstoneId"] as? String, UUID(uuidString: id) != nil,
              raw["boundChampionItemId"] as? Int == champion, let name = raw["name"] as? String else { return nil }
        self.id = id.lowercased()
        self.name = name
        value = raw["formattedValue"] as? String ?? ""
        milestone = raw["formattedMilestoneLevel"] as? String ?? ""
        self.raw = raw
    }
}

enum EternalsData {
    static func featured(_ data: Data, champion: Int) throws -> [EternalStone] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]], rows.count <= 3 else {
            throw ClientError(message: "Ebedi yanıtı geçersiz.")
        }
        let stones = rows.compactMap { EternalStone($0, champion: champion) }
        guard stones.count == rows.count, Set(stones.map(\.id)).count == stones.count else { throw ClientError(message: "Ebedi yanıtı geçersiz.") }
        return stones
    }

    static func owned(_ data: Data, champion: Int) throws -> [EternalStone] {
        guard let sets = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ClientError(message: "Ebedi envanteri geçersiz.") }
        var result: [EternalStone] = []
        for set in sets {
            guard let rows = set["statstones"] as? [[String: Any]] else { throw ClientError(message: "Ebedi envanteri geçersiz.") }
            for row in rows where (row["playerRecord"] as? [String: Any])?["entitled"] as? Bool == true {
                guard let stone = EternalStone(row, champion: champion) else { throw ClientError(message: "Ebedi envanteri geçersiz.") }
                if !result.contains(where: { $0.id == stone.id }) { result.append(stone) }
            }
        }
        return result
    }

    static func payload(slot: Int, replacement: String, owned: [EternalStone], featured: [EternalStone]) throws -> Data {
        guard (0..<3).contains(slot), slot <= featured.count,
              owned.contains(where: { $0.id == replacement }),
              !featured.contains(where: { $0.id == replacement }) else { throw ClientError(message: "Ebedi seçimi geçersiz.") }
        return try JSONSerialization.data(withJSONObject: ["index": slot, "existingFeatured": featured.map(\.raw)], options: [.sortedKeys])
    }
}

@MainActor
final class EternalsModel: ObservableObject {
    @Published private(set) var featured: [EternalStone] = []
    @Published private(set) var owned: [EternalStone] = []
    @Published private(set) var busy = false
    @Published private(set) var feedback: String?
    @Published private(set) var isError = false
    private let client: LocalClient
    private let discover: () throws -> LocalConnection
    private var connection: LocalConnection?
    private var account: Int64?
    private var champion: Int?
    private var generation = UUID()

    init(client: LocalClient = LocalClient(), discover: @escaping () throws -> LocalConnection = LocalConnection.discover) {
        self.client = client
        self.discover = discover
    }

    func reset() {
        generation = UUID()
        featured = []; owned = []; connection = nil; account = nil; champion = nil
        feedback = nil; busy = false
    }

    private func verify(_ connection: LocalConnection, account: Int64) async throws {
        guard try discover() == connection else { throw ClientError(message: "İstemci oturumu değişti. Yenileyin.") }
        let data = try await client.send(connection, method: "GET", path: "/lol-summoner/v1/current-summoner")
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (object?["summonerId"] as? NSNumber)?.int64Value == account, try discover() == connection else {
            throw ClientError(message: "Hesap değişti. Yenileyin.")
        }
        try Task.checkCancellation()
    }

    func load(champion: Int?, account: Int64?) async {
        reset()
        guard let champion, champion > 0, let account else { return }
        let token = generation
        busy = true
        defer { if token == generation { busy = false } }
        do {
            let connection = try discover()
            try await verify(connection, account: account)
            let ownedData = try await client.send(connection, method: "GET", path: "/lol-statstones/v2/player-statstones-self/\(champion)")
            let featuredData = try await client.send(connection, method: "GET", path: "/lol-statstones/v1/featured-champion-statstones/\(champion)")
            try await verify(connection, account: account)
            guard token == generation else { return }
            owned = try EternalsData.owned(ownedData, champion: champion)
            featured = try EternalsData.featured(featuredData, champion: champion)
            self.connection = connection; self.account = account; self.champion = champion
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            feedback = error.localizedDescription; isError = true
        }
    }

    func apply(slot: Int, replacement: String, currentAccount: @escaping () -> Int64?) async {
        guard !busy, let connection, let account, let champion, currentAccount() == account else { return }
        let token = generation
        let previous = featured.map(\.id)
        busy = true; feedback = nil; isError = false
        defer { if token == generation { busy = false } }
        do {
            try await verify(connection, account: account)
            let ownedData = try await client.send(connection, method: "GET", path: "/lol-statstones/v2/player-statstones-self/\(champion)")
            let featuredData = try await client.send(connection, method: "GET", path: "/lol-statstones/v1/featured-champion-statstones/\(champion)")
            let freshOwned = try EternalsData.owned(ownedData, champion: champion)
            let freshFeatured = try EternalsData.featured(featuredData, champion: champion)
            guard freshFeatured.map(\.id) == previous else { throw ClientError(message: "Vitrin değişti. Yenileyin.") }
            let body = try EternalsData.payload(slot: slot, replacement: replacement, owned: freshOwned, featured: freshFeatured)
            try await verify(connection, account: account)
            guard token == generation, currentAccount() == account else { throw CancellationError() }
            _ = try await client.send(connection, method: "POST", path: "/lol-statstones/v1/featured-champion-statstones/\(champion)/\(replacement)", body: body)
            let readback = try await client.send(connection, method: "GET", path: "/lol-statstones/v1/featured-champion-statstones/\(champion)")
            try await verify(connection, account: account)
            guard token == generation, currentAccount() == account else { throw CancellationError() }
            featured = try EternalsData.featured(readback, champion: champion)
            owned = freshOwned
            var expected = previous
            if slot < expected.count { expected[slot] = replacement } else { expected.append(replacement) }
            guard featured.map(\.id) == expected else { throw ClientError(message: "Değişiklik doğrulanamadı. Vitrin yeniden okundu.") }
            feedback = "Ebedi vitrini güncellendi."
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            feedback = error.localizedDescription; isError = true
        }
    }
}

struct EternalsView: View {
    @ObservedObject var store: ProfileStore
    let champions: [Champion]
    @StateObject private var model = EternalsModel()
    @State private var query = ""
    @State private var selectedChampion: Int?
    @State private var slot: Int?
    @State private var replacement: String?
    private let accent = Color(red: 0.23, green: 0.46, blue: 0.43)
    private var filtered: [Champion] { champions.filter { query.isEmpty || $0.name.localizedStandardContains(query) } }
    private var loadKey: String { "\(store.profile?.summonerID ?? 0):\(selectedChampion ?? 0)" }
    private var disabled: Bool { store.profile == nil || store.busy || model.busy }

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Şampiyon ara", text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filtered) { champion in
                            Button {
                                selectedChampion = champion.key; slot = nil; replacement = nil
                            } label: {
                                HStack(spacing: 9) {
                                    AsyncImage(url: champion.imageURL) { image in image.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.1) }
                                        .frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 4))
                                    Text(champion.name).foregroundStyle(.primary)
                                    Spacer()
                                    if selectedChampion == champion.key { Image(systemName: "checkmark").foregroundStyle(accent) }
                                }.padding(6).background(selectedChampion == champion.key ? accent.opacity(0.1) : .clear)
                            }.buttonStyle(.plain).disabled(model.busy)
                        }
                    }
                }
            }.frame(width: 185)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(champions.first(where: { $0.key == selectedChampion })?.name ?? "Ebediler").font(.title2.weight(.semibold))
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    Button("Yenile", systemImage: "arrow.clockwise") {
                        slot = nil; replacement = nil
                        Task { await model.load(champion: selectedChampion, account: store.profile?.summonerID) }
                    }.disabled(disabled || selectedChampion == nil)
                }
                if store.profile == nil { Text("League istemcisi bekleniyor.").foregroundStyle(.secondary) }
                else if selectedChampion == nil { Text("Şampiyon seçin.").foregroundStyle(.secondary) }
                else {
                    Text("Vitrin").font(.headline)
                    ForEach(0..<3, id: \.self) { index in
                        Button { slot = index; replacement = nil } label: {
                            HStack {
                                Image(systemName: slot == index ? "largecircle.fill.circle" : "circle").foregroundStyle(slot == index ? accent : .secondary)
                                Text("\(index + 1).").foregroundStyle(.secondary)
                                if model.featured.indices.contains(index) { stoneLabel(model.featured[index]) }
                                else { Text("Boş").foregroundStyle(.secondary); Spacer() }
                            }.padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(disabled || index > model.featured.count)
                    }
                    Divider()
                    Text("Sahip olunan Ebediler").font(.headline)
                    if model.owned.isEmpty && !model.busy { Text("Sahip olunan Ebedi yok.").foregroundStyle(.secondary) }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.owned) { stone in
                                let featured = model.featured.contains { $0.id == stone.id }
                                Button { replacement = stone.id } label: {
                                    HStack {
                                        Image(systemName: replacement == stone.id ? "checkmark.circle.fill" : featured ? "checkmark" : "circle").foregroundStyle(replacement == stone.id ? accent : .secondary)
                                        stoneLabel(stone)
                                    }.padding(.vertical, 8).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(disabled || slot == nil || featured)
                                Divider()
                            }
                        }
                    }
                    HStack {
                        if let feedback = model.feedback { Text(feedback).foregroundStyle(model.isError ? Color.red : .secondary).font(.callout) }
                        Spacer()
                        Button("Uygula") {
                            guard let slot, let replacement else { return }
                            Task {
                                await model.apply(slot: slot, replacement: replacement) { store.profile?.summonerID }
                                self.replacement = nil
                            }
                        }.disabled(disabled || slot == nil || replacement == nil)
                    }
                }
                if selectedChampion == nil { Spacer() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .tint(accent)
        .task(id: loadKey) {
            slot = nil; replacement = nil
            await model.load(champion: selectedChampion, account: store.profile?.summonerID)
        }
    }

    private func stoneLabel(_ stone: EternalStone) -> some View {
        HStack {
            Text(stone.name).lineLimit(1)
            Spacer()
            Text(stone.value.isEmpty ? "—" : stone.value).monospacedDigit().foregroundStyle(.secondary)
            if !stone.milestone.isEmpty { Text("Aşama \(stone.milestone)").font(.caption).foregroundStyle(.secondary) }
        }
    }
}
