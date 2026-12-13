import SwiftUI
import AppKit

struct ContentView: View {
    @StateObject private var store = ProfileStore()
    @State private var champions: [Champion] = []
    @State private var selectedChampion: Champion?
    @State private var currentSkin: Skin?
    @State private var search = ""
    @State private var loading = true
    @State private var catalogError: String?
    @State private var launchError: String?
    @State private var section = "Arka plan"
    @State private var draftStatus = ""
    @State private var draftAvailability = ""
    @State private var draftQueue = ""
    @State private var draftTier = ""
    @State private var draftDivision = ""
    @State private var draftAccount: Int64?
    @State private var identityAccount: Int64?
    @State private var tokenSlots: [Int?] = [nil, nil, nil]
    @State private var selectedTitle = 0
    @State private var selectedBanner = ""
    @State private var selectedFlag = 0
    @State private var selectedCrest = ""
    @State private var selectedBannerType = ""
    @State private var selectedPrestige = 1
    private let accent = Color(red: 0.20, green: 0.47, blue: 0.44)
    private var filtered: [Champion] {
        champions.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var layout: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let feedback = store.feedback {
                HStack(spacing: 9) {
                    Image(systemName: store.feedbackIsError ? "exclamationmark.circle" : "checkmark.circle")
                    Text(feedback).textSelection(.enabled)
                    Spacer()
                    Button(action: store.clearFeedback) { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Bildirimi kapat")
                }.font(.callout).foregroundStyle(store.feedbackIsError ? Color.red : accent)
                    .padding(.horizontal, 30).padding(.vertical, 10)
                Divider()
            }
            HStack {
                Picker("Bölüm", selection: $section) {
                    Text("Arka plan").tag("Arka plan")
                    Text("Simgeler").tag("Simgeler")
                    Text("Sohbet").tag("Sohbet")
                    Text("Başarımlar").tag("Başarımlar")
                    Text("Görünüm").tag("Görünüm")
                    Text("Ebediler").tag("Ebediler")
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 600)
                Spacer()
            }.padding(.horizontal, 28).padding(.top, 16)
            Group {
                if section == "Arka plan" {
                    if let selectedChampion {
                        SkinGallery(store: store, champion: selectedChampion) { self.selectedChampion = nil }
                    } else { gallery }
                } else if section == "Simgeler" {
                    IconBrowser(store: store)
                } else if section == "Sohbet" {
                    ChatEditor(store: store, status: $draftStatus, availability: $draftAvailability,
                               queue: $draftQueue, tier: $draftTier, division: $draftDivision)
                } else if section == "Başarımlar" {
                    ChallengesView(store: store, slots: $tokenSlots, refresh: refreshIdentity)
                } else if section == "Görünüm" {
                    AppearanceView(store: store, title: $selectedTitle, banner: $selectedBanner, flag: $selectedFlag,
                                   crest: $selectedCrest, bannerType: $selectedBannerType, prestige: $selectedPrestige, refresh: refreshIdentity)
                } else {
                    EternalsView(store: store, champions: champions)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 720, minHeight: 500)
    }

    private var baseObserved: some View {
        layout
        .tint(accent)
        .task { await store.start() }
        .task { await loadChampions() }
        .task(id: store.profile?.backgroundID) { await loadCurrentSkin() }
        .onChange(of: champions.count) { _, _ in Task { await loadCurrentSkin() } }
        .onChange(of: store.profile?.summonerID) { _, _ in syncChatDraft() }
        .onChange(of: store.chat != nil) { _, _ in syncChatDraft() }
    }

    private var identityObserved: some View {
        baseObserved
        .onChange(of: store.identity != nil) { _, newValue in
            if newValue { syncIdentityDraft() } else { resetIdentityDraft() }
        }
        .onChange(of: store.identity?.preferences) { old, new in
            guard let new else { return }
            if old?.challengeIDs != new.challengeIDs { setSlots(new.challengeIDs) }
            if old?.titleID != new.titleID { selectedTitle = new.titleID }
            if old?.bannerID != new.bannerID { selectedBanner = new.bannerID }
        }
        .onChange(of: store.identity?.regalia) { old, new in
            guard let new else { return }
            if old?.crest != new.crest { selectedCrest = new.crest }
            if old?.banner != new.banner { selectedBannerType = new.banner }
            if old?.prestige != new.prestige { selectedPrestige = new.prestige }
        }
        .onChange(of: store.identity?.equippedFlagID) { _, new in selectedFlag = new ?? 0 }
    }

    var body: some View {
        identityObserved
        .task(id: "\(section)-\(store.profile?.summonerID ?? 0)") {
            guard section == "Başarımlar" || section == "Görünüm", store.profile != nil, store.identity == nil else { return }
            while store.busy && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled && store.identity == nil { await store.loadIdentity() }
            syncIdentityDraft()
        }
        .alert("League açılamadı", isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })) {
            Button("Tamam") { launchError = nil }
        } message: { Text(launchError ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 20)).foregroundStyle(accent).frame(width: 35)
            Text("League Profile").font(.headline)
            Spacer()
            if let profile = store.profile {
                RemoteImage(url: Catalog.iconURL(profile.iconID), cornerRadius: 18).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Seviye \(profile.level)").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text(store.connectionText).lineLimit(1)
                }.font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
            } else {
                Text(store.connectionText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button("League'i aç", action: openLeague).controlSize(.small)
            }
            if store.busy { ProgressView().controlSize(.small) }
            Button { Task { await store.refresh(); syncIdentityDraft(force: true) } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(store.busy).help("Yenile").accessibilityLabel("Yenile")
        }.padding(.horizontal, 27).padding(.vertical, 15)
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Şampiyonlar").font(.system(size: 27, weight: .bold, design: .rounded))
                    Text("\(champions.count) şampiyon").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                TextField("Şampiyon ara", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            }
            if let currentSkin, let champion = currentChampion {
                Button { selectedChampion = champion } label: {
                    HStack(spacing: 15) {
                        RemoteImage(url: currentSkin.imageURL, cornerRadius: 7).frame(width: 122, height: 68).clipped()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("MEVCUT ARKA PLAN").font(.system(size: 10, weight: .semibold)).tracking(0.9).foregroundStyle(.secondary)
                            Text(skinName(currentSkin, champion: champion)).font(.headline)
                            Text(champion.name).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.vertical, 3)
                Divider()
            }
            if let catalogError {
                VStack(spacing: 12) {
                    ContentUnavailableView("Şampiyonlar yüklenemedi", systemImage: "wifi.exclamationmark", description: Text(catalogError))
                    Button("Tekrar dene") { Task { await loadChampions() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 150), spacing: 16)], alignment: .leading, spacing: 19) {
                        ForEach(filtered) { champion in
                            Button { selectedChampion = champion } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    RemoteImage(url: champion.imageURL).aspectRatio(1, contentMode: .fit)
                                    Text(champion.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(28)
    }

    private var currentChampion: Champion? {
        guard let id = store.profile?.backgroundID else { return nil }
        return champions.first { $0.key == id / 1000 }
    }
    private func loadChampions() async {
        loading = true
        catalogError = nil
        do { champions = try await Catalog.shared.champions() } catch { catalogError = error.localizedDescription }
        loading = false
    }
    private func loadCurrentSkin() async {
        guard let id = store.profile?.backgroundID, let champion = currentChampion else { currentSkin = nil; return }
        currentSkin = (try? await Catalog.shared.skins(for: champion))?.first { $0.backgroundID == id }
    }
    private func syncChatDraft() {
        guard let id = store.profile?.summonerID, id != draftAccount, let chat = store.chat else { return }
        draftAccount = id
        draftStatus = chat.status
        draftAvailability = ["chat", "away"].contains(chat.availability) ? chat.availability : ""
        draftQueue = ["RANKED_SOLO_5x5", "RANKED_TFT", "RANKED_FLEX_SR"].contains(chat.queue) ? chat.queue : ""
        draftTier = ["IRON", "BRONZE", "SILVER", "GOLD", "PLATINUM", "EMERALD", "DIAMOND", "MASTER", "GRANDMASTER", "CHALLENGER"].contains(chat.tier) ? chat.tier : ""
        draftDivision = ["I", "II", "III", "IV"].contains(chat.division) ? chat.division : ""
    }
    private func resetIdentityDraft() {
        identityAccount = nil
        tokenSlots = [nil, nil, nil]
        selectedTitle = 0; selectedBanner = ""; selectedFlag = 0
        selectedCrest = ""; selectedBannerType = ""; selectedPrestige = 1
    }
    private func setSlots(_ ids: [Int]) {
        tokenSlots = (0..<3).map { $0 < ids.count ? ids[$0] : nil }
    }
    private func refreshIdentity() {
        Task { await store.loadIdentity(); syncIdentityDraft(force: true) }
    }
    private func syncIdentityDraft(force: Bool = false) {
        guard let id = store.profile?.summonerID, (force || id != identityAccount), let identity = store.identity else { return }
        identityAccount = id
        if let preferences = identity.preferences {
            setSlots(preferences.challengeIDs)
            selectedTitle = preferences.titleID
            selectedBanner = preferences.bannerID
        }
        selectedFlag = identity.equippedFlagID ?? 0
        if let regalia = identity.regalia {
            selectedCrest = regalia.crest
            selectedBannerType = regalia.banner
            selectedPrestige = regalia.prestige
        }
    }
    private func openLeague() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.riotgames.leagueoflegends") else {
            launchError = "League of Legends bulunamadı."
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { Task { @MainActor in launchError = error.localizedDescription } }
        }
    }
}

private func skinName(_ skin: Skin, champion: Champion) -> String {
    skin.name == "default" ? "Klasik \(champion.name)" : skin.name
}

private struct RemoteImage: View {
    let url: URL
    var cornerRadius: CGFloat = 8
    var body: some View {
        Group {
            if url.isFileURL {
                if let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    ZStack { Color.secondary.opacity(0.08); Image(systemName: "photo").foregroundStyle(.tertiary) }
                }
            } else {
                AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            case .failure: ZStack { Color.secondary.opacity(0.08); Image(systemName: "photo").foregroundStyle(.tertiary) }
            default: Color.secondary.opacity(0.08)
            }
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: cornerRadius)).allowsHitTesting(false)
    }
}

private struct SkinGallery: View {
    @ObservedObject var store: ProfileStore
    let champion: Champion
    let back: () -> Void
    @State private var skins: [Skin] = []
    @State private var selected: Skin?
    @State private var loading = true
    @State private var error: String?
    @State private var applying = false
    private var selectedID: Int? { selected.map { $0.backgroundID } }
    private var isCurrent: Bool { selectedID != nil && selectedID == store.profile?.backgroundID }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: back) { Label("Şampiyonlar", systemImage: "chevron.left") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(champion.name).font(.system(size: 27, weight: .bold, design: .rounded))
                    Text(isCurrent ? "Mevcut arka plan" : "Seçilen arka plan")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    guard let selectedID else { return }
                    applying = true
                    Task {
                        await store.apply(.background(selectedID))
                        applying = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if applying { ProgressView().controlSize(.small) }
                        Text(applying ? "Uygulanıyor…" : (isCurrent ? "Mevcut arka plan" : "Arka planı uygula"))
                    }.contentShape(Rectangle())
                }.buttonStyle(.borderedProminent).disabled(selectedID == nil || isCurrent || store.profile == nil || store.busy || applying)
            }
            if let selected {
                GeometryReader { geometry in
                    ZStack(alignment: .bottomLeading) {
                        AsyncImage(url: selected.imageURL) { phase in
                            if let image = phase.image {
                                ZStack {
                                    image.resizable().scaledToFill()
                                        .frame(width: geometry.size.width, height: geometry.size.height)
                                        .blur(radius: 20).overlay(Color.black.opacity(0.32)).clipped()
                                    image.resizable().scaledToFit()
                                        .frame(width: geometry.size.width, height: geometry.size.height)
                                }
                            } else {
                                Color.secondary.opacity(0.08)
                            }
                        }.frame(width: geometry.size.width, height: geometry.size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(isCurrent ? "MEVCUT" : "ÖNİZLEME").font(.system(size: 10, weight: .bold)).tracking(1)
                            Text(skinName(selected, champion: champion)).font(.title2.weight(.semibold))
                        }.foregroundStyle(.white).padding(20)
                    }
                }.frame(minHeight: 140, idealHeight: 270, maxHeight: 330).clipped().allowsHitTesting(false)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                VStack(spacing: 12) {
                    ContentUnavailableView("Kostümler yüklenemedi", systemImage: "wifi.exclamationmark", description: Text(error))
                    Button("Tekrar dene") { Task { await loadSkins() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !skins.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(skins) { skin in
                            Button { selected = skin } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    RemoteImage(url: skin.imageURL, cornerRadius: 6).frame(width: 135, height: 76).clipped()
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected == skin ? Color(red: 0.20, green: 0.47, blue: 0.44) : .clear, lineWidth: 2))
                                    HStack(spacing: 4) {
                                        Text(skinName(skin, champion: champion)).lineLimit(2)
                                        if skin.backgroundID == store.profile?.backgroundID { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(red: 0.20, green: 0.47, blue: 0.44)) }
                                    }.font(.caption).frame(width: 135, alignment: .leading)
                                }.frame(width: 135, alignment: .topLeading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 3)
                }
            }
            Spacer(minLength: 0)
        }.padding(28).task(id: champion.id) { await loadSkins() }
    }
    private func loadSkins() async {
        loading = true
        error = nil
        do {
            skins = try await Catalog.shared.skins(for: champion)
            selected = skins.first { $0.backgroundID == store.profile?.backgroundID } ?? skins.first
        } catch { self.error = error.localizedDescription }
        loading = false
    }
}

private struct IconBrowser: View {
    @ObservedObject var store: ProfileStore
    @State private var icons: [ProfileIcon] = []
    @State private var selected: ProfileIcon?
    @State private var category = "Tümü"
    @State private var search = ""
    @State private var loading = true
    @State private var error: String?
    private let accent = Color(red: 0.20, green: 0.47, blue: 0.44)
    private var results: [ProfileIcon] {
        let source = category == "Chibi" ? Catalog.chibiIcons : icons
        let filtered = source.filter { $0.matches(search) && (category != "Sahip olduklarım" || (store.ownedIconIDs?.contains($0.id) ?? false)) }
        guard let exactID = Int(search.trimmingCharacters(in: .whitespacesAndNewlines)),
              let exact = filtered.first(where: { $0.id == exactID }) else { return filtered }
        return [exact] + filtered.filter { $0.id != exactID }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                Text("Simgeler").font(.system(size: 27, weight: .bold, design: .rounded))
                Spacer()
                TextField("Ad veya ID ara", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
            HStack(spacing: 14) {
                Picker("Simge türü", selection: $category) {
                    Text("Tümü").tag("Tümü")
                    Text("Chibi").tag("Chibi")
                    Text("Sahip olduklarım").tag("Sahip olduklarım")
                }.pickerStyle(.segmented).labelsHidden().frame(width: 320)
                Spacer()
            }
            if let selected {
                HStack(spacing: 12) {
                    RemoteImage(url: selected.imageURL).frame(width: 42, height: 42).clipped()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selected.name).font(.callout.weight(.medium)).lineLimit(1)
                        Text("ID " + String(selected.id) + (store.ownedIconIDs.map { $0.contains(selected.id) ? " · Sahip" : " · Kilitli" } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("Profil simgesi") { Task { await store.apply(.icon(selected.id)) } }
                        .disabled(store.profile == nil || store.busy || selected.id == store.profile?.iconID)
                    Button("Sohbet simgesi (geçici)") { Task { await store.apply(.chatIcon(selected.id)) } }
                        .disabled(store.profile == nil || store.chat == nil || store.busy || selected.id == store.chat?.iconID)
                }
            }
            HStack(spacing: 20) {
                if let profile = store.profile { Text("Profil: " + String(profile.iconID)) }
                if let icon = store.chat?.iconID { Text("Sohbet: " + String(icon)) }
            }.font(.caption).foregroundStyle(.secondary)
            if category == "Sahip olduklarım" && store.ownedIconIDs == nil {
                ContentUnavailableView("Sahip olunan simgeler kullanılamıyor", systemImage: "person.crop.circle.badge.questionmark")
            } else if loading && category != "Chibi" {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error, category == "Tümü", icons.isEmpty {
                VStack(spacing: 12) {
                    ContentUnavailableView("Simgeler yüklenemedi", systemImage: "wifi.exclamationmark", description: Text(error))
                    Button("Tekrar dene") { Task { await loadIcons() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78, maximum: 98), spacing: 14)], alignment: .leading, spacing: 16) {
                        ForEach(results) { icon in
                            Button { selected = icon } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    RemoteImage(url: icon.imageURL).aspectRatio(1, contentMode: .fit)
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected == icon ? accent : .clear, lineWidth: 2))
                                    Text(icon.name).font(.caption2).lineLimit(1)
                                    Text(String(icon.id)).font(.caption2).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("\(icon.name) · \(icon.id)")
                        }
                    }.padding(.bottom, 15)
                }
            }
        }.padding(28).task { await loadIcons() }
            .onChange(of: category) { _, _ in selected = nil; search = "" }
            .onChange(of: search) { _, value in
                if let selected, !selected.matches(value) { self.selected = nil }
            }
    }
    private func loadIcons() async {
        guard icons.isEmpty else { return }
        loading = true; error = nil
        do { icons = try await Catalog.shared.icons() } catch { self.error = error.localizedDescription }
        loading = false
    }
}

private func tierName(_ tier: String) -> String {
    ["IRON": "Demir", "BRONZE": "Bronz", "SILVER": "Gümüş", "GOLD": "Altın", "PLATINUM": "Platin", "EMERALD": "Zümrüt", "DIAMOND": "Elmas", "MASTER": "Ustalık", "GRANDMASTER": "Üstatlık", "CHALLENGER": "Şampiyonluk"][tier.uppercased()] ?? tier
}

private struct ChatEditor: View {
    @ObservedObject var store: ProfileStore
    @Binding var status: String
    @Binding var availability: String
    @Binding var queue: String
    @Binding var tier: String
    @Binding var division: String
    private let tiers = ["IRON", "BRONZE", "SILVER", "GOLD", "PLATINUM", "EMERALD", "DIAMOND", "MASTER", "GRANDMASTER", "CHALLENGER"]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Sohbet").font(.system(size: 27, weight: .bold, design: .rounded))
                VStack(alignment: .leading, spacing: 9) {
                    Text("Durum mesajı").font(.headline)
                    HStack {
                        TextField("Durum mesajı", text: $status).textFieldStyle(.roundedBorder)
                        Button("Durumu uygula") { Task { await store.apply(.status(status)) } }
                            .disabled(store.profile == nil || store.chat == nil || store.busy)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    Text("Çevrimiçi durumu").font(.headline)
                    HStack {
                        Picker("Çevrimiçi durumu", selection: $availability) {
                            if availability.isEmpty { Text("Mevcut değil").tag("") }
                            Text("Çevrimiçi").tag("chat")
                            Text("Uzakta").tag("away")
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 230)
                        Button("Uygula") { Task { await store.apply(.availability(availability)) } }
                            .disabled(store.profile == nil || store.chat == nil || store.busy || availability.isEmpty)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    Text("Sohbet kartı derecesi").font(.headline)
                    HStack {
                        Picker("Kuyruk", selection: $queue) {
                            if queue.isEmpty { Text("Mevcut değil").tag("") }
                            Text("Tek / Çift").tag("RANKED_SOLO_5x5")
                            Text("Esnek").tag("RANKED_FLEX_SR")
                            Text("TFT").tag("RANKED_TFT")
                        }.frame(width: 165)
                        Picker("Aşama", selection: $tier) {
                            if tier.isEmpty { Text("Mevcut değil").tag("") }
                            ForEach(tiers, id: \.self) { Text(tierName($0)).tag($0) }
                        }.frame(width: 160)
                        Picker("Küme", selection: $division) {
                            if division.isEmpty { Text("Mevcut değil").tag("") }
                            ForEach(["I", "II", "III", "IV"], id: \.self) { Text($0) }
                        }.frame(width: 105)
                    }.labelsHidden()
                    Button("Derece görünümünü uygula") {
                        Task { await store.apply(.rank(queue: queue, tier: tier, division: division)) }
                    }.disabled(store.profile == nil || store.chat == nil || store.busy || queue.isEmpty || tier.isEmpty || division.isEmpty)
                }
            }.frame(maxWidth: 670, alignment: .leading).padding(28)
        }
    }
}

private struct ChallengesView: View {
    @ObservedObject var store: ProfileStore
    @Binding var slots: [Int?]
    let refresh: () -> Void
    @State private var active = 0
    @State private var search = ""
    private let accent = Color(red: 0.20, green: 0.47, blue: 0.44)
    private var challenges: [PlayerChallenge] { store.identity?.challenges ?? [] }
    private var filtered: [PlayerChallenge] {
        challenges.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.id).contains(search) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Başarımlar").font(.system(size: 27, weight: .bold, design: .rounded))
                Spacer()
                if store.identity == nil {
                    Button("Yenile", action: refresh).disabled(store.profile == nil || store.busy)
                } else {
                    Button("Vazgeç") { reset() }.disabled(store.identity?.preferences == nil || store.busy)
                    Button("Uygula") {
                        Task {
                            await store.saveIdentity(.tokens(slots.compactMap { $0 }))
                            if !store.feedbackIsError { reset() }
                        }
                    }.buttonStyle(.borderedProminent).disabled(store.profile == nil || store.busy || store.identity?.preferences == nil || slots.compactMap { $0 } == store.identity?.preferences?.challengeIDs)
                }
            }
            if let identity = store.identity, identity.preferences != nil {
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { index in
                        Button { active = index } label: {
                            HStack(spacing: 7) {
                                challengeImage(challenges.first { $0.id == slots[index] }, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(index + 1). yuva").font(.caption).foregroundStyle(.secondary)
                                    Text(challenges.first { $0.id == slots[index] }?.name ?? (slots[index].map { "ID " + String($0) } ?? "Boş"))
                                        .font(.caption.weight(.medium)).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                                .background(active == index ? accent.opacity(0.12) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("\(index + 1). yuva, " + (challenges.first { $0.id == slots[index] }?.name ?? (slots[index].map { "ID " + String($0) } ?? "Boş")))
                            .accessibilityAddTraits(active == index ? .isSelected : [])
                    }
                }
                HStack {
                    Button("Yuvayı kaldır") { slots[active] = nil }.disabled(slots[active] == nil)
                    Button("Üçüne de koy") { if let id = slots[active] { slots = [id, id, id] } }.disabled(slots[active] == nil)
                    Button("Tümünü temizle") { slots = [nil, nil, nil] }.disabled(slots.allSatisfy { $0 == nil })
                    Spacer()
                    TextField("Başarım veya ID ara", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                }
                if filtered.isEmpty {
                    ContentUnavailableView("Başarım bulunamadı", systemImage: "medal")
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                            ForEach(filtered) { challenge in
                                Button { slots[active] = challenge.id } label: {
                                    HStack(spacing: 9) {
                                        challengeImage(challenge, size: 44)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(challenge.name).font(.caption.weight(.medium)).lineLimit(2)
                                            Text(tierName(challenge.level) + " · " + String(challenge.id)).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).help(challenge.description)
                                    .accessibilityLabel("\(challenge.name), \(tierName(challenge.level)), \(String(challenge.id))")
                            }
                        }.padding(.bottom, 12)
                    }
                }
            } else if store.busy {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Başarımlar kullanılamıyor", systemImage: "medal")
            }
        }.padding(28)
    }
    private func reset() {
        let ids = store.identity?.preferences?.challengeIDs ?? []
        slots = (0..<3).map { $0 < ids.count ? ids[$0] : nil }
    }
    @ViewBuilder private func challengeImage(_ challenge: PlayerChallenge?, size: CGFloat) -> some View {
        if let url = challenge?.imageURL {
            RemoteImage(url: url, cornerRadius: 5).frame(width: size, height: size).clipped()
        } else {
            Image(systemName: "medal").foregroundStyle(.secondary).frame(width: size, height: size)
        }
    }
}

private struct AppearanceView: View {
    @ObservedObject var store: ProfileStore
    @Binding var title: Int
    @Binding var banner: String
    @Binding var flag: Int
    @Binding var crest: String
    @Binding var bannerType: String
    @Binding var prestige: Int
    let refresh: () -> Void
    @State private var titleSearch = ""
    private var canEdit: Bool { store.profile != nil && !store.busy }
    private var maxPrestige: Int { min(21, max(1, (store.profile?.level ?? 1) / 25 + 1)) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Görünüm").font(.system(size: 27, weight: .bold, design: .rounded))
                    Spacer()
                    Button("Yenile", action: refresh).disabled(!canEdit)
                }
                if let identity = store.identity {
                    if identity.preferences != nil {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("Unvan").font(.headline)
                            TextField("Unvan ara", text: $titleSearch).textFieldStyle(.roundedBorder).frame(maxWidth: 350)
                            HStack {
                                Picker("Unvan", selection: $title) {
                                    Text("Yok").tag(0)
                                    ForEach(identity.titles.filter { titleSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(titleSearch) || String($0.id).contains(titleSearch) || $0.id == title }) { item in
                                        Text(item.name).tag(item.id)
                                    }
                                }.labelsHidden().frame(maxWidth: 350)
                                Button("Unvanı uygula") { Task { await store.saveIdentity(.title(title)) } }.disabled(!canEdit)
                            }
                        }
                        Divider()
                        BannerPicker(banners: identity.banners, equipped: identity.preferences?.bannerID,
                                     selection: Binding(get: { banner }, set: { id in
                                         if id != banner { store.clearFeedback(); banner = id }
                                     }), canEdit: canEdit) { id in
                            Task { await store.saveIdentity(.banner(id)) }
                        }
                        Divider()
                    }
                    if identity.preferences == nil {
                        Text("Unvan ve sancak bilgileri kullanılamıyor").foregroundStyle(.secondary)
                    }
                    if identity.regalia != nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Profil çerçevesi").font(.headline)
                            HStack {
                                Text("Arma").frame(width: 150, alignment: .leading)
                                Picker("Arma", selection: $crest) {
                                    Text("Yok").tag("none")
                                    Text("Prestij").tag("prestige")
                                    Text("Dereceli").tag("ranked")
                                }.labelsHidden().frame(width: 170)
                                Button("Armayı uygula") { saveRegalia(crest: crest) }.disabled(!canEdit)
                            }
                            HStack {
                                Text("Önceki sezon sancağı").frame(width: 150, alignment: .leading)
                                Picker("Önceki sezon sancağı", selection: $bannerType) {
                                    Text("Yok").tag("blank")
                                    Text("En yüksek derece").tag("lastSeasonHighestRank")
                                }.labelsHidden().frame(width: 170)
                                Button("Sancak türünü uygula") { saveRegalia(banner: bannerType) }.disabled(!canEdit)
                            }
                            HStack {
                                Text("Seviye çerçevesi").frame(width: 150, alignment: .leading)
                                Picker("Seviye çerçevesi", selection: $prestige) {
                                    ForEach(1...maxPrestige, id: \.self) { value in
                                        Text(value == 1 ? "Seviye 1" : "Seviye \((value - 1) * 25)").tag(value)
                                    }
                                }.labelsHidden().frame(width: 170)
                                Button("Çerçeveyi uygula") { saveRegalia(prestige: prestige) }.disabled(!canEdit || prestige > maxPrestige || prestige < 1)
                            }
                        }
                        Divider()
                    }
                    if identity.regalia == nil {
                        Text("Çerçeve bilgileri kullanılamıyor").foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Clash bayrağı").font(.headline)
                        if identity.flags.isEmpty {
                            Text("Bayrak bulunamadı").foregroundStyle(.secondary)
                        } else {
                            HStack {
                                Picker("Clash bayrağı", selection: $flag) {
                                    if !identity.flags.contains(where: { $0.id == flag }) { Text("Seçin").tag(flag) }
                                    ForEach(identity.flags) { item in
                                        Text("\(item.theme) · Sezon \(String(item.seasonID)) · Seviye \(String(item.level))").tag(item.id)
                                    }
                                }.labelsHidden().frame(maxWidth: 350)
                                Button("Bayrağı uygula") { Task { await store.saveIdentity(.flag(flag)) } }
                                    .disabled(!canEdit || !identity.flags.contains(where: { $0.id == flag }))
                            }
                        }
                    }
                    if identity.preferences == nil && identity.regalia == nil && identity.flags.isEmpty {
                        Text("Görünüm bilgileri kullanılamıyor").foregroundStyle(.secondary)
                    }
                } else if store.busy {
                    ProgressView()
                } else {
                    ContentUnavailableView("Görünüm bilgileri kullanılamıyor", systemImage: "person.crop.square")
                }
            }.frame(maxWidth: 700, alignment: .leading).padding(28)
        }
    }
    private func saveRegalia(crest: String? = nil, banner: String? = nil, prestige: Int? = nil) {
        guard var current = store.identity?.regalia else { return }
        if let crest { current.crest = crest }
        if let banner { current.banner = banner }
        if let prestige { current.prestige = prestige }
        Task { await store.saveIdentity(.regalia(current)) }
    }
}

private struct BannerPicker: View {
    let banners: [PlayerBanner]
    let equipped: String?
    @Binding var selection: String
    let canEdit: Bool
    let apply: (String) -> Void

    private var selected: PlayerBanner? { banners.first { $0.id == selection } }
    private var current: PlayerBanner? { banners.first { $0.id == equipped } }
    private let accent = Color(red: 0.20, green: 0.47, blue: 0.44)

    private var previews: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 9) {
                    ForEach(banners) { item in
                        Button { selection = item.id } label: {
                            VStack(spacing: 4) {
                                AsyncImage(url: item.imageURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFit()
                                    } else {
                                        Image(systemName: "flag").foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 48, height: 82)
                                .allowsHitTesting(false)
                                Image(systemName: item.id == equipped ? "checkmark.circle.fill" : (item.isOwned ? "circle" : "lock.fill"))
                                    .font(.caption2)
                                    .foregroundStyle(item.id == equipped ? accent : Color.secondary)
                            }
                            .padding(4)
                            .background(item.id == selection ? accent.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.name + (item.isOwned ? "" : ", Kilitli"))
                        .accessibilityAddTraits(item.id == selection ? .isSelected : [])
                        .help(item.name)
                        .id(item.id)
                    }
                }
            }
            .frame(height: 122)
            .onChange(of: selection, initial: true) { _, id in reader.scrollTo(id, anchor: .center) }
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            AsyncImage(url: selected?.imageURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else if selected?.imageURL == nil || phase.error != nil {
                    Image(systemName: "flag").foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .id(selection)
            .frame(width: 110, height: 246)
            .allowsHitTesting(false)
            .accessibilityLabel(selected?.name ?? "Sancak")

            VStack(alignment: .leading, spacing: 12) {
                Text("Sancak").font(.headline)
                Picker("Sancak", selection: $selection) {
                    if selected == nil { Text("Seçin").tag(selection) }
                    ForEach(banners.filter(\.isOwned)) { item in Text(item.name).tag(item.id) }
                    Divider()
                    ForEach(banners.filter { !$0.isOwned }) { item in
                        Text(item.name + " · Kilitli").tag(item.id)
                    }
                }.labelsHidden().frame(maxWidth: 385)
                previews
                if let item = selected, !item.isOwned {
                    Label("Kilitli", systemImage: "lock.fill").foregroundStyle(.secondary)
                } else if let item = selected, item.id != equipped {
                    Button("Sancağı uygula") { apply(item.id) }
                        .buttonStyle(.borderedProminent).disabled(!canEdit)
                }
                if let current {
                    HStack(spacing: 10) {
                        Text("Takılı sancak · " + current.name).foregroundStyle(.secondary)
                        if current.id != selection {
                            Button("Geri dön") { selection = current.id }.buttonStyle(.link)
                        }
                    }.font(.callout)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
