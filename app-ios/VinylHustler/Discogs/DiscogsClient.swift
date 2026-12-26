import Foundation

enum DiscogsError: LocalizedError {
    case notLoggedIn
    case http(Int, String)
    /// La pubblicazione potrebbe essere avvenuta (rete caduta dopo l'invio): mai ripetere alla cieca.
    case uncertain(String)
    case noResponse(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: "Non sei collegato a Discogs"
        case .http(let code, let msg): "Discogs \(code): \(msg)"
        case .uncertain(let m): "Esito incerto: \(m) (controlla su Discogs prima di riprovare)"
        case .noResponse(let p): "Nessuna risposta da Discogs per \(p)"
        }
    }
}

/// V79: fino a 60 richieste al minuto (il limite di Discogs, per IP), con due corsie:
///   · alta (tutto quello che tocchi: ricerca, scheda, tracce, Wantlist, annunci, ordini): passa sempre davanti;
///   · bassa (i prezzi «da X € · N in vendita» di Cerca e del Carrello): passa solo se nessuno aspetta in alta e
///     lascia sempre un margine alle richieste in alta. Una richiesta bassa annullata (disco non più a schermo,
///     ricerca vecchia) esce dalla fila e non si manda.
/// Prima (fino alla V78) era una richiesta al secondo in fila unica: i prezzi facevano aspettare la ricerca.
actor RateLimiter {
    /// Richieste al minuto: 55 in alta (5 di margine sotto le 60 di Discogs), 45 in bassa.
    static let limiteAlta = 55
    static let limiteBassa = 45
    /// Tra una richiesta e l'altra almeno questo (niente raffiche tutte nello stesso istante).
    static let distanza: TimeInterval = 0.12
    private var next = Date.distantPast
    private var pausaFino = Date.distantPast
    private var alteInAttesa = 0
    /// Quante ne restano secondo Discogs (header X-Discogs-Ratelimit-Remaining): conta anche le richieste
    /// degli altri telefoni sulla stessa rete.
    private var restanti: Int?
    private var restantiQuando = Date.distantPast
    private(set) var recent: [Date] = []      // per il contatore "API x/60" di Settings

    func waitTurn(bassa: Bool = false) async throws {
        if !bassa { alteInAttesa += 1 }
        defer { if !bassa { alteInAttesa -= 1 } }
        while true {
            try Task.checkCancellation()
            let ora = Date()
            recent.removeAll { $0 < ora.addingTimeInterval(-60) }
            let limite = bassa ? Self.limiteBassa : Self.limiteAlta
            let restaDiscogs = ora.timeIntervalSince(restantiQuando) < 60 ? (restanti ?? 60) : 60
            let libero = ora >= pausaFino && ora >= next && recent.count < limite
                && restaDiscogs > (bassa ? 15 : 2) && (!bassa || alteInAttesa == 0)
            if libero {
                recent.append(ora)
                next = ora.addingTimeInterval(Self.distanza)
                if let r = restanti { restanti = r - 1 }
                return
            }
            try await Task.sleep(for: .milliseconds(bassa ? 200 : 60))
        }
    }

    /// Quello che dice Discogs: se ne restano poche, si rallenta da soli.
    func respect(remaining: Int?) {
        guard let remaining else { return }
        restanti = remaining
        restantiQuando = Date()
        if remaining <= 3 { pausaFino = max(pausaFino, Date().addingTimeInterval(15)) }
    }

    /// Troppe richieste (429): si aspetta un attimo e si riprova.
    func pausa(_ secondi: TimeInterval) {
        pausaFino = max(pausaFino, Date().addingTimeInterval(secondi))
    }

    func usedLastMinute() -> Int {
        recent.filter { $0 > Date().addingTimeInterval(-60) }.count
    }
}

/// Le risposte del catalogo (release, master, prezzi suggeriti, statistiche, ricerche) valgono 10 minuti:
/// riconoscere, mostrare le versioni e calcolare il prezzo dello stesso disco chiede la release una volta sola.
actor ResponseCache {
    private var items: [URL: (Date, Data)] = [:]
    private let ttl: TimeInterval = 600

    static func cacheable(_ path: String) -> Bool {
        ["/releases/", "/masters/", "/marketplace/price_suggestions/", "/marketplace/stats/", "/database/search"]
            .contains { path.hasPrefix($0) }
    }

    func get(_ url: URL) -> Data? {
        guard let item = items[url], Date().timeIntervalSince(item.0) < ttl else { return nil }
        return item.1
    }

    func put(_ url: URL, _ data: Data) {
        if items.count > 500 { items = items.filter { Date().timeIntervalSince($0.value.0) < ttl } }
        items[url] = (Date(), data)
    }

    /// V110 · La stessa scheda chiesta da due parti nello stesso momento (versioni e prezzo di un disco appena riconosciuto)
    /// si chiede a Discogs una volta sola: la seconda aspetta la risposta della prima.
    private var inVolo: [URL: Task<Data, Error>] = [:]

    func unica(_ url: URL, _ lavoro: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let gia = inVolo[url] { return try await gia.value }
        let t = Task { try await lavoro() }
        inVolo[url] = t
        defer { inVolo[url] = nil }
        let dati = try await t.value
        put(url, dati)
        return dati
    }
}

/// Client delle API Discogs (porta di DiscogsAPI in vendi.py).
final class DiscogsClient: @unchecked Sendable {
    static let base = URL(string: "https://api.discogs.com")!
    let limiter = RateLimiter()
    var credentials: DiscogsCredentials?

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    init(credentials: DiscogsCredentials? = CredentialStore.load()) {
        self.credentials = credentials
    }

    // MARK: - Richiesta generica

    func request<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:],
                               body: [String: Any]? = nil, bassa: Bool = false) async throws -> T {
        let data = try await raw(method, path, query: query, body: body, bassa: bassa)
        return try decoder.decode(T.self, from: data)
    }

    func raw(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil,
             bassa: Bool = false) async throws -> Data {
        guard let credentials else { throw DiscogsError.notLoggedIn }
        var comps = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // Dati del catalogo già chiesti da poco: si riusano, senza consumare una delle 60 richieste al minuto.
        let cacheable = method == "GET" && ResponseCache.cacheable(path)
        if cacheable, let hit = await cache.get(comps.url!) { return hit }
        if cacheable, !bassa, path.hasPrefix("/releases/") || path.hasPrefix("/masters/") {
            let url = comps.url!
            let dati = try await cache.unica(url) {
                try await self.send("GET", url, body: nil, credentials: credentials, path: path, bassa: false)
            }
            try Task.checkCancellation()
            return dati
        }
        let data = try await send(method, comps.url!, body: body, credentials: credentials, path: path, bassa: bassa)
        if cacheable { await cache.put(comps.url!, data) }
        return data
    }

    private let cache = ResponseCache()

    private func send(_ method: String, _ url: URL, body: [String: Any]?, credentials: DiscogsCredentials,
                      path: String, bassa: Bool) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(credentials.authorizationHeader(), forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // V110: la prima riprova è quasi subito (un buco di rete dura spesso un attimo: prima si aspettavano 5 secondi)
        let attesaRete: [Double] = [0.4, 1.5, 4, 8, 12, 15]
        let attesaServer: [Double] = [2, 5, 10, 15, 20, 25]
        var forseFatta = false                  // una richiesta mandata di cui non è arrivata la risposta
        for attempt in 0..<6 {
            try await limiter.waitTurn(bassa: bassa)
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let http = response as! HTTPURLResponse
                await limiter.respect(remaining: Int(http.value(forHTTPHeaderField: "X-Discogs-Ratelimit-Remaining") ?? ""))
                switch http.statusCode {
                case 200..<300:
                    return data
                case 429:   // troppe richieste (anche da un altro telefono sulla stessa rete): non è stato creato nulla, si riprova
                    await limiter.pausa(10 + 10 * Double(attempt))
                case 500...:
                    if method == "POST" { throw DiscogsError.uncertain("errore del server \(http.statusCode)") }
                    forseFatta = true
                    try await Task.sleep(for: .seconds(attesaServer[attempt]))
                case 404 where method == "DELETE" && forseFatta:
                    return data         // V110: era già stato tolto al primo tentativo (la risposta si era persa): non è un errore
                default:
                    let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
                    throw DiscogsError.http(http.statusCode, message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
                }
            } catch let error as URLError {
                if method == "POST" { throw DiscogsError.uncertain(error.localizedDescription) }
                forseFatta = true
                try await Task.sleep(for: .seconds(attesaRete[attempt]))
            }
        }
        throw DiscogsError.noResponse(path)
    }

    /// V110 · Un elenco lungo (inventario, collezione, wantlist): la prima pagina dice quante sono, le altre si leggono
    /// quattro alla volta (sempre dentro il limite di Discogs) e tornano nel loro ordine. Prima: una dopo l'altra.
    private func tutteLePagine<P: Decodable & Sendable>(_ path: String, query: [String: String],
                                                        quante: (P) -> Int) async throws -> [P] {
        let prima: P = try await pagina(path, query, 1)
        let n = quante(prima)
        guard n > 1 else { return [prima] }
        var altre: [Int: P] = [:]
        try await withThrowingTaskGroup(of: (Int, P).self) { gruppo in
            var prossima = 2
            while prossima <= min(n, 5) {
                let k = prossima
                gruppo.addTask { (k, try await self.pagina(path, query, k)) }
                prossima += 1
            }
            while let (k, p) = try await gruppo.next() {
                altre[k] = p
                if prossima <= n {
                    let j = prossima
                    gruppo.addTask { (j, try await self.pagina(path, query, j)) }
                    prossima += 1
                }
            }
        }
        return [prima] + (2...n).compactMap { altre[$0] }
    }

    private func pagina<P: Decodable>(_ path: String, _ query: [String: String], _ n: Int) async throws -> P {
        var q = query
        q["page"] = String(n)
        return try await request("GET", path, query: q)
    }

    // MARK: - Account

    func identity() async throws -> Identity { try await request("GET", "/oauth/identity") }
    func user(_ username: String) async throws -> UserProfile { try await request("GET", "/users/\(username)") }

    // MARK: - Database

    /// Ricerca nel database Discogs nel formato del supporto (V82: Vinyl, CD o Cassette; prima solo vinili).
    func search(_ params: [String: String], formato: String = "Vinyl") async throws -> [SearchResult] {
        var q = params
        q["type"] = "release"
        q["format"] = formato
        q["per_page"] = "25"
        let res: SearchResponse = try await request("GET", "/database/search", query: q)
        return res.results
    }

    /// V79 · Cerca: la ricerca nel catalogo Discogs per chi compra (formato, genere, stile, decennio, paese, ordine
    /// «want» o «year» come sul sito). 50 risultati per pagina.
    func cercaCatalogo(_ params: [String: String], pagina: Int = 1) async throws -> SearchPage {
        var q = params
        q["type"] = "release"
        q["per_page"] = "50"
        q["page"] = String(pagina)
        return try await request("GET", "/database/search", query: q)
    }

    /// V79 · Wantlist: aggiunge o toglie un disco dalla Wantlist dell'account su Discogs.
    func wantlist(_ username: String, releaseID: Int, aggiungi: Bool) async throws {
        _ = try await raw(aggiungi ? "PUT" : "DELETE", "/users/\(username)/wants/\(releaseID)")
    }

    func release(_ id: Int, currency: String? = nil, bassa: Bool = false) async throws -> Release {
        try await request("GET", "/releases/\(id)", query: currency.map { ["curr_abbr": $0] } ?? [:], bassa: bassa)
    }

    /// V90 · La stampa principale di un album (quella che Discogs mostra sulla pagina del master).
    func stampaPrincipale(_ masterID: Int) async throws -> Int? {
        let m: MasterPrincipale = try await request("GET", "/masters/\(masterID)")
        return m.mainRelease
    }

    /// Tutte le stampe di un album (master) in un formato (V82: Vinyl, CD o Cassette), fino a 100.
    func masterVersions(_ masterID: Int, formato: String = "Vinyl") async throws -> [MasterVersion] {
        let page: MasterVersionsPage = try await request("GET", "/masters/\(masterID)/versions",
                                                         query: ["per_page": "100", "format": formato])
        return page.versions
    }

    /// Prezzi suggeriti per grado: chiavi "Mint (M)", "Near Mint (NM or M-)", ...
    func priceSuggestions(_ id: Int) async throws -> [String: Money] {
        try await request("GET", "/marketplace/price_suggestions/\(id)")
    }

    /// `bassa`: i prezzi di Cerca e del Carrello passano dopo tutto il resto (V79).
    func stats(_ id: Int, currency: String, bassa: Bool = false) async throws -> MarketplaceStats {
        try await request("GET", "/marketplace/stats/\(id)", query: ["curr_abbr": currency], bassa: bassa)
    }

    // MARK: - Annunci

    func createListing(releaseID: Int, condition: Grade, sleeve: Grade, price: Double,
                       externalID: String, location: String = "", status: String = "For Sale",
                       comments: String = "", allowOffers: Bool = true) async throws -> Int {
        // location: campo privato dell'annuncio (lo vede solo il venditore): dove sta il disco ("Scatola 12").
        // comments: la descrizione che vedono i compratori.
        let res: CreatedListing = try await request("POST", "/marketplace/listings", body: [
            "release_id": releaseID, "condition": condition.discogs, "sleeve_condition": sleeve.discogs,
            "price": price, "status": status, "external_id": externalID, "location": location,
            "comments": comments, "allow_offers": allowOffers,
        ])
        return res.listingId
    }

    func listing(_ id: Int) async throws -> Listing { try await request("GET", "/marketplace/listings/\(id)") }

    /// Modifica di un annuncio: si reinviano TUTTI i campi attuali (altrimenti Discogs azzera quelli mancanti),
    /// cambiando solo quelli in `changes` (come listing_edit_body dello script).
    func editListing(_ id: Int, changes: [String: Any]) async throws {
        let current = try await listing(id)
        var body: [String: Any] = [
            "release_id": current.release.id, "status": current.status,
            "price": current.price?.value ?? 0,
        ]
        if let c = current.condition { body["condition"] = c }
        if let s = current.sleeveCondition { body["sleeve_condition"] = s }
        if let c = current.comments { body["comments"] = c }
        if let e = current.externalId { body["external_id"] = e }
        if let l = current.location { body["location"] = l }
        if let a = current.allowOffers { body["allow_offers"] = a }
        body.merge(changes) { _, new in new }
        _ = try await raw("POST", "/marketplace/listings/\(id)", body: body)
    }

    func deleteListing(_ id: Int) async throws {
        _ = try await raw("DELETE", "/marketplace/listings/\(id)")
    }

    /// Inventario nell'ordine della pagina Discogs (dal più recente).
    func inventory(username: String, status: String) async throws -> [Listing] {
        let pagine: [InventoryPage] = try await tutteLePagine("/users/\(username)/inventory", query: [
            "status": status, "per_page": "100", "sort": "listed", "sort_order": "desc",
        ]) { $0.pagination.pages }
        return pagine.flatMap(\.listings)
    }

    func orders(page: Int = 1) async throws -> OrdersPage {
        try await request("GET", "/marketplace/orders", query: [
            "page": String(page), "per_page": "50", "sort": "id", "sort_order": "desc",
        ])
    }

    // MARK: - Ordini (V60)

    /// Porta l'ordine in un altro stato su Discogs ("In Progress", "Shipped", "Cancelled (Non-Paying Buyer)"…).
    /// Discogs avvisa l'acquirente con un messaggio automatico.
    func setOrderStatus(_ id: String, status: String) async throws {
        _ = try await raw("POST", "/marketplace/orders/\(id)", body: ["status": status])
    }

    /// La conversazione dell'ordine, dalla più vecchia alla più recente.
    func orderMessages(_ id: String) async throws -> [OrderMessage] {
        let page: OrderMessagesPage = try await request("GET", "/marketplace/orders/\(id)/messages",
                                                        query: ["per_page": "100", "page": "1"])
        return page.messages.sorted { ($0.timestamp ?? "") < ($1.timestamp ?? "") }
    }

    /// Scrive all'acquirente; con `status` cambia anche lo stato dell'ordine nello stesso momento
    /// (Discogs mette il cambio di stato in testa al messaggio).
    func postOrderMessage(_ id: String, message: String?, status: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let message, !message.isEmpty { body["message"] = message }
        if let status { body["status"] = status }
        _ = try await raw("POST", "/marketplace/orders/\(id)/messages", body: body)
    }

    // MARK: - Collezione (V93)

    /// Tutta la collezione (cartella 0 = All), dalla più recente aggiunta: 100 copie per pagina.
    func collezione(_ username: String) async throws -> [CollectionItem] {
        let pagine: [CollectionPage] = try await tutteLePagine("/users/\(username)/collection/folders/0/releases", query: [
            "per_page": "100", "sort": "added", "sort_order": "desc",
        ]) { $0.pagination.pages }
        return pagine.flatMap(\.releases)
    }

    /// V108 · Tutta la wantlist di un utente (la sua, o quella pubblica di un altro).
    func wantlistDi(_ username: String) async throws -> [WantItem] {
        let pagine: [WantPage] = try await tutteLePagine("/users/\(username)/wants", query: ["per_page": "100"]) { $0.pagination.pages }
        return pagine.flatMap(\.wants)
    }

    /// Le cartelle della collezione (All, Uncategorized e quelle create dall'utente).
    func cartelle(_ username: String) async throws -> [CollectionFolder] {
        let r: CollectionFoldersResponse = try await request("GET", "/users/\(username)/collection/folders")
        return r.folders
    }

    /// Minimo, medio e massimo della collezione, calcolati da Discogs.
    func valoreCollezione(_ username: String) async throws -> CollectionValue {
        try await request("GET", "/users/\(username)/collection/value")
    }

    /// I campi della collezione (per sapere quale field_id è «Media Condition»).
    func campiCollezione(_ username: String) async throws -> [CollectionField] {
        let r: CollectionFieldsResponse = try await request("GET", "/users/\(username)/collection/fields")
        return r.fields
    }

    /// V95 · Le copie di questa stampa nella collezione (vuoto = non c'è). Sempre chiesto a Discogs: vale anche per quelle aggiunte dal sito.
    func copieInCollezione(_ username: String, releaseID: Int) async throws -> [CopiaCollezione] {
        let r: CopieCollezioneResponse = try await request("GET", "/users/\(username)/collection/releases/\(releaseID)")
        return r.releases
    }

    /// V95 · «Add to Collection»: una copia in più nella collezione, nella cartella Uncategorized (1), come fa Discogs.
    func aggiungiAllaCollezione(_ username: String, releaseID: Int) async throws -> CopiaCollezione {
        let r: NuovaCopiaCollezione = try await request("POST", "/users/\(username)/collection/folders/1/releases/\(releaseID)")
        return CopiaCollezione(instanceId: r.instanceId, folderId: 1)
    }

    /// Toglie una copia dalla collezione (solo quella: le altre copie della stessa stampa restano).
    func togliDallaCollezione(_ username: String, cartella: Int, release: Int, istanza: Int) async throws {
        _ = try await raw("DELETE", "/users/\(username)/collection/folders/\(cartella)/releases/\(release)/instances/\(istanza)")
    }

    /// V93 · Il paese di una stampa (la collezione non lo manda): in corsia bassa, in sottofondo.
    func paese(_ releaseID: Int) async throws -> String? {
        let r: Release = try await request("GET", "/releases/\(releaseID)", bassa: true)
        return r.country
    }

    // V56: tolta download(url): mandava le credenziali Discogs a qualunque indirizzo (non la usava nessuno).
}
