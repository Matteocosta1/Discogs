import Foundation
import Observation
import SwiftUI
import UIKit
import WebKit

// PROGRAMMINO «CARRELLO DISCOGS» — ACCESO dalla V103 (build 33), per decisione di Alessandro (5 dic 2026).
//
// Il carrello dell'app e il carrello di Discogs lavorano in parallelo, sullo stesso account:
//   · «Aggiungi al carrello» su una copia: va nel nostro carrello e il programmino, in una pagina Discogs nascosta dentro
//     l'app (con l'accesso dell'utente, lo stesso delle pagine Discogs aperte nell'app), apre QUELLA copia e preme «Add to Cart»;
//   · aggiunto un disco (non una copia): legge le copie in vendita, sceglie la migliore per qualità-prezzo (prezzi e condizioni
//     presi dall'API ufficiale, nella valuta dell'utente) e la mette in tutti e due i carrelli;
//   · tolta dal nostro carrello: il programmino la toglie anche dal carrello Discogs («Remove»);
//   · aprendo il Carrello (e tornando nell'app, al massimo ogni 30 minuti, se c'è qualcosa nei due carrelli) legge il carrello
//     Discogs e allinea il nostro: tolta su Discogs → tolta anche qui; comprata da me → negli ACQUISTI; comprata da un altro →
//     tolta; messa nel carrello dal sito Discogs → entra anche qui;
//   · ogni azione si scrive nel REGISTRO del Carrello; se qualcosa non riesce lo dice e non riprova all'infinito.
//
// Detto e accettato: le regole delle API di Discogs vietano i sistemi automatici sulle loro pagine senza permesso scritto.
// L'interruttore è `acceso`: a falso l'app torna com'era nella V102.
// Sicurezza del programmino: i tasti si cercano per la scritta (inglese, italiano, spagnolo, tedesco, francese, portoghese,
// giapponese, coreano, russo) o per l'etichetta dei tasti-icona; nel carrello Discogs conta solo una riga con il suo «Remove»
// (mai i consigli della pagina) e «vuoto» vale solo se Discogs scrive che è vuoto. Se la pagina non si legge non si tocca niente.

@MainActor
@Observable
final class CarrelloDiscogs {
    static let shared = CarrelloDiscogs()

    /// L'interruttore del programmino (V103: acceso).
    nonisolated static let acceso = true

    /// Ogni quanto, al massimo, si riallinea tornando nell'app.
    private static let ogniQuanto: TimeInterval = 30 * 60
    /// Quante copie in vendita di un disco si confrontano per qualità-prezzo (le più economiche della pagina For Sale).
    private static let copieDaConfrontare = 8

    enum Stato: Equatable {
        case fermo
        case lavoro(String)
        case serveAccesso
    }

    struct Riga: Codable, Identifiable, Hashable {
        var id = UUID()
        var quando: Date
        var testo: String
        var ok: Bool
    }

    private(set) var stato: Stato = .fermo
    private(set) var registro: [Riga] = CarrelloDiscogs.leggiRegistro()
    private(set) var ultimoAllineo: Date?
    /// Le copie che il programmino sta mettendo o togliendo adesso (per «Aggiungo al carrello Discogs…»).
    private(set) var inCorso: Set<Int> = []
    /// I dischi (release) per cui sta scegliendo la copia da mettere nei due carrelli.
    private(set) var dischiInCorso: Set<Int> = []

    /// Il collegamento all'API di Discogs dell'utente (lo stesso dell'app), per i dati esatti delle copie.
    @ObservationIgnored private var client: DiscogsClient?
    private let robot = RobotDiscogs()
    private var coda: Task<Void, Never>?

    private init() {}

    /// All'avvio: il collegamento all'API dell'utente.
    func usa(_ client: DiscogsClient) { self.client = client }

    // MARK: Le azioni

    /// La copia è entrata nel nostro carrello: la mette nel carrello Discogs.
    func aggiungi(_ copia: Int, nome: String) {
        guard Self.acceso else { return }
        inCorso.insert(copia)
        inFila { [weak self] in
            guard let self else { return }
            defer { self.inCorso.remove(copia) }
            self.stato = .lavoro("Metto nel carrello Discogs…")
            do {
                let esito = try await self.robot.aggiungi(copia)
                Carrello.shared.segnaNelCarrelloDiscogs(copia, true)
                self.scrivi(esito == .gia ? "Era già nel carrello Discogs: \(nome)" : "Messa nel carrello Discogs: \(nome)", ok: true)
            } catch let e as RobotDiscogs.Errore {
                self.fallito(e, "Non sono riuscito a metterla nel carrello Discogs: \(nome)")
            } catch {
                self.scrivi("Non sono riuscito a metterla nel carrello Discogs: \(nome)", ok: false)
            }
            self.finito()
        }
    }

    /// Aggiunto un disco (non una copia): il carrello Discogs vuole una copia precisa. Il programmino prende le copie più
    /// economiche dalla pagina For Sale del disco, ne legge prezzo e condizioni dall'API ufficiale (nella valuta dell'utente),
    /// sceglie la migliore per qualità-prezzo, la mette nel nostro carrello (con prezzo, condizioni e venditore) e nel carrello Discogs.
    func aggiungiDisco(_ release: Int, nome: String, valuta: String) {
        guard Self.acceso else { return }
        dischiInCorso.insert(release)
        inFila { [weak self] in
            guard let self else { return }
            defer { self.dischiInCorso.remove(release) }
            self.stato = .lavoro("Scelgo la copia migliore…")
            do {
                guard let client = self.client else { throw DiscogsError.notLoggedIn }
                let numeri = try await self.robot.copieInVendita(release)
                var copie: [CopiaInVendita] = []
                for numero in numeri.prefix(Self.copieDaConfrontare) {
                    guard let c = try? await client.copia(numero, currency: valuta), c.inVendita, c.release.id == release else { continue }
                    copie.append(c)
                }
                guard let scelta = Self.migliore(copie) else {
                    self.scrivi("Nessuna copia in vendita da mettere nel carrello: \(nome)", ok: false)
                    self.finito()
                    return
                }
                Carrello.shared.mettiCopia(scelta, valuta: valuta)
                self.inCorso.insert(scelta.id)
                defer { self.inCorso.remove(scelta.id) }
                self.stato = .lavoro("Metto nel carrello Discogs…")
                let esito = try await self.robot.aggiungi(scelta.id)
                Carrello.shared.segnaNelCarrelloDiscogs(scelta.id, true)
                let condizioni = [Self.sigla(scelta.condition), Self.sigla(scelta.sleeveCondition)].filter { !$0.isEmpty }.joined(separator: " / ")
                self.scrivi("\(esito == .gia ? "Era già nel carrello Discogs" : "Messa nei due carrelli") la copia migliore per qualità-prezzo: \(nome) · \(condizioni)", ok: true)
            } catch let e as RobotDiscogs.Errore {
                self.fallito(e, "Non sono riuscito a mettere nel carrello: \(nome)")
            } catch {
                self.scrivi("Non sono riuscito a mettere nel carrello: \(nome)", ok: false)
            }
            self.finito()
        }
    }

    // MARK: Qualità-prezzo (come nel mock)

    /// Il valore delle condizioni: M 1 · NM 0,95 · VG+ 0,8 · VG 0,6 · G+ 0,4 · il resto 0,3.
    static func valore(_ grado: String?) -> Double {
        switch sigla(grado) {
        case "M": return 1.0
        case "NM or M-": return 0.95
        case "VG+": return 0.8
        case "VG": return 0.6
        case "G+": return 0.4
        default: return 0.3
        }
    }

    /// «Very Good Plus (VG+)» → «VG+»; senza parentesi resta com'è («Generic»).
    static func sigla(_ grado: String?) -> String {
        guard let g = grado, g.hasSuffix(")"), let a = g.lastIndex(of: "(") else { return grado ?? "" }
        return String(g[g.index(after: a)..<g.index(before: g.endIndex)])
    }

    /// Il prezzo diviso il valore delle condizioni (disco 75%, copertina 25%): più basso = conviene di più.
    static func punteggio(_ c: CopiaInVendita) -> Double? {
        guard let prezzo = c.price?.value, prezzo > 0 else { return nil }
        return prezzo / (valore(c.condition) * 0.75 + valore(c.sleeveCondition) * 0.25)
    }

    /// Vince il punteggio più basso: una copia quasi nuova vince su una rovinata se costa poco di più,
    /// a parità di condizioni vince la più economica.
    static func migliore(_ copie: [CopiaInVendita]) -> CopiaInVendita? {
        let conPunti: [(copia: CopiaInVendita, punti: Double)] = copie.compactMap { c -> (copia: CopiaInVendita, punti: Double)? in
            guard let p = punteggio(c) else { return nil }
            return (copia: c, punti: p)
        }
        return conPunti.min { $0.punti < $1.punti }?.copia
    }

    /// La copia è uscita dal nostro carrello: la toglie dal carrello Discogs.
    func togli(_ copia: Int, nome: String) {
        guard Self.acceso else { return }
        inFila { [weak self] in
            guard let self else { return }
            self.stato = .lavoro("Tolgo dal carrello Discogs…")
            do {
                let esito = try await self.robot.togli(copia)
                self.scrivi(esito == .gia ? "Non era nel carrello Discogs: \(nome)" : "Tolta dal carrello Discogs: \(nome)", ok: true)
            } catch let e as RobotDiscogs.Errore {
                self.fallito(e, "Non sono riuscito a toglierla dal carrello Discogs: \(nome)")
            } catch {
                self.scrivi("Non sono riuscito a toglierla dal carrello Discogs: \(nome)", ok: false)
            }
            self.finito()
        }
    }

    /// Tornando nell'app: si riallinea al massimo ogni 30 minuti, solo se c'è qualcosa nei due carrelli
    /// e non manca l'accesso (quello lo chiede il Carrello, con «Accedi a Discogs»).
    func allineaSeServe(client: DiscogsClient) {
        self.client = client
        guard Self.acceso, stato != .serveAccesso,
              Carrello.shared.voci.contains(where: { $0.nelCarrelloDiscogs == true }),
              ultimoAllineo.map({ Date().timeIntervalSince($0) > Self.ogniQuanto }) ?? true else { return }
        Task { await allinea(client: client) }
    }

    /// Discogs → app: legge il carrello Discogs (e gli acquisti) e allinea il nostro.
    func allinea(client: DiscogsClient) async {
        guard Self.acceso else { return }
        self.client = client
        await withCheckedContinuation { (fine: CheckedContinuation<Void, Never>) in
            inFila { [weak self] in
                defer { fine.resume() }
                guard let self else { return }
                await self.allineaOra(client: client)
            }
        }
    }

    private func allineaOra(client: DiscogsClient) async {
        let mie = Carrello.shared.voci.filter { $0.copia != nil && $0.nelCarrelloDiscogs == true }
        ultimoAllineo = Date()
        stato = .lavoro("Allineo con il carrello Discogs…")
        defer { finito() }
        let suDiscogs: Set<Int>
        do {
            suDiscogs = try await robot.leggiCarrello()
        } catch let e as RobotDiscogs.Errore {
            fallito(e, "Non sono riuscito a leggere il carrello Discogs")
            return
        } catch {
            scrivi("Non sono riuscito a leggere il carrello Discogs", ok: false)
            return
        }
        // Discogs → app: le copie messe nel carrello Discogs dal sito o dall'app Discogs entrano anche nel nostro
        let nostre = Set(Carrello.shared.voci.compactMap(\.copia))
        let valuta = Carrello.shared.voci.first?.valuta ?? "EUR"
        for copia in suDiscogs.subtracting(nostre) {
            guard let c = try? await client.copia(copia, currency: valuta, bassa: true), c.inVendita else { continue }
            Carrello.shared.mettiCopia(c, valuta: c.price?.currency ?? valuta)
            Carrello.shared.segnaNelCarrelloDiscogs(copia, true)
            let nome = (c.release.description ?? "").replacingOccurrences(of: #"\s*\([^()]*\)\s*$"#, with: "", options: .regularExpression)
            scrivi("Aggiunta su Discogs: \(nome) · aggiunta anche qui", ok: true)
        }
        // gli acquisti servono solo se qualcosa è sparito dal carrello Discogs
        var comprate: Set<Int>?
        for v in mie {
            guard let copia = v.copia else { continue }
            let ancoraLa = suDiscogs.contains(copia)
            let inVendita = await ancoraInVendita(copia, valuta: v.valuta, client: client)
            if ancoraLa {
                if inVendita == false {                     // nel carrello Discogs ma non si può più comprare
                    Carrello.shared.esceDalCarrello(copia, comprata: false)
                    scrivi("Venduta a un altro: \(v.nome) · tolta dal carrello", ok: true)
                }
                continue
            }
            if comprate == nil { comprate = (try? await robot.leggiAcquisti()) ?? [] }
            if comprate?.contains(copia) == true {
                Carrello.shared.esceDalCarrello(copia, comprata: true)
                scrivi("Comprata: \(v.nome) · negli acquisti", ok: true)
            } else if inVendita == false {
                Carrello.shared.esceDalCarrello(copia, comprata: false)
                scrivi("Venduta a un altro: \(v.nome) · tolta dal carrello", ok: true)
            } else if inVendita == true {
                Carrello.shared.esceDalCarrello(copia, comprata: false)
                scrivi("Tolta su Discogs: \(v.nome) · tolta anche qui", ok: true)
            }
            // inVendita == nil: Discogs non ha risposto, si decide la prossima volta
        }
    }

    /// La copia è ancora in vendita? (API ufficiale: /marketplace/listings/{id}). nil = nessuna risposta.
    private func ancoraInVendita(_ copia: Int, valuta: String, client: DiscogsClient) async -> Bool? {
        do {
            return try await client.copia(copia, currency: valuta, bassa: true).inVendita
        } catch DiscogsError.http(let codice, _) where codice == 404 {
            return false
        } catch {
            return nil
        }
    }

    /// Toccato «Accedi a Discogs»: chiusa la pagina, il Carrello riallinea.
    func accessoFatto() {
        if stato == .serveAccesso { stato = .fermo }
    }

    // MARK: Fila e registro

    /// Una cosa alla volta, nell'ordine in cui arrivano.
    private func inFila(_ lavoro: @escaping @MainActor () async -> Void) {
        let prima = coda
        coda = Task { @MainActor in
            await prima?.value
            await lavoro()
        }
    }

    /// Finito un lavoro: fermo, a meno che serva l'accesso (resta il tasto «Accedi a Discogs»).
    private func finito() {
        if stato != .serveAccesso { stato = .fermo }
    }

    private func fallito(_ e: RobotDiscogs.Errore, _ testo: String) {
        if e == .serveAccesso {
            stato = .serveAccesso
            scrivi("Serve l'accesso a Discogs: \(testo.lowercased())", ok: false)
        } else {
            scrivi("\(testo) (\(e.descrizione))", ok: false)
        }
    }

    private func scrivi(_ testo: String, ok: Bool) {
        if !ok, let prima = registro.first, prima.testo == testo, !prima.ok {
            registro[0].quando = Date()                     // lo stesso errore di fila: una riga sola, con l'ora nuova
        } else {
            registro.insert(Riga(quando: Date(), testo: testo, ok: ok), at: 0)
            if registro.count > 50 { registro.removeLast(registro.count - 50) }
        }
        if let d = try? JSONEncoder().encode(registro) { UserDefaults.standard.set(d, forKey: "vh.registroCarrelloDiscogs") }
    }

    private static func leggiRegistro() -> [Riga] {
        guard let d = UserDefaults.standard.data(forKey: "vh.registroCarrelloDiscogs") else { return [] }
        return (try? JSONDecoder().decode([Riga].self, from: d)) ?? []
    }
}

// MARK: - Il robot: una pagina Discogs nascosta

/// Una pagina Discogs nascosta dentro l'app, con l'accesso dell'utente (lo stesso archivio e lo stesso nome di browser delle
/// pagine Discogs visibili): apre un indirizzo, aspetta che la pagina sia disegnata, preme o legge, e controlla sempre il risultato
/// nel carrello Discogs. Una pagina alla volta, con calma (3 secondi fra una e l'altra), al massimo due tentativi, poi si ferma e lo dice.
@MainActor
final class RobotDiscogs: NSObject, WKNavigationDelegate {
    enum Errore: Error, Equatable {
        case serveAccesso
        case tastoNonTrovato
        case paginaNonCaricata
        case paginaCambiata
        case tempoScaduto

        var descrizione: String {
            switch self {
            case .serveAccesso: "serve l'accesso a Discogs"
            case .tastoNonTrovato: "il tasto non c'è sulla pagina"
            case .paginaNonCaricata: "la pagina non si è caricata"
            case .paginaCambiata: "la pagina del carrello Discogs non si legge"
            case .tempoScaduto: "Discogs non ha risposto in tempo"
            }
        }
    }

    enum Esito { case fatto, gia }

    /// Quello che si legge nella pagina del carrello: "ok" (righe trovate), "vuoto" (Discogs scrive che è vuoto), "?" (non si legge).
    private struct LetturaCarrello: Decodable {
        var stato: String
        var ids: [String]
    }

    // Indirizzi del sito (Discogs aggiunge da solo la lingua: «/it/sell/…»; gli script la ignorano)
    private static let sito = "https://www.discogs.com"
    private static func pagina(_ copia: Int) -> URL { URL(string: "\(sito)/sell/item/\(copia)")! }
    private static func inVendita(_ release: Int) -> URL { URL(string: "\(sito)/sell/release/\(release)?sort=price%2Casc")! }
    private static let carrello = URL(string: "\(sito)/sell/cart")!
    private static let acquisti = URL(string: "\(sito)/sell/purchases")!

    private var web: WKWebView?
    private var attesa: CheckedContinuation<Void, Error>?
    /// Il caricamento in attesa (il tempo scaduto vale solo per il suo, non per la pagina dopo).
    private var giroAttesa = UUID()
    private var ultimaPagina = Date.distantPast

    // MARK: Le azioni

    /// «Add to Cart» sulla pagina della copia, poi il controllo: ora è nel carrello Discogs?
    func aggiungi(_ copia: Int) async throws -> Esito {
        try await tentativi {
            try await self.apri(Self.pagina(copia))
            let r = try await self.aspetta(Self.jsAggiungi(copia), mentre: { $0 == "manca" })
            if r == "premuto" {
                try await self.dopoTocco()
            } else if r != "gia" {
                throw Errore.tastoNonTrovato
            }
            let dentro = try await self.idsNelCarrello().contains(copia)
            guard dentro else { throw Errore.tastoNonTrovato }
            return r == "gia" ? .gia : .fatto
        }
    }

    /// «Remove» sulla riga della copia nel carrello Discogs, poi il controllo: ora non c'è più?
    func togli(_ copia: Int) async throws -> Esito {
        try await tentativi {
            let prima = try await self.idsNelCarrello()
            guard prima.contains(copia) else { return .gia }
            let r = try await self.esegui(Self.jsTogli(copia))
            guard r == "premuto" else { throw Errore.tastoNonTrovato }
            try await self.dopoTocco()
            let ancora = try await self.idsNelCarrello().contains(copia)
            guard !ancora else { throw Errore.tastoNonTrovato }
            return .fatto
        }
    }

    /// I numeri delle copie in vendita di un disco, dalla più economica (pagina For Sale).
    func copieInVendita(_ release: Int) async throws -> [Int] {
        try await tentativi {
            try await self.apri(Self.inVendita(release))
            let testo = try await self.aspetta(Self.jsCopie, mentre: { $0 == "[]" })
            return Self.numeri(testo)
        }
    }

    func leggiCarrello() async throws -> Set<Int> {
        try await tentativi { try await self.idsNelCarrello() }
    }

    /// Le copie comprate di recente (pagina degli acquisti dell'utente).
    func leggiAcquisti() async throws -> Set<Int> {
        try await tentativi {
            try await self.apri(Self.acquisti)
            let testo = try await self.aspetta(Self.jsCopie, mentre: { $0 == "[]" }, alMassimo: 6)
            return Set(Self.numeri(testo))
        }
    }

    // MARK: Pagina, script, tentativi

    /// Le copie nel carrello Discogs. Vuoto solo se Discogs scrive che è vuoto; se la pagina non si legge è un errore
    /// (così il programmino non toglie niente dal nostro carrello per sbaglio).
    private func idsNelCarrello() async throws -> Set<Int> {
        try await apri(Self.carrello)
        let testo = try await aspetta(Self.jsCarrello, mentre: { (Self.lettura($0)?.stato ?? "?") == "?" })
        guard let prima = Self.lettura(testo), prima.stato != "?" else { throw Errore.paginaCambiata }
        guard prima.stato == "ok" else { return [] }
        // un attimo e si rilegge: la pagina può finire di disegnare altre righe
        try await Task.sleep(for: .milliseconds(700))
        let di = try await esegui(Self.jsCarrello)
        let seconda = Self.lettura(di)
        let ids = seconda?.stato == "ok" ? (seconda?.ids ?? prima.ids) : prima.ids
        return Set(ids.compactMap { Int($0) })
    }

    nonisolated private static func lettura(_ testo: String) -> LetturaCarrello? {
        try? JSONDecoder().decode(LetturaCarrello.self, from: Data(testo.utf8))
    }

    nonisolated private static func numeri(_ testo: String) -> [Int] {
        ((try? JSONDecoder().decode([String].self, from: Data(testo.utf8))) ?? []).compactMap { Int($0) }
    }

    /// Al massimo due tentativi; l'accesso mancante non si riprova (serve la persona).
    private func tentativi<T>(_ lavoro: @MainActor () async throws -> T) async throws -> T {
        do {
            return try await lavoro()
        } catch Errore.serveAccesso {
            throw Errore.serveAccesso
        } catch {
            try await Task.sleep(for: .seconds(3))
            return try await lavoro()
        }
    }

    private func apri(_ url: URL) async throws {
        // con calma: almeno 3 secondi fra una pagina e l'altra
        let pausa = 3 - Date().timeIntervalSince(ultimaPagina)
        if pausa > 0 { try await Task.sleep(for: .seconds(pausa)) }
        ultimaPagina = Date()
        let w = pronta()
        let giro = UUID()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            attesa?.resume(throwing: Errore.paginaNonCaricata)
            attesa = c
            giroAttesa = giro
            w.load(URLRequest(url: url, timeoutInterval: 20))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(25))
                if self?.giroAttesa == giro { self?.chiudiAttesa(Errore.tempoScaduto) }
            }
        }
        try controllaAccesso()
    }

    /// Rimandati alla pagina di accesso: serve l'accesso della persona.
    private func controllaAccesso() throws {
        guard let u = web?.url else { return }
        if u.path.contains("/login") || (u.host ?? "").hasPrefix("login.") { throw Errore.serveAccesso }
    }

    /// Esegue lo script finché la pagina non è pronta (al massimo `alMassimo` secondi): le pagine di Discogs
    /// si disegnano anche dopo il caricamento. Restituisce l'ultima risposta.
    private func aspetta(_ js: String, mentre ancora: (String) -> Bool, alMassimo: TimeInterval = 12) async throws -> String {
        let inizio = Date()
        var ultima = ""
        while true {
            try controllaAccesso()
            if let r = try? await esegui(js) {
                ultima = r
                if !ancora(r) { return r }
            }
            if Date().timeIntervalSince(inizio) > alMassimo { return ultima }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Dopo un tocco Discogs registra (la pagina può ricaricarsi): si aspetta che abbia finito.
    private func dopoTocco() async throws {
        try await Task.sleep(for: .milliseconds(1500))
        let w = pronta()
        let inizio = Date()
        while w.isLoading && Date().timeIntervalSince(inizio) < 10 {
            try await Task.sleep(for: .milliseconds(300))
        }
        try await Task.sleep(for: .seconds(1))
        try controllaAccesso()
    }

    private func esegui(_ js: String) async throws -> String {
        try await pronta().evaluateJavaScript(js) as? String ?? ""
    }

    /// La pagina nascosta: grande come un telefono (Discogs la disegna come in Safari), dietro a tutto e quasi trasparente,
    /// dentro la finestra dell'app (così il sito gira come in una pagina vera). Non si tocca e non si vede.
    private func pronta() -> WKWebView {
        let w: WKWebView
        if let web {
            w = web
        } else {
            let conf = WebDiscogs.configurazione()          // lo stesso accesso e lo stesso nome di browser delle pagine Discogs dell'app
            // il «Sei sicuro?» di Discogs (confirm) lo conferma il programmino: togliere l'ha chiesto la persona
            conf.userContentController.addUserScript(WKUserScript(source: "window.confirm = function () { return true; };",
                                                                  injectionTime: .atDocumentStart, forMainFrameOnly: true))
            w = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: conf)
            w.alpha = 0.01
            w.isUserInteractionEnabled = false
            w.navigationDelegate = self
            web = w
        }
        if w.window == nil,
           let finestra = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            finestra.insertSubview(w, at: 0)
        }
        return w
    }

    private func chiudiAttesa(_ errore: Error?) {
        guard let c = attesa else { return }
        attesa = nil
        if let errore { c.resume(throwing: errore) } else { c.resume() }
    }

    /// Una pagina interrotta da un'altra (rimando, nuova pagina) non è un errore: si aspetta quella dopo.
    nonisolated private static func interrotta(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) || (e.domain == "WebKitErrorDomain" && e.code == 102)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { chiudiAttesa(nil) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let salta = Self.interrotta(error)
        MainActor.assumeIsolated { if !salta { chiudiAttesa(Errore.paginaNonCaricata) } }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let salta = Self.interrotta(error)
        MainActor.assumeIsolated { if !salta { chiudiAttesa(Errore.paginaNonCaricata) } }
    }

    // MARK: Gli script (cercano i tasti per la scritta o per l'etichetta, non per il disegno della pagina)

    /// Gli aiuti comuni: la scritta di un tasto, i tasti di una parte di pagina, il numero di una copia, le parole in più lingue.
    nonisolated private static let jsAiuti = #"""
    var vhE = function (re, e) {
      return [e.innerText || e.value || '', e.getAttribute('aria-label') || '', e.getAttribute('title') || ''].some(function (x) {
        x = (x + '').replace(/\s+/g, ' ').replace(/^[^\p{L}]+/u, '').trim().toLowerCase();
        return x && re.test(x);
      });
    };
    var vhTasti = function (r) {
      return Array.prototype.slice.call((r || document).querySelectorAll('button, a, input[type=submit], input[type=button], [role=button]'))
        .filter(function (e) { return !/\/(sell\/item|release|master|artist|label|user|seller)\//.test(e.href || ''); });
    };
    var vhId = function (a) { var m = (a.href || '').match(/\/sell\/item\/(\d+)/); return m ? m[1] : null; };
    var vhCopie = function (r) {
      var ids = {};
      Array.prototype.slice.call(r.querySelectorAll('a[href*="/sell/item/"]')).forEach(function (x) { var k = vhId(x); if (k) ids[k] = 1; });
      return Object.keys(ids);
    };
    var VH_METTI = /^(add to cart|aggiungi al carrello|añadir al carrito|agregar al carrito|in den warenkorb|ajouter au panier|adicionar ao carrinho|カートに入れる|カートに追加|장바구니에 추가|장바구니 담기|добавить в корзину)/;
    var VH_DENTRO = /^(in cart|in your cart|already in cart|view cart|go to cart|nel carrello|già nel carrello|vedi carrello|vai al carrello|en el carrito|en tu carrito|ver carrito|im warenkorb|zum warenkorb|dans le panier|dans votre panier|voir le panier|no carrinho|ver carrinho)/;
    var VH_TOGLI = /^(remove|delete|rimuovi|elimina|togli|eliminar|quitar|entfernen|löschen|supprimer|retirer|remover|excluir|削除|삭제|удалить)/;
    var VH_VUOTO = /(cart is empty|no items in your cart|carrello è vuoto|carrello vuoto|carrito está vacío|warenkorb ist leer|panier est vide|carrinho está vazio|カートは空|장바구니가 비어|корзина пуста)/;

    """#

    /// «Add to Cart» della copia (non quello di un'altra copia consigliata sulla pagina). Risposte: "premuto", "gia", "manca".
    nonisolated private static func jsAggiungi(_ copia: Int) -> String {
        "(function () {\n" + jsAiuti + "var mio = '\(copia)';\n" + #"""
          var diUnAltra = function (b) {
            for (var r = b.parentElement; r && r !== document.body; r = r.parentElement) {
              var ids = vhCopie(r);
              if (ids.length) return ids.indexOf(mio) < 0;
            }
            return false;
          };
          var tasti = vhTasti();
          var b = tasti.filter(function (e) { return vhE(VH_METTI, e) && !e.disabled && !diUnAltra(e); })[0];
          if (b) { b.click(); return 'premuto'; }
          if (tasti.some(function (e) { return vhE(VH_DENTRO, e) && !diUnAltra(e); })) return 'gia';
          return 'manca';
        })();
        """#
    }

    /// «Remove» sulla riga della copia nel carrello (solo se la riga è sua e di nessun'altra). Risposte: "premuto", "assente", "manca".
    nonisolated private static func jsTogli(_ copia: Int) -> String {
        "(function () {\n" + jsAiuti + "var mio = '\(copia)';\n" + #"""
          var link = Array.prototype.slice.call(document.querySelectorAll('a[href*="/sell/item/"]')).filter(function (a) { return vhId(a) === mio; });
          for (var i = 0; i < link.length; i++) {
            for (var r = link[i].parentElement, n = 0; r && r !== document.body && n < 10; r = r.parentElement, n++) {
              var b = vhTasti(r).filter(function (e) { return vhE(VH_TOGLI, e); });
              if (b.length) {
                if (vhCopie(r).length !== 1) return 'manca';
                b[0].click();
                return 'premuto';
              }
            }
          }
          return link.length ? 'manca' : 'assente';
        })();
        """#
    }

    /// Le copie nel carrello: solo le righe con il loro «Remove» (non i consigli della pagina), come JSON {stato, ids}.
    nonisolated private static let jsCarrello = "(function () {\n" + jsAiuti + #"""
      var visti = {}, ids = [];
      Array.prototype.slice.call(document.querySelectorAll('a[href*="/sell/item/"]')).forEach(function (a) {
        var id = vhId(a);
        if (!id || visti[id]) return;
        for (var r = a.parentElement, n = 0; r && r !== document.body && n < 10; r = r.parentElement, n++) {
          if (vhTasti(r).some(function (e) { return vhE(VH_TOGLI, e); })) {
            if (vhCopie(r).length === 1) { visti[id] = 1; ids.push(id); }
            return;
          }
        }
      });
      if (ids.length) return JSON.stringify({ stato: 'ok', ids: ids });
      var testo = ((document.body && document.body.innerText) || '').toLowerCase();
      if (VH_VUOTO.test(testo)) return JSON.stringify({ stato: 'vuoto', ids: [] });
      return JSON.stringify({ stato: '?', ids: [] });
    })();
    """#

    /// I numeri delle copie («/sell/item/123») presenti sulla pagina, nell'ordine della pagina, come testo JSON.
    nonisolated private static let jsCopie = "(function () {\n" + jsAiuti + #"""
      var visti = {}, ids = [];
      Array.prototype.slice.call(document.querySelectorAll('a[href*="/sell/item/"]')).forEach(function (a) {
        var id = vhId(a);
        if (id && !visti[id]) { visti[id] = 1; ids.push(id); }
      });
      return JSON.stringify(ids);
    })();
    """#
}

// MARK: - Cosa si vede nell'app

/// Sotto «Aggiungi al carrello» della copia: «Aggiungo al carrello Discogs…» / «Anche nel carrello Discogs ✓».
struct StatoCopiaDiscogs: View {
    let copia: Int
    private let programmino = CarrelloDiscogs.shared
    private let carrello = Carrello.shared

    var body: some View {
        if CarrelloDiscogs.acceso && (programmino.inCorso.contains(copia) || carrello.nelCarrelloDiscogs(copia)) {
            Text(programmino.inCorso.contains(copia) ? "Aggiungo al carrello Discogs…" : "Anche nel carrello Discogs ✓")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(programmino.inCorso.contains(copia) ? Theme.muted : Theme.glow)
        }
    }
}

/// Nel Carrello: ACQUISTI e REGISTRO (cosa ha fatto il programmino e quando), e «Accedi a Discogs» quando serve.
struct SezioniCarrelloDiscogs: View {
    let apriWeb: (PaginaWeb) -> Void
    private let programmino = CarrelloDiscogs.shared
    private let carrello = Carrello.shared

    var body: some View {
        if CarrelloDiscogs.acceso {
            VStack(alignment: .leading, spacing: 10) {
                if programmino.stato == .serveAccesso {
                    Button {
                        Suoni.tocco()
                        programmino.accessoFatto()
                        apriWeb(PaginaWeb(url: URL(string: "https://www.discogs.com/login")!))
                    } label: {
                        Text("Accedi a Discogs").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
                if case .lavoro(let testo) = programmino.stato {
                    Text(testo).font(Theme.mono(10, .bold)).tracking(1.2).foregroundStyle(Theme.muted)
                }
                if !carrello.acquisti.isEmpty {
                    titolo("ACQUISTI · \(carrello.acquisti.count)")
                    ForEach(carrello.acquisti, id: \.chiave) { v in
                        HStack {
                            Text(v.nome).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(v.prezzo.map { soldiIT($0, v.valuta) } ?? "—").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.money)
                        }
                        .padding(10)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                if !programmino.registro.isEmpty {
                    titolo("REGISTRO")
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(programmino.registro.prefix(10)) { r in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(r.quando.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(Theme.muted)
                                Text(r.testo).foregroundStyle(r.ok ? Theme.text : Theme.warn)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.system(size: 12))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private func titolo(_ t: String) -> some View {
        Text(t).font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow).padding(.top, 4)
    }
}
