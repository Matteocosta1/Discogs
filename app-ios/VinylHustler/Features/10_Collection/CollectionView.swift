import SwiftUI
import UIKit

/// V93 · COLLECTION — la collezione Discogs dell'utente, come nel mock-up approvato:
///   in alto COLLECTION con la «i», poi Filtri (solo nella Lista) e View (Lista ↔ Pila);
///   tre riquadri Min · Medio · Max (il valore che calcola Discogs);
///   Lista: le copie dalla più recente, con copertina, nome, variazione del prezzo, «anno · formato · cartella» e valore;
///   Pila: i dischi in piedi sulla riga verde, uno alla volta (giù il prossimo, su il precedente), come il Digging;
///   tocco su un disco: la copertina sale al centro con i dati e quattro tasti (Ascolta, For Sale, Condividi, Elimina).
/// Il valore di ogni disco è il prezzo più basso in vendita su Discogs («FROM», come in Cerca), letto in corsia bassa
/// quando la riga si vede. La variazione si calcola da quello che l'app ha salvato nei giorni prima (all'inizio non c'è).

// MARK: - Dati

/// Una copia della collezione (Discogs la chiama «instance»: la stessa stampa può esserci due volte).
struct DiscoColl: Identifiable, Hashable {
    let id: Int                 // instance id
    let releaseID: Int
    let cartellaID: Int
    var cartella: String
    let artista: String
    let titolo: String
    let anno: Int?
    let formato: String
    let etichetta: String
    let genere: String
    let stile: String
    let copertina: URL?
    let miniatura: URL?
    let aggiunto: Date?
    let condizione: String      // «NM», «VG+»… (il campo Media Condition della collezione), vuoto se non c'è

    var nome: String { artista.isEmpty ? titolo : "\(artista) – \(titolo)" }
    var annoTesto: String { anno.map(String.init) ?? "" }
    /// «1979 · 2×LP · Rock»
    var riga: String { [annoTesto, formato, cartella].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// I filtri della collezione, le stesse voci di Discogs (Folder, Artist, Format, Label, Year, Genre, Style, Country,
/// Media Condition). Una scelta per gruppo; ritoccandola si toglie.
struct FiltriColl: Equatable {
    var cartella = "", artista = "", formato = "", etichetta = "", anno = ""
    var genere = "", stile = "", paese = "", condizione = ""

    var attivi: Int {
        [cartella, artista, formato, etichetta, anno, genere, stile, paese, condizione].filter { !$0.isEmpty }.count
    }
}

/// Min · Medio · Max della collezione (da Discogs).
struct ValoreColl: Equatable {
    var minimo: Double
    var medio: Double
    var massimo: Double
}

@MainActor
@Observable
final class CollezioneStore {
    static let shared = CollezioneStore()

    private(set) var dischi: [DiscoColl] = []
    private(set) var valore: ValoreColl?
    private(set) var carico = false
    private(set) var letta = false
    var errore: String?
    var filtri = FiltriColl()
    /// Il paese di ogni stampa (la collezione non lo manda): si legge piano, in sottofondo, e si ricorda.
    private(set) var paesi: [Int: String] = [:]
    /// Il prezzo più basso visto, un punto al giorno per stampa (per la variazione degli ultimi 30 giorni).
    private var storia: [Int: [[Double]]] = [:]
    private var giroPaesi: Task<Void, Never>?
    @ObservationIgnored private var attesaStoria: Task<Void, Never>?
    // V96 · il mercato di oggi (per Min · Medio · Max): i prezzi più bassi in vendita, letti in sottofondo
    private var giroPrezzi: Task<Void, Never>?
    private var idsPrezzi: Set<Int> = []
    private(set) var mercatoLetto = false
    /// V97: il giro dei prezzi va solo mentre Collection è a schermo (fuori lascia libera la corsia bassa a Cerca)
    var aSchermo = false

    private static let chiavePaesi = "collezionePaesi"
    private static let chiaveStoria = "collezioneStoriaPrezzi"

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.chiavePaesi),
           let p = try? JSONDecoder().decode([Int: String].self, from: d) { paesi = p }
        if let d = UserDefaults.standard.data(forKey: Self.chiaveStoria),
           let s = try? JSONDecoder().decode([Int: [[Double]]].self, from: d) { storia = s }
    }

    /// Le copie che passano i filtri, dalla più recente aggiunta.
    var lista: [DiscoColl] { filtri.attivi == 0 ? dischi : dischi.filter { passa($0, filtri) } }

    func passa(_ d: DiscoColl, _ f: FiltriColl) -> Bool {
        func ok(_ scelto: String, _ valore: String) -> Bool { scelto.isEmpty || scelto == valore }
        return ok(f.cartella, d.cartella) && ok(f.artista, d.artista) && ok(f.formato, d.formato)
            && ok(f.etichetta, d.etichetta) && ok(f.anno, d.annoTesto) && ok(f.genere, d.genere)
            && ok(f.stile, d.stile) && ok(f.paese, paesi[d.releaseID] ?? "") && ok(f.condizione, d.condizione)
    }

    /// Quanti passerebbero con questi filtri (per «Mostra N dischi»).
    func quanti(_ f: FiltriColl) -> Int { dischi.filter { passa($0, f) }.count }

    /// Legge la collezione, le cartelle, il valore e il campo «Media Condition» (6 richieste per 500 dischi circa).
    func carica(_ seller: Seller) async {
        guard !carico, !seller.username.isEmpty else { return }
        carico = true
        errore = nil
        defer { carico = false }
        let c = seller.client, u = seller.username
        do {
            async let voci = c.collezione(u)
            async let cartelle = c.cartelle(u)
            async let campi = c.campiCollezione(u)
            async let v = c.valoreCollezione(u)
            let nomi = Dictionary((try await cartelle).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let campoCondizione = (try? await campi)?.first { $0.name == "Media Condition" }?.id
            let lette = try await voci
            guard seller.username == u else { return }         // V110: intanto è cambiato l'account: questi dischi non sono suoi
            dischi = lette.map { Self.disco($0, cartelle: nomi, campoCondizione: campoCondizione) }
            if let v = try? await v, seller.username == u {
                valore = ValoreColl(minimo: Self.soldi(v.minimum), medio: Self.soldi(v.median), massimo: Self.soldi(v.maximum))
            }
            letta = true
            leggiPaesi(c)
            leggiPrezzi(c, valuta: seller.currency)
        } catch {
            errore = "Non riesco a leggere la collezione: \(error.localizedDescription)"
        }
    }

    private static let formatoData: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// V108: serve anche alla Page (i dischi di un altro utente e le wantlist).
    static func disco(_ x: CollectionItem, cartelle: [Int: String], campoCondizione: Int?) -> DiscoColl {
        let b = x.basicInformation
        let artista = ArtistaTrovato.pulito(b.artists?.map(\.name).joined(separator: ", ") ?? "")
        let condizione = campoCondizione.flatMap { id in x.notes?.first { $0.fieldId == id }?.value }
            .map { ListingRow.short($0) } ?? ""
        let cartella = x.folderId ?? 0
        return DiscoColl(id: x.instanceId, releaseID: x.id, cartellaID: cartella,
                         cartella: cartelle[cartella] ?? (cartella == 1 ? "Uncategorized" : ""),
                         artista: artista, titolo: b.title,
                         anno: (b.year ?? 0) > 0 ? b.year : nil,
                         formato: Self.formato(b.formats?.first),
                         etichetta: ArtistaTrovato.pulito(b.labels?.first?.name ?? ""),
                         genere: b.genres?.first ?? "", stile: b.styles?.first ?? "",
                         copertina: b.coverImage.flatMap(URL.init(string:)),
                         miniatura: b.thumb.flatMap(URL.init(string:)),
                         aggiunto: x.dateAdded.flatMap { formatoData.date(from: $0) },
                         condizione: condizione)
    }

    /// «Vinyl, LP» → «LP»; due dischi → «2×LP»; CD e cassette col loro nome.
    static func formato(_ f: ReleaseFormat?) -> String {
        guard let f else { return "" }
        let nome = f.name ?? ""
        var base = nome
        if nome == "Vinyl" {
            base = ["LP", "EP", "12\"", "10\"", "7\""].first { (f.descriptions ?? []).contains($0) } ?? "Vinyl"
        } else if nome == "Cassette" {
            base = "Cassetta"
        }
        let n = Int(f.qty ?? "") ?? 1
        return n > 1 ? "\(n)×\(base)" : base
    }

    /// "€1,234.56" → 1234.56
    static func soldi(_ s: String) -> Double {
        let pulito = s.filter { $0.isNumber || $0 == "." || $0 == "," }
        return Double(pulito.replacingOccurrences(of: ",", with: "")) ?? 0
    }

    /// I paesi mancanti, uno alla volta in corsia bassa (passano dopo tutto il resto). Si ricordano: la volta dopo non si rileggono.
    private func leggiPaesi(_ client: DiscogsClient) {
        giroPaesi?.cancel()
        let mancano = Array(Set(dischi.map(\.releaseID)).filter { paesi[$0] == nil })
        guard !mancano.isEmpty else { return }
        giroPaesi = Task { @MainActor in
            var nuovi = 0
            for id in mancano {
                // V110: come i prezzi, solo con Collection a schermo (fuori lascia libera la corsia bassa a Cerca e Inventario)
                // V112: e dopo i prezzi: si dividevano la stessa corsia, e il Medio ci metteva il doppio ad arrivare
                while (!aSchermo || giroPrezzi != nil) && !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
                if Task.isCancelled { break }
                do { paesi[id] = try await client.paese(id) ?? "" } catch { continue }
                nuovi += 1
                if nuovi % 10 == 0 { salvaPaesi() }
            }
            salvaPaesi()
        }
    }

    /// V96 · Il prezzo più basso in vendita oggi di ogni stampa, uno alla volta in corsia bassa (dopo tutto il resto).
    /// Quelli già letti in questa apertura dell'app non si rileggono.
    private func leggiPrezzi(_ client: DiscogsClient, valuta: String) {
        let ids = Set(dischi.map(\.releaseID))
        if ids == idsPrezzi && (mercatoLetto || giroPrezzi != nil) { return }
        giroPrezzi?.cancel()
        idsPrezzi = ids
        mercatoLetto = false
        giroPrezzi = Task { @MainActor in
            for id in ids {
                while !aSchermo && !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
                if Task.isCancelled { return }
                await PrezziCerca.shared.carica(id, client: client, valuta: valuta)
            }
            mercatoLetto = true
            giroPrezzi = nil
        }
    }

    /// V96 · Il mercato di oggi: la somma dei prezzi più bassi in vendita adesso, uno per ogni copia della collezione
    /// (le stampe che oggi nessuno vende non contano). Pronto quando tutti i prezzi sono stati letti.
    var mercato: Double? {
        guard mercatoLetto else { return nil }
        let t = dischi.compactMap { PrezziCerca.shared.prezzo($0.releaseID)?.da }.reduce(0, +)
        return t > 0 ? t : nil
    }

    /// Quanti paesi sono già noti (per «PAESE · 120 DI 300» mentre si leggono).
    var paesiNoti: Int { Set(dischi.map(\.releaseID)).filter { paesi[$0] != nil }.count }
    var stampe: Int { Set(dischi.map(\.releaseID)).count }

    private func salvaPaesi() {
        let tutti = paesi, chiave = Self.chiavePaesi
        Task.detached(priority: .utility) {
            if let d = try? JSONEncoder().encode(tutti) { UserDefaults.standard.set(d, forKey: chiave) }
        }
    }

    /// V110 · Un altro account Discogs (o nessuno): via i dischi e il valore di quello di prima.
    func svuota() {
        giroPaesi?.cancel(); giroPaesi = nil
        giroPrezzi?.cancel(); giroPrezzi = nil
        dischi = []
        valore = nil
        letta = false
        errore = nil
        filtri = FiltriColl()
        idsPrezzi = []
        mercatoLetto = false
    }

    /// V110 · Cambiata la valuta in Settings: i prezzi si rileggono, e la variazione riparte (euro e dollari non si confrontano).
    func valutaCambiata() {
        giroPrezzi?.cancel(); giroPrezzi = nil
        idsPrezzi = []
        mercatoLetto = false
        storia = [:]
        salvaStoria()
    }

    /// Il prezzo letto oggi: un punto al giorno (si tengono gli ultimi 45).
    func segnaPrezzo(_ releaseID: Int, _ v: Double) {
        let oggi = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        var punti = storia[releaseID] ?? []
        if let ultimo = punti.last, ultimo.first == oggi {
            if ultimo.last == v { return }                     // V110: lo stesso prezzo di prima: niente da scrivere
            punti[punti.count - 1] = [oggi, v]
        } else {
            punti.append([oggi, v])
        }
        storia[releaseID] = Array(punti.suffix(45))
        salvaStoria()
    }

    /// V110 · Si salva una volta sola quando i prezzi smettono di arrivare per 2 secondi, e fuori dal filo principale: prima
    /// tutta la storia (45 punti per ogni disco) si riscriveva a ogni prezzo, e la lista scattava mentre scorreva.
    private func salvaStoria() {
        attesaStoria?.cancel()
        let chiave = Self.chiaveStoria
        attesaStoria = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            let tutta = storia
            Task.detached(priority: .utility) {
                if let d = try? JSONEncoder().encode(tutta) { UserDefaults.standard.set(d, forKey: chiave) }
            }
        }
    }

    /// La variazione rispetto al punto più vecchio degli ultimi 30 giorni (almeno di ieri); nil se non c'è ancora.
    func variazione(_ releaseID: Int, ora: Double?) -> (percento: Double, giorni: Int)? {
        guard let ora, let punti = storia[releaseID] else { return nil }
        let adesso = Date().timeIntervalSince1970
        guard let primo = punti.first(where: { adesso - $0[0] <= 30 * 86400 }), primo.count == 2, primo[1] > 0 else { return nil }
        let giorni = Int((adesso - primo[0]) / 86400)
        guard giorni >= 1 else { return nil }
        return ((ora - primo[1]) / primo[1] * 100, min(30, giorni))
    }

    /// V95 · «Add to Collection» dalla ricerca: una copia in Uncategorized, poi la collezione si rilegge.
    func aggiungi(_ releaseID: Int, seller: Seller) async -> Bool {
        do {
            _ = try await seller.client.aggiungiAllaCollezione(seller.username, releaseID: releaseID)
            await carica(seller)
            return true
        } catch {
            return false
        }
    }

    /// V95 · I tuoi dischi (già filtrati) che contengono il testo nell'artista, nel titolo o nell'etichetta.
    func trova(_ testo: String) -> [DiscoColl] {
        let t = testo.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return lista }
        return lista.filter { d in
            [d.artista, d.titolo, d.etichetta].contains { $0.localizedCaseInsensitiveContains(t) }
        }
    }

    /// Toglie la copia dalla collezione su Discogs; poi il valore si rilegge.
    func togli(_ d: DiscoColl, seller: Seller) async -> Bool {
        do {
            try await seller.client.togliDallaCollezione(seller.username, cartella: d.cartellaID, release: d.releaseID, istanza: d.id)
            dischi.removeAll { $0.id == d.id }
            if let v = try? await seller.client.valoreCollezione(seller.username) {
                valore = ValoreColl(minimo: Self.soldi(v.minimum), medio: Self.soldi(v.median), massimo: Self.soldi(v.maximum))
            }
            return true
        } catch {
            errore = "Non tolto: \(error.localizedDescription)"
            return false
        }
    }
}

// MARK: - La sezione

struct CollectionView: View {
    @Environment(Seller.self) private var seller
    @Environment(\.sezioneVisibile) private var visibile
    @State private var info: InfoTopic?
    @AppStorage("collezioneVista") private var vistaPila = false
    @State private var giroPagina = 0                    // V97: uscendo dalla sezione la lista riparte dall'inizio
    @State private var filtriDa: PuntoFiltri?
    @State private var alzato: Alzato?
    @State private var ascolta: BersaglioAscolto?
    @State private var copie: DiscoColl?
    @State private var condividi: DiscoColl?
    @State private var mandaInChat: DiscoColl?
    @State private var avviso: String?
    @State private var stampaT: Date?
    // V95 · la ricerca: i tuoi dischi sopra, il catalogo Discogs sotto (solo «Add to Collection»)
    @State private var testo = ""
    @State private var catalogo: [SearchResult] = []
    @State private var cercoCatalogo = false
    @State private var aggiungo: Set<Int> = []
    // V104 · lo scaffale 3D (al posto della Pila) e la sua pagina del disco in orizzontale
    @State private var scaffale = ScaffaleScena()
    @State private var paginaLarga: DiscoColl?
    // V112 · lo scaffale è uno solo e resta sempre lo stesso: in verticale sta nel suo posto nella pagina, girando si allarga
    @State private var postoScaffale = CGRect.zero
    @State private var scaffaleAperto = false
    @Environment(\.verticalSizeClass) private var altezza
    private let store = CollezioneStore.shared
    private let prezzi = PrezziCerca.shared

    /// Il disco salito al centro e da dove è partito (la sua copertina, sullo schermo).
    struct Alzato: Identifiable {
        let id = UUID()
        let disco: DiscoColl
        let da: CGRect
        let fila: FilaDisco?                            // V113: dallo sfoglio (`nil` da una riga della Lista)
    }

    var body: some View {
        ZStack {
            NavigationStack {
                pagina
                    .sfondoHUD()
                    .senzaTitolo("Collection")
                    .titoloSezione("Collection") { info = .collection }
                    .sheet(item: $info) { InfoSheet(topic: $0) }
                    // V95: la ricerca in alto come in Inventario e Bozze
                    .searchable(text: $testo, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artista, titolo, etichetta")
                    .task(id: testo) { await cercaNelCatalogo() }
            }
            if let a = alzato {
                let d = a.disco
                DiscoFuori(copertina: d.copertina ?? d.miniatura, titolo: d.titolo, artista: d.artista, etichetta: d.etichetta,
                           prezzo: valore(d).map { soldiIT($0, seller.currency) } ?? "…", variazione: variazione(d),
                           disco: [("Etichetta", d.etichetta), ("Uscita", d.annoTesto), ("Formato", d.formato), ("Genere", d.genere), ("Cartella", d.cartella)],
                           stampa: [("Etichetta", d.etichetta), ("Paese", store.paesi[d.releaseID] ?? ""), ("Uscita", d.annoTesto), ("Formato", d.formato), ("Stile", d.stile), ("Condizione", d.condizione)],
                           tasti: [TastoFuori(nome: "Ascolta") { punto in
                                       apriFinestraAscolto(BersaglioAscolto(releaseID: d.releaseID, titolo: d.nome, origine: punto), in: $ascolta)
                                   },
                                   TastoFuori(nome: "For Sale") { _ in Suoni.tocco(); copie = d },
                                   TastoFuori(nome: "Condividi") { _ in Suoni.tocco(); condividi = d }],
                           elimina: { await elimina(d) },
                           da: a.da,
                           fila: a.fila,
                           chiudi: { alzato = nil; scaffale.esce(nil) })
                    .id(a.id)
                    .zIndex(2)
            }
            if scaffaleAperto { scaffaleUnico }
            if largo {
                // V104 · telefono girato: lo scaffale prende tutto lo schermo (solo lui; il resto dell'app resta in verticale)
                Color.black.ignoresSafeArea().zIndex(4)
                if let d = paginaLarga {
                    PaginaDiscoLarga(disco: d, paese: store.paesi[d.releaseID] ?? "", valore: valore(d), valuta: seller.currency, variazione: variazione(d),
                                     ascolta: { inVerticale { apriFinestraAscolto(BersaglioAscolto(releaseID: d.releaseID, titolo: d.nome, origine: CGPoint(x: 195, y: 420)), in: $ascolta) } },
                                     forSale: { inVerticale { copie = d } },
                                     condividi: { inVerticale { condividi = d } },
                                     elimina: { await elimina(d) },
                                     chiudi: { paginaLarga = nil })
                        .id(d.id)
                        .zIndex(6)
                }
            }
            if let avviso {
                Text(avviso).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().stroke(Theme.glow.opacity(0.35), lineWidth: 1))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .finestraAscolto($ascolta, seller: seller)
        .sheet(item: $copie) { d in CopieView(releaseID: d.releaseID, quante: prezzi.prezzo(d.releaseID)?.inVendita, nome: d.nome) }
        .sheet(item: $condividi) { d in
            FoglioCondividi(disco: d) { mandaInChat = d }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $mandaInChat) { d in ScegliChat(disco: d) { nome in mostra("Mandato in Chat a \(nome)") } }
        .fullScreenCover(item: $filtriDa) { p in
            FinestraFiltriColl(filtri: Binding(get: { store.filtri }, set: { store.filtri = $0 }), origine: p.punto) {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { filtriDa = nil }
                stampaLista()
            }
            .presentationBackground(.clear)
        }
        .onChange(of: scaffaleASchermo, initial: true) { _, si in if si { scaffaleAperto = true } }
        .onChange(of: puoGirare, initial: true) { _, si in Orientamento.shared.libera(si) }
        .onChange(of: largo) { _, si in if !si { paginaLarga = nil } }
        .persistentSystemOverlays(largo ? .hidden : .automatic)     // V112: girato, la barretta di iOS copriva anno e prezzo
        // V106 · V.I.N.Y.L.: quanto vale, cerca nella collezione, indietro (rimette a posto il disco salito al centro)
        .vinyl(7, quando: "\(store.valore != nil)|\(store.letta)|\(store.mercato != nil)", fai: perVinyl)
        .task(id: visibile) {
            store.aSchermo = visibile
            // V96: uscendo dalla sezione il disco aperto si chiude (al ritorno la pagina riparte pulita)
            // V97: e riparte dalla prima pagina: niente ricerca, lista dall'inizio
            guard visibile else {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { alzato = nil; testo = ""; giroPagina += 1 }
                scaffale.esce(nil)
                return
            }
            if store.letta { stampaLista() }
            await store.carica(seller)
            if stampaT == nil { stampaLista() }
        }
    }

    // MARK: Lo scaffale

    /// V112 · Un riquadro solo, come nel Digging: prima ce n'erano due (uno in verticale, uno in orizzontale) che si passavano
    /// la scena 3D, e dopo un giro del telefono uno dei due restava nero. Adesso non si distrugge e non si rifà mai: segue il
    /// suo posto nella pagina, girando prende tutto lo schermo, e con la Lista o la ricerca davanti si nasconde soltanto.
    private var scaffaleUnico: some View {
        GeometryReader { g in
            let tutto = g.frame(in: .global)
            let r = largo ? tutto : postoScaffale
            ScaffaleColl(dischi: store.lista, valore: valore, largo: largo, valuta: seller.currency,
                         scegli: { d, da in if largo { paginaLarga = d } else { alza(d, da) } }, scena: scaffale)
                .frame(width: max(0, r.width), height: max(0, r.height))
                .offset(x: r.minX - tutto.minX, y: r.minY - tutto.minY)
        }
        .ignoresSafeArea(edges: largo ? .bottom : [])
        .opacity(scaffaleASchermo ? 1 : 0)
        .allowsHitTesting(scaffaleASchermo)
        .accessibilityHidden(!scaffaleASchermo)
        .zIndex(largo ? 5 : 1)
    }

    /// Lo scaffale si vede (la pagina è su View e non si sta cercando).
    private var scaffaleASchermo: Bool { vistaPila && store.letta && !store.lista.isEmpty && (largo || !cercando) }

    // MARK: Pagina

    private var pagina: some View {
        VStack(spacing: 0) {
            tasti
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 10)
            riquadri
                .padding(.horizontal, 16).padding(.bottom, 12)
            if cercando {
                risultati.id(giroPagina)
            } else if let e = store.errore, store.dischi.isEmpty {
                Text(e).font(.system(size: 14)).foregroundStyle(Theme.warn).padding(16)
                Spacer()
            } else if !store.letta {
                Spacer()
                ProgressView("Leggo la collezione…").tint(Theme.accent)
                Spacer()
            } else if store.lista.isEmpty {
                Text(store.dischi.isEmpty ? "La tua collezione su Discogs è vuota." : "Nessun disco con questi filtri.")
                    .font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                Spacer()
            } else if vistaPila {
                // V104: lo scaffale 3D al posto della Pila; V112: qui c'è solo il suo posto (vedi `scaffaleUnico`)
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { postoScaffale = $0 }
                    .padding(.horizontal, 16)
            } else {
                lista.id(giroPagina)
            }
        }
    }

    /// Filtri (solo nella Lista: la Pila usa i dischi già filtrati) e View (Lista ↔ Pila).
    private var tasti: some View {
        HStack(spacing: 8) {
            if !vistaPila || vuota {
                GeometryReader { g in
                    Button {
                        let f = g.frame(in: .global)
                        Suoni.tocco()
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { filtriDa = PuntoFiltri(punto: CGPoint(x: f.midX, y: f.midY)) }
                    } label: {
                        Text(etichettaFiltri)                                        // V97: solo la scritta (le icone si confondevano)
                    }
                    .buttonStyle(TastoNavStyle(attivo: store.filtri.attivi > 0))
                    .disabled(vuota)                                   // V95: con la collezione vuota il tasto è spento
                }
                .frame(width: larghezzaFiltri, height: 34)
            }
            Button {
                Suoni.tocco()
                vistaPila.toggle()
                stampaLista()
            } label: {
                Text("View")                                              // V97: solo la scritta
            }
            .buttonStyle(TastoNavStyle(attivo: false))
            .fixedSize()
            .accessibilityLabel(vistaPila ? "Lista" : "Pila")
            .disabled(vuota)
            Spacer()
        }
        .frame(height: 34)
    }

    private var etichettaFiltri: String {
        store.filtri.attivi > 0 ? "Filtri · \(store.lista.count) di \(store.dischi.count)" : "Filtri"
    }

    private var larghezzaFiltri: CGFloat {
        let t = etichettaFiltri as NSString
        let w = t.size(withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .semibold)]).width
        return ceil(w) + 26
    }

    /// V95: la collezione su Discogs non ha dischi (letta senza errori): Filtri e View spenti, con la scritta.
    private var vuota: Bool { store.letta && store.dischi.isEmpty }

    /// V106 · V.I.N.Y.L. «quanto vale la mia collezione» (i numeri di Min · Medio · Max), «cerca X nella collezione»,
    /// «indietro».
    private func perVinyl(_ r: Vinyl.Richiesta) -> Bool {
        switch r.cosa {
        case .cercaCollezione:
            testo = r.testo
            return true
        case .valore:
            guard store.valore != nil else {
                guard store.letta, !store.carico else { return false }
                Vinyl.shared.rispondi("Non riesco a leggere il valore della collezione.")
                return true
            }
            let tre = valoriRiquadri.compactMap { $0 }.map { soldiIT($0, seller.currency) }
            if tre.count == 3 {
                Vinyl.shared.rispondi("La tua collezione vale \(tre[1]): da \(tre[0]) a \(tre[2]).")
            } else if tre.count == 2 {
                Vinyl.shared.rispondi("La tua collezione vale da \(tre[0]) a \(tre[1]).")
            } else {
                Vinyl.shared.rispondi("Non riesco a leggere il valore della collezione.")
            }
            return true
        case .indietro:
            guard alzato != nil else { return false }
            alzato = nil
            scaffale.esce(nil)
            Vinyl.shared.rispondi("Fatto.")
            return true
        default:
            return false
        }
    }

    /// Min · Medio · Max: tre riquadri separati, i numeri tutti della stessa grandezza.
    /// V96: realistici, «venduto + mercato di oggi»: il mediano venduto (Discogs), il mercato di oggi (la somma dei prezzi
    /// più bassi in vendita adesso) e il massimo venduto (Discogs), in ordine dal più basso al più alto. Il minimo venduto
    /// di Discogs (copie vecchie o rovinate) non si usa più. Finché il mercato si legge, al centro «…».
    private var valoriRiquadri: [Double?] {
        let v = store.valore, m = store.mercato
        switch (v, m) {
        case let (v?, m?): return [v.medio, m, v.massimo].sorted().map { Optional($0) }
        case let (v?, nil): return [v.medio, nil, v.massimo]
        case let (nil, m?): return [nil, m, nil]
        default: return [nil, nil, nil]
        }
    }

    private var riquadri: some View {
        GeometryReader { g in
            let attesa = store.valore != nil && store.mercato == nil && !store.mercatoLetto
            let testi = valoriRiquadri.enumerated().map { i, x in x.map { soldiIT($0, seller.currency) } ?? (i == 1 && attesa ? "…" : "—") }
            let spazio = (g.size.width - 16) / 3 - 12
            let piu = testi.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .bold)]).width }.max() ?? 1
            let corpo = max(12, min(18, 18 * spazio / max(1, piu)))
            let nomi = ["Min", "Medio", "Max"]
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    VStack(spacing: 3) {
                        Text(testi[i]).font(.system(size: corpo, weight: .bold)).foregroundStyle(Theme.glow)
                            .lineLimit(1).monospacedDigit()
                        Text(nomi[i]).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .frame(height: 62)
    }

    private var lista: some View {
        ScrollView {
            // V98: ogni disco nel suo riquadro (come Bozze), 12 punti tra uno e l'altro
            LazyVStack(spacing: 12) {
                ForEach(Array(store.lista.enumerated()), id: \.element.id) { i, d in
                    RigaColl(disco: d, valore: valore(d), variazione: variazione(d)?.percento,
                             prezzo: prezzi.prezzo(d.releaseID), info: InfoDischi.shared.info(di: d.releaseID),
                             nascosta: alzato?.disco.id == d.id, prima: i == 0) { cover in alza(d, cover) }
                        .task(id: "\(d.releaseID)|\(seller.currency)") {
                            await prezzi.carica(d.releaseID, client: seller.client, valuta: seller.currency)
                            if let v = prezzi.prezzo(d.releaseID)?.da { store.segnaPrezzo(d.releaseID, v) }
                            await InfoDischi.shared.carica(d.releaseID, client: seller.client)
                        }
                        .stampa(stampaT, ritardo: 0.1 + Double(min(i, 10)) * 0.09, durata: 0.45)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            Text("Dati di Discogs. This application uses Discogs’ API but is not affiliated with, sponsored or endorsed by Discogs.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .refreshable { await Task { await store.carica(seller) }.value }
    }

    // MARK: Ricerca (V95)

    private var cercando: Bool { testo.trimmingCharacters(in: .whitespaces).count >= 2 }

    /// Sopra i tuoi dischi che corrispondono (tocco: sale al centro, come nella Lista), sotto il catalogo Discogs
    /// con il solo «Add to Collection» (niente Sell a Copy, Wantlist o For Sale: quelli stanno in Cerca).
    private var risultati: some View {
        let miei = store.trova(testo)
        let nellaCollezione = Set(store.dischi.map(\.releaseID))
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("LA TUA COLLEZIONE · \(miei.count)").font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
                if miei.isEmpty {
                    Text("Nessun tuo disco con questo nome.").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(miei.enumerated()), id: \.element.id) { i, d in
                            RigaColl(disco: d, valore: valore(d), variazione: variazione(d)?.percento,
                                     prezzo: prezzi.prezzo(d.releaseID), info: InfoDischi.shared.info(di: d.releaseID),
                                     nascosta: alzato?.disco.id == d.id, prima: i == 0) { cover in alza(d, cover) }
                                .task(id: "\(d.releaseID)|\(seller.currency)") {
                                    await prezzi.carica(d.releaseID, client: seller.client, valuta: seller.currency)
                                    await InfoDischi.shared.carica(d.releaseID, client: seller.client)
                                }
                        }
                    }
                }
                Text("CATALOGO DISCOGS").font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
                    .padding(.top, 10)
                if cercoCatalogo && catalogo.isEmpty {
                    ProgressView().tint(Theme.accent).frame(maxWidth: .infinity).padding(.vertical, 14)
                } else if catalogo.isEmpty {
                    Text("Nessun disco nel catalogo.").font(.system(size: 14)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(catalogo.enumerated()), id: \.element.id) { i, r in
                            RigaCatalogoColl(risultato: r, prezzo: prezzi.prezzo(r.id), prima: i == 0, nella: nellaCollezione.contains(r.id),
                                             lavoro: aggiungo.contains(r.id)) { Task { await aggiungi(r) } }
                                .task(id: seller.currency) { await prezzi.carica(r.id, client: seller.client, valuta: seller.currency) }
                        }
                    }
                }
                Text("Dati di Discogs. This application uses Discogs’ API but is not affiliated with, sponsored or endorsed by Discogs.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Il catalogo si cerca mezzo secondo dopo l'ultima lettera (una richiesta a Discogs per ricerca).
    private func cercaNelCatalogo() async {
        let t = testo.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { catalogo = []; cercoCatalogo = false; return }
        cercoCatalogo = true
        defer { cercoCatalogo = false }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        let pagina = try? await seller.client.cercaCatalogo(["q": t])
        guard !Task.isCancelled else { return }
        catalogo = Array((pagina?.results ?? []).prefix(30))
    }

    private func aggiungi(_ r: SearchResult) async {
        aggiungo.insert(r.id)
        defer { aggiungo.remove(r.id) }
        if await store.aggiungi(r.id, seller: seller) {
            Suoni.fatto(); UINotificationFeedbackGenerator().notificationOccurred(.success)
            mostra("Aggiunto alla Collection: \(r.title)")
        } else {
            Suoni.nego()
            mostra("Non aggiunto: riprova")
        }
    }

    // MARK: Azioni

    /// V104 · il telefono può girare solo con lo scaffale a schermo e niente sopra.
    private var puoGirare: Bool {
        visibile && vistaPila && !cercando && !store.lista.isEmpty && alzato == nil && ascolta == nil && copie == nil
            && condividi == nil && mandaInChat == nil && filtriDa == nil && info == nil
    }
    /// Telefono girato con lo scaffale a schermo.
    private var largo: Bool { altezza == .compact && Orientamento.shared.eLibero(per: "collection") && vistaPila && !store.lista.isEmpty }

    /// Dalla pagina del disco in orizzontale: prima l'app torna dritta, poi si apre la sezione.
    private func inVerticale(_ poi: @escaping () -> Void) {
        paginaLarga = nil
        Orientamento.shared.libera(false)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            poi()
        }
    }

    private func valore(_ d: DiscoColl) -> Double? { prezzi.prezzo(d.releaseID)?.da }
    private func variazione(_ d: DiscoColl) -> (percento: Double, giorni: Int)? { store.variazione(d.releaseID, ora: valore(d)) }

    private func alza(_ d: DiscoColl, _ da: CGRect) {
        guard alzato == nil else { return }
        Suoni.tocco()
        alzato = Alzato(disco: d, da: da, fila: scaffaleASchermo ? FilaDisco(scaffale, d.id) : nil)
        scaffale.esce(d.id)                                  // V107: il disco lascia il suo posto nella fila, quelli accanto si scostano
    }

    private func elimina(_ d: DiscoColl) async {
        if await store.togli(d, seller: seller) {
            mostra("Tolto dalla Collezione: \(d.nome)")
        } else {
            mostra(store.errore ?? "Non tolto")
        }
    }

    private func mostra(_ testo: String) {
        withAnimation(.snappy) { avviso = testo }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation(.snappy) { if avviso == testo { avviso = nil } }
        }
    }

    /// Come Bozze e Cerca: all'apertura la lista si stampa, col suono del caricamento che finisce con l'ultima riga.
    private func stampaLista() {
        let righe = min(store.lista.count, 11)
        guard righe > 0 else { return }
        stampaT = Date()
        Suoni.stampa(0.1 + Double(righe - 1) * 0.09 + 0.45)
    }
}

// MARK: - Tasti in alto (Filtri, View)

/// Il tasto col bordo verde di Filtri e View (come nel mock-up): pieno di verde solo mentre lo premi;
/// con un filtro attivo il fondo è verde scuro e la scritta verde soldi (come Filtri di Cerca).
struct TastoNavStyle: ButtonStyle {
    let attivo: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let premuto = configuration.isPressed
        return configuration.label
            .labelStyle(EtichettaNav())
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(premuto ? Color.black : (attivo ? Theme.money : Theme.accent))
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
            .background(premuto ? Theme.accent : (attivo ? Theme.military : Color.clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(attivo && !premuto ? Color.clear : Theme.accent, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .saturation(isEnabled ? 1 : 0)                             // V95: spento = grigio
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: premuto)
    }
}

private struct EtichettaNav: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 15, weight: .semibold))
            configuration.title
        }
    }
}

// MARK: - Una riga della Lista

/// V98 · Come i risultati di Cerca: titolo, anno · formato · etichetta, «da X € · N in vendita», Have · Want;
/// a destra il valore e sotto la percentuale. Ogni disco nel suo riquadro, come Bozze.
struct RigaColl: View {
    let disco: DiscoColl
    let valore: Double?
    let variazione: Double?
    var prezzo: PrezzoCerca? = nil
    var info: InfoDischi.Info? = nil
    var nascosta = false
    var prima = false
    /// Tocco: la copertina sale al centro (da dove si trova sullo schermo).
    let tocca: (CGRect) -> Void

    private var meta: String { [disco.annoTesto, disco.formato, disco.etichetta].filter { !$0.isEmpty }.joined(separator: " · ") }

    var body: some View {
        HStack(spacing: 12) {
            ImmagineRete(url: disco.miniatura ?? disco.copertina) { Theme.panelHigh }
                .copertina(56)
                .opacity(nascosta ? 0 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(disco.nome).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(meta).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                RigheMercato(prezzo: prezzo, have: info?.have, want: info?.want)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                Text(valore.map { soldiIT($0, prezzo?.valuta ?? "EUR") } ?? "…")
                    .font(.system(size: 15, weight: .bold)).monospacedDigit()
                    .foregroundStyle(valore == nil ? Theme.muted : Theme.text)
                    .lineLimit(1).fixedSize()
                if let variazione { PastigliaVariazione(percento: variazione) }
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture {
                        let f = g.frame(in: .global)
                        tocca(CGRect(x: f.minX + 10, y: f.midY - 28, width: 56, height: 56))
                    }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// V95 · Un disco del catalogo Discogs nella ricerca di Collection: solo «Add to Collection» (o «In Collection ✓»).
/// V96: il tondo + come in Cerca, con accanto il prezzo più basso in vendita (lo stesso valore dei dischi della collezione).
struct RigaCatalogoColl: View {
    let risultato: SearchResult
    let prezzo: PrezzoCerca?
    let prima: Bool
    let nella: Bool
    let lavoro: Bool
    let aggiungi: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ImmagineRete(url: URL(string: risultato.thumb ?? risultato.coverImage ?? "")) { Theme.panelHigh }
                .copertina(56)
            VStack(alignment: .leading, spacing: 4) {
                Text(risultato.title.replacingOccurrences(of: " - ", with: " – "))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(riga).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                // V97: se nessuno lo vende si scrive sotto (accanto al + non c'è spazio)
                if prezzo != nil && prezzo?.da == nil {
                    Text("Nessuno in vendita").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if nella {
                    Text("In Collection ✓").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.money).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if prezzo?.da != nil || prezzo == nil {
                Text(testoPrezzo).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    .lineLimit(1).fixedSize().monospacedDigit()
            }
            Button { Suoni.tocco(); aggiungi() } label: {
                if lavoro { ProgressView().controlSize(.small).tint(Theme.accent).frame(width: 30, height: 30) }
                else { TondoBordo(simbolo: nella ? "checkmark" : "plus", acceso: nella) }   // V98
            }
            .buttonStyle(.plain)
            .disabled(lavoro || nella)
            .accessibilityLabel(nella ? "In Collection" : "Add to Collection")
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))   // V98: un riquadro per disco
    }

    /// «90,00 €» (il prezzo più basso in vendita oggi), «…» mentre si legge (se nessuno lo vende lo dice la riga sotto).
    private var testoPrezzo: String {
        guard let p = prezzo else { return "…" }
        return p.da.map { soldiIT($0, p.valuta) } ?? "—"
    }

    /// «1979 · Vinyl, LP · Harvest»
    private var riga: String {
        [risultato.year ?? "", (risultato.format ?? []).prefix(2).joined(separator: ", "), risultato.label?.first ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// «+2,4%» verde (o «−1,3%» rosso) sulla pastiglia.
struct PastigliaVariazione: View {
    let percento: Double
    var giorni: Int? = nil
    var body: some View {
        let su = percento >= 0
        let numero = String(format: "%.1f", abs(percento)).replacingOccurrences(of: ".", with: ",")
        Text((su ? "+" : "−") + numero + "%" + (giorni.map { " · \($0) G" } ?? ""))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(su ? Theme.money : Theme.warn)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(su ? Theme.military : Theme.warnSoft, in: Capsule())
            .lineLimit(1).fixedSize()
    }
}

// MARK: - La Pila

/// I dischi in piedi sulla riga verde, uno dietro l'altro; trascinando in giù quello davanti cade in avanti e arriva
/// il prossimo (uno alla volta, come il Digging); in su si torna indietro. Tocco sul disco davanti: sale al centro.
struct PilaColl: View {
    let dischi: [DiscoColl]
    let valore: (DiscoColl) -> Double?
    let alza: (DiscoColl, CGRect) -> Void
    @State private var pos: Double = 0
    @State private var bersaglio = 0
    @State private var trascina: (p0: Int, inizio: Date)?

    var body: some View {
        GeometryReader { g in
            let W = g.size.width
            let disp = g.size.height - 58
            let H = max(60, min(W * 0.8, disp / 1.3, 330))
            let stH = (H * 1.24).rounded()
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                GeometryReader { s in
                    ScenaPila(dischi: dischi, pos: pos, H: H, W: W, stH: stH)
                        .contentShape(Rectangle())
                        .gesture(gesto(H: H, W: W, stH: stH, area: s.frame(in: .global)))
                }
                .frame(height: stH)
                lente(stH: stH)
                Spacer(minLength: 0)
            }
        }
        .onChange(of: dischi.map(\.id)) { _, _ in
            bersaglio = min(bersaglio, max(0, dischi.count - 1))
            pos = Double(bersaglio)
        }
    }

    /// Il nome, «n/tot · anno · formato» e il valore del disco davanti.
    private func lente(stH: CGFloat) -> some View {
        let k = min(max(0, bersaglio), max(0, dischi.count - 1))
        let d = dischi.isEmpty ? nil : dischi[k]
        return VStack(spacing: 2) {
            Text(d?.nome ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1)
            if let d {
                let meta = ["\(k + 1)/\(dischi.count)", d.annoTesto, d.formato].filter { !$0.isEmpty }.joined(separator: " · ")
                (Text(meta) + Text(valore(d).map { " · " + soldiIT($0, "EUR") } ?? "").foregroundStyle(Theme.money).bold())
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .frame(minHeight: 38)
        .padding(.horizontal, 6)
    }

    private func gesto(H: CGFloat, W: CGFloat, stH: CGFloat, area: CGRect) -> some Gesture {
        let passo = max(120, stH * 0.42)
        return DragGesture(minimumDistance: 0)
            .onChanged { v in
                if trascina == nil { trascina = (bersaglio, Date()) }
                guard let t = trascina, abs(v.translation.height) > 6 || abs(v.translation.width) > 6 else { return }
                var p = Double(t.p0) + max(-1, min(1, Double(v.translation.height / passo)))
                let ultimo = Double(dischi.count - 1)
                if p < 0 { p *= 0.25 }
                if p > ultimo { p = ultimo + (p - ultimo) * 0.25 }
                pos = p
            }
            .onEnded { v in
                guard let t = trascina else { return }
                trascina = nil
                let mosso = abs(v.translation.height) > 6 || abs(v.translation.width) > 6
                if !mosso { tocco(v.location, H: H, W: W, stH: stH, area: area); return }
                let sp = pos - Double(t.p0)
                let veloce = abs(sp) / max(0.001, Date().timeIntervalSince(t.inizio)) > 1.1
                var k = t.p0
                if sp > 0.25 || (sp > 0.05 && veloce) { k = t.p0 + 1 } else if sp < -0.25 || (sp < -0.05 && veloce) { k = t.p0 - 1 }
                vai(k)
            }
    }

    private func vai(_ k: Int) {
        let nuovo = min(max(0, k), max(0, dischi.count - 1))
        if nuovo != bersaglio { Suoni.tocco() }
        bersaglio = nuovo
        withAnimation(.spring(response: 0.39, dampingFraction: 1)) { pos = Double(nuovo) }
    }

    /// Tocco: sul disco davanti sale al centro; su uno dietro si va a quello.
    private func tocco(_ punto: CGPoint, H: CGFloat, W: CGFloat, stH: CGFloat, area: CGRect) {
        let fila = ScenaPila.posti(n: dischi.count, pos: Double(bersaglio), H: H, W: W, stH: stH)
        for p in fila.sorted(by: { $0.t < $1.t }) where p.t >= 0 {
            if p.rect.contains(punto) {
                if p.i == bersaglio {
                    alza(dischi[p.i], p.rect.offsetBy(dx: area.minX, dy: area.minY))
                } else {
                    vai(p.i)
                }
                return
            }
        }
    }
}

/// La scena della Pila, disegnata per ogni valore di `pos` (anche durante l'animazione): prospettiva dall'alto,
/// i dischi dietro più piccoli e più in alto, quello davanti alzato di poco; quello che se ne va cade in avanti.
struct ScenaPila: View, Animatable {
    let dischi: [DiscoColl]
    var pos: Double
    let H: CGFloat
    let W: CGFloat
    let stH: CGFloat

    var animatableData: Double {
        get { pos }
        set { pos = newValue }
    }

    struct Posto {
        let i: Int
        let t: Double
        let centro: CGPoint          // il punto in basso al centro della copertina
        let scala: CGFloat
        let angolo: Double
        let opacita: Double
        let ombra: Double
        let rect: CGRect
    }

    static let visibili = 7.0
    private static let prospettiva: CGFloat = 1000
    private static let inclinazione = -24.0

    static func posti(n: Int, pos: Double, H: CGFloat, W: CGFloat, stH: CGFloat) -> [Posto] {
        let dz = max(10, (H * 0.05).rounded()), lift = H * 0.05
        let floorY = stH - 6, oy = -0.1 * stH
        let th = inclinazione * .pi / 180
        func dolce(_ u: Double) -> Double { u < 0.5 ? 2 * u * u : 1 - pow(-2 * u + 2, 2) / 2 }
        var r: [Posto] = []
        for i in 0..<n {
            let t = Double(i) - pos
            if t <= -1 || t > visibili { continue }
            var a: Double, z: Double, y: Double, op = 1.0, om: Double
            if t >= 0 {
                a = 6; z = -t * Double(dz); y = -max(0, 1 - t) * Double(lift); om = min(0.7, t * 0.1)
                if t > visibili - 1 { op = visibili - t }
            } else {
                let u = -t
                a = 6 + (-84 - 6) * dolce(u); z = u * Double(dz); y = -(1 - u) * Double(lift)
                op = u < 0.4 ? 1 : max(0, 1 - (u - 0.4) / 0.45); om = u * 0.35
            }
            // la «camera» inclinata: profondità → più in alto; poi la prospettiva verso il punto di fuga sopra la scena
            let Y = y * cos(th) - z * sin(th), Z = y * sin(th) + z * cos(th)
            let s = Double(prospettiva) / (Double(prospettiva) - Z)
            let fondo = Double(oy) + (Double(floorY) + Y - Double(oy)) * s
            let lato = H * CGFloat(s)
            let c = CGPoint(x: W / 2, y: CGFloat(fondo))
            r.append(Posto(i: i, t: t, centro: c, scala: CGFloat(s), angolo: a + inclinazione, opacita: op, ombra: om,
                           rect: CGRect(x: c.x - lato / 2, y: c.y - lato, width: lato, height: lato)))
        }
        return r
    }

    var body: some View {
        let fila = Self.posti(n: dischi.count, pos: pos, H: H, W: W, stH: stH)
        ZStack(alignment: .topLeading) {
            // la riga verde dove stanno in piedi
            Capsule().fill(Theme.glow)
                .frame(width: H + 28, height: 2)
                .shadow(color: Theme.glow, radius: 5)
                .opacity(0.85)
                .position(x: W / 2, y: stH - 6 + 3)
            ForEach(fila, id: \.i) { p in
                let d = dischi[p.i]
                ImmagineRete(url: d.copertina ?? d.miniatura, px: 750) { Theme.panel }
                    .frame(width: H, height: H)
                    .overlay(Color.black.opacity(p.ombra))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.55), radius: 14, y: 12)
                    .rotation3DEffect(.degrees(p.angolo), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: H / 1000)
                    .scaleEffect(p.scala, anchor: .bottom)
                    .position(x: p.centro.x, y: p.centro.y - H / 2)
                    .opacity(p.opacita)
                    .zIndex(-p.t)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: W, height: stH)
    }
}

// MARK: - Il disco salito al centro

/// La copertina sale dal suo posto al centro della pagina; sotto i dati e quattro tasti (2 × 2):
/// Ascolta, For Sale, Condividi, Elimina (rosso, due tocchi: «Conferma»). Tocco sulla copertina o sul nero: torna giù.
struct DiscoAlzato: View {
    let disco: DiscoColl
    let da: CGRect
    let valore: Double?
    let variazione: (percento: Double, giorni: Int)?
    let ascolta: (CGPoint) -> Void
    let forSale: () -> Void
    let condividi: () -> Void
    let elimina: () async -> Void
    let chiudi: () -> Void

    @State private var su = false
    @State private var dati = false
    @State private var conferma = false
    @State private var via = false
    @State private var chiuso = false

    var body: some View {
        GeometryReader { g in
            let area = g.frame(in: .global)
            let cz = (min(g.size.width * 0.66, g.size.height * 0.42, 300)).rounded()
            let infoH: CGFloat = 200
            let alto = max(18, (g.size.height - (cz + 22 + infoH)) / 2)
            let fine = CGPoint(x: g.size.width / 2, y: alto + cz / 2)
            let inizio = CGPoint(x: da.midX - area.minX, y: da.midY - area.minY)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(su ? 0.78 : 0)
                    .background(.ultraThinMaterial.opacity(su ? 1 : 0))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { giu() }
                ImmagineRete(url: disco.copertina ?? disco.miniatura, px: 750) { Theme.panel }
                    .frame(width: su ? cz : da.width, height: su ? cz : da.height)
                    .clipShape(RoundedRectangle(cornerRadius: su ? 2 : 6, style: .continuous))
                    .overlay(LinearGradient(colors: [Color.white.opacity(0.14), .clear], startPoint: .topLeading, endPoint: .center).allowsHitTesting(false))
                    .scaleEffect(via ? 0.82 : 1)
                    .opacity(via ? 0 : 1)
                    .position(su ? CGPoint(x: fine.x, y: fine.y + (via ? cz * 0.15 : 0)) : inizio)
                    .onTapGesture { giu() }
                informazioni
                    .frame(width: g.size.width - 32)
                    .position(x: g.size.width / 2, y: fine.y + cz / 2 + 22 + infoH / 2)
                    .opacity(dati ? 1 : 0)
                    .offset(y: dati ? 0 : 10)
            }
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 0.8, 0.2, 1, duration: 0.62)) { su = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(560))
                if !chiuso { withAnimation(.easeOut(duration: 0.3)) { dati = true } }
            }
        }
    }

    private var informazioni: some View {
        VStack(spacing: 4) {
            Text(disco.nome).font(.system(size: 17, weight: .bold)).lineLimit(1)
            Text([disco.annoTesto, disco.formato, disco.cartella, disco.etichetta].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
            HStack(spacing: 8) {
                Text(valore.map { soldiIT($0, "EUR") } ?? "…").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.money)
                    .monospacedDigit()
                if let variazione { PastigliaVariazione(percento: variazione.percento, giorni: variazione.giorni) }
            }
            .padding(.top, 2)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                GeometryReader { b in
                    Button("Ascolta") {
                        let f = b.frame(in: .global)
                        ascolta(CGPoint(x: f.midX, y: f.midY))
                    }
                    .buttonStyle(TastoBordoStyle())
                }
                .frame(height: 44)
                Button("For Sale") { Suoni.tocco(); forSale() }.buttonStyle(TastoBordoStyle())
                Button("Condividi") { Suoni.tocco(); condividi() }.buttonStyle(TastoBordoStyle())
                Button(conferma ? "Conferma" : "Elimina") { toccaElimina() }.buttonStyle(TastoRossoStyle())
            }
            .frame(maxWidth: 340)
            .padding(.top, 12)
        }
    }

    private func toccaElimina() {
        if !conferma {
            Suoni.tocco()
            conferma = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                conferma = false
            }
            return
        }
        guard !chiuso else { return }
        chiuso = true
        Suoni.svuota()
        withAnimation(.easeOut(duration: 0.2)) { dati = false }
        withAnimation(.timingCurve(0.4, 0, 0.7, 1, duration: 0.36)) { via = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            await elimina()
            chiudi()
        }
    }

    private func giu() {
        guard !chiuso else { return }
        chiuso = true
        Suoni.tocco()
        withAnimation(.easeOut(duration: 0.2)) { dati = false }
        withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.52)) { su = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(540))
            chiudi()
        }
    }
}

/// Elimina: bordo e scritta rossi; pieno di rosso solo mentre lo premi.
struct TastoRossoStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let premuto = configuration.isPressed
        return configuration.label
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(premuto ? Color.black : Theme.warn)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(premuto ? Theme.warn : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.warn, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: premuto)
    }
}

// MARK: - Condividi (il foglio di Apple, con «Chat» per mandarlo a un utente dell'app)

struct FoglioCondividi: UIViewControllerRepresentable {
    let disco: DiscoColl
    let inChat: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let link = URL(string: "https://www.discogs.com/release/\(disco.releaseID)")!
        let chat = AttivitaChat()
        let vc = UIActivityViewController(activityItems: [disco.nome, link], applicationActivities: [chat])
        chat.azione = { [inChat] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))     // prima si chiude il foglio di Apple
                inChat()
            }
        }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// «Chat» nel foglio Condividi: manda il disco a uno della Chat di Vinyl Hustler.
final class AttivitaChat: UIActivity {
    var azione: (() -> Void)?

    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("it.vinylhustler.app.chat") }
    override var activityTitle: String? { "Chat di Vinyl Hustler" }
    override var activityImage: UIImage? { UIImage(systemName: "bubble.left.and.text.bubble.right") }
    override class var activityCategory: UIActivity.Category { .action }
    override func canPerform(withActivityItems activityItems: [Any]) -> Bool { true }
    override func perform() {
        azione?()
        activityDidFinish(true)
    }
}

/// A chi mandarlo: le conversazioni della Chat (la più recente in alto).
struct ScegliChat: View {
    let disco: DiscoColl
    let fatto: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var invio: UUID?
    private let store = ChatStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    if store.conversazioni.isEmpty {
                        Text("Nessuna chat. Cerca un utente nella sezione Chat.")
                            .font(.system(size: 14)).foregroundStyle(Theme.muted).padding(.top, 40)
                    }
                    ForEach(store.conversazioni) { c in
                        Button {
                            Suoni.tocco()
                            invio = c.id
                            Task {
                                let ok = await store.manda(a: c.id, testo: "\(disco.nome)\nhttps://www.discogs.com/release/\(disco.releaseID)")
                                invio = nil
                                if ok { fatto(store.nome(c.id)); dismiss() }
                            }
                        } label: {
                            HStack {
                                Text(store.nome(c.id)).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                                Spacer()
                                if invio == c.id { ProgressView().tint(Theme.accent) } else {
                                    Text("Manda").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                            .padding(14)
                            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(invio != nil)
                    }
                }
                .padding(16)
            }
            .sfondoHUD()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("CHAT").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Chiudi") { Suoni.chiudi(); dismiss() }.foregroundStyle(Theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Filtri (la stessa finestra olografica di Cerca)

struct FinestraFiltriColl: View {
    @Binding var filtri: FiltriColl
    let origine: CGPoint
    let chiudi: () -> Void

    private enum Fase { case apre(Date), aperta, chiude(Date) }
    @State private var fase: Fase = .apre(Date())
    @State private var voci = VociFiltriColl()
    private let store = CollezioneStore.shared

    private var animando: Bool { if case .aperta = fase { return false }; return true }

    private func avanzamento(_ ora: Date) -> Double {
        switch fase {
        case .aperta: return 1
        case .apre(let d): return min(1, max(0, ora.timeIntervalSince(d) / 0.62))
        case .chiude(let d): return 1 - min(1, max(0, ora.timeIntervalSince(d) / 0.30))
        }
    }

    var body: some View {
        // V110: le voci dei gruppi e il conto si calcolano una volta, non a ogni fotogramma dell'apertura
        let conto = store.quanti(filtri)
        return GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 120, paused: !animando)) { ctx in
                let k = avanzamento(ctx.date)
                ZStack {
                    Color.black.opacity(0.6 * min(1, k * 1.6))
                        .contentShape(Rectangle())
                        .onTapGesture { avviaChiusura() }
                    finestra(k: k, schermo: g.size, conto: conto)
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { voci = VociFiltriColl(store) }
        .onChange(of: store.paesiNoti) { _, _ in voci = VociFiltriColl(store) }
        .task {
            Suoni.chatCarica()
            try? await Task.sleep(for: .milliseconds(640))
            if case .apre = fase { fase = .aperta; Suoni.chatPronta() }
        }
    }

    private func avviaChiusura() {
        if case .chiude = fase { return }
        Suoni.tocco()
        Suoni.chatPronta()
        fase = .chiude(Date())
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            chiudi()
        }
    }

    private func visibile(_ k: Double, _ i: Int) -> Double { min(1, max(0, (k - 0.55 - Double(min(i, 4)) * 0.05) / 0.2)) }

    @ViewBuilder private func finestra(k: Double, schermo: CGSize, conto: Int) -> some View {
        let w = max(10, schermo.width - 28)
        let h = min(schermo.height * 0.8, 640)
        let a = morbido(k / 0.42), b = morbido((k - 0.38) / 0.62)
        let centro = CGPoint(x: schermo.width / 2, y: schermo.height / 2)
        let dx = (origine.x - centro.x) * CGFloat(1 - a), dy = (origine.y - centro.y) * CGFloat(1 - a)
        ZStack {
            contenuto(k: k, conto: conto)
                .frame(width: w, height: h)
                .background(Color(red: 6 / 255, green: 12 / 255, blue: 8 / 255).opacity(0.97))
                .overlay { RigheScansione() }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.glow.opacity(0.6), lineWidth: 1))
                .shadow(color: Theme.glow.opacity(0.18), radius: 15)
                .mask { Rectangle().frame(width: max(2, w * CGFloat(a)), height: max(2, h * CGFloat(b))) }
            Capsule().fill(Theme.glow)
                .frame(width: max(2, w * CGFloat(a)), height: 2)
                .shadow(color: Theme.glow, radius: 6)
                .opacity(1 - b)
                .allowsHitTesting(false)
        }
        .offset(x: dx, y: dy)
    }

    private func contenuto(k: Double, conto: Int) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("FILTRI").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                Spacer()
                Button("Chiudi") { avviaChiusura() }.font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            .opacity(min(1, max(0, (k - 0.45) / 0.2)))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    gruppo("CARTELLA", voci.cartelle, scelto: filtri.cartella) { filtri.cartella = $0 }.opacity(visibile(k, 0))
                    gruppo("ARTISTA", voci.artisti, scelto: filtri.artista) { filtri.artista = $0 }.opacity(visibile(k, 1))
                    gruppo("FORMATO", voci.formati, scelto: filtri.formato) { filtri.formato = $0 }.opacity(visibile(k, 2))
                    gruppo("ETICHETTA", voci.etichette, scelto: filtri.etichetta) { filtri.etichetta = $0 }.opacity(visibile(k, 3))
                    gruppo("ANNO", voci.anni, scelto: filtri.anno) { filtri.anno = $0 }.opacity(visibile(k, 4))
                    gruppo("GENERE", voci.generi, scelto: filtri.genere) { filtri.genere = $0 }.opacity(visibile(k, 5))
                    gruppo("STILE", voci.stili, scelto: filtri.stile) { filtri.stile = $0 }.opacity(visibile(k, 6))
                    gruppo(voci.titoloPaese, voci.paesi, scelto: filtri.paese) { filtri.paese = $0 }.opacity(visibile(k, 7))
                    gruppo("CONDIZIONE", voci.gradi, scelto: filtri.condizione) { filtri.condizione = $0 }.opacity(visibile(k, 8))
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
            }
            HStack(spacing: 8) {
                Button {
                    Suoni.svuota()
                    filtri = FiltriColl()
                } label: { Text("Ripristina") }
                    .buttonStyle(TastoBordoStyle())
                    .disabled(filtri.attivi == 0)
                Button { avviaChiusura() } label: {
                    Text(conto == 1 ? "Mostra 1 disco" : "Mostra \(conto.formatted(.number.locale(Locale(identifier: "it_IT")))) dischi")
                }
                .buttonStyle(TastoBordoStyle(grassetto: true))
                .disabled(conto == 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(Theme.glow.opacity(0.15)).frame(height: 1) }
            .opacity(min(1, max(0, (k - 0.7) / 0.2)))
        }
    }

    /// Un gruppo: il titolo verde e le pillole (una sola scelta; ritoccandola si toglie).
    private func gruppo(_ titolo: String, _ voci: [String], scelto: String,
                        _ scegli: @escaping (String) -> Void) -> some View {
        GruppoFiltriColl(titolo: titolo, voci: voci, scelto: scelto, scegli: scegli).equatable()
    }
}

/// V110 · Le voci dei filtri, prese dai dischi della collezione: si calcolano all'apertura della finestra (e quando
/// arriva un paese nuovo).
struct VociFiltriColl {
    var cartelle: [String] = [], artisti: [String] = [], formati: [String] = [], etichette: [String] = [], anni: [String] = []
    var generi: [String] = [], stili: [String] = [], paesi: [String] = [], gradi: [String] = []
    var titoloPaese = "PAESE"

    init() {}

    @MainActor init(_ store: CollezioneStore) {
        let dischi = store.dischi
        func valori(_ tutti: [String]) -> [String] {
            Set(tutti).filter { !$0.isEmpty }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        cartelle = valori(dischi.map(\.cartella))
        artisti = valori(dischi.map(\.artista))
        formati = valori(dischi.map(\.formato))
        etichette = valori(dischi.map(\.etichetta))
        anni = Set(dischi.compactMap(\.anno)).sorted(by: >).map { String($0) }
        generi = valori(dischi.map(\.genere))
        stili = valori(dischi.map(\.stile))
        paesi = valori(dischi.compactMap { store.paesi[$0.releaseID] })
        let presenti = Set(dischi.map(\.condizione))
        gradi = Grade.allCases.map(\.rawValue).filter { presenti.contains($0) }
        let noti = store.paesiNoti, stampe = store.stampe
        titoloPaese = noti < stampe ? "PAESE · \(noti) DI \(stampe)" : "PAESE"
    }
}

/// Un gruppo di pillole: si ridisegna solo se cambiano le sue voci o la scelta (non a ogni fotogramma dell'apertura).
struct GruppoFiltriColl: View, Equatable {
    let titolo: String
    let voci: [String]
    let scelto: String
    let scegli: (String) -> Void

    nonisolated static func == (a: GruppoFiltriColl, b: GruppoFiltriColl) -> Bool {
        a.titolo == b.titolo && a.scelto == b.scelto && a.voci == b.voci
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titolo).font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
            FlowPillole(voci: voci.map { ($0, $0) }, scelto: scelto) { v in
                Suoni.tocco()
                scegli(v == scelto ? "" : v)
            }
        }
    }
}
