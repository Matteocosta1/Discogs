import Foundation
import ImageIO
import Observation
import Supabase
import SwiftUI
import UIKit

// V108 · PAGE — i dati.
// Sul server (tabella «pagine») restano solo le scelte e i numeri delle copie su Discogs: titoli e copertine si leggono
// sempre da Discogs al momento (le regole della sua API non vogliono dati vecchi né copie conservate altrove).

/// Una lista della Page: una cartella della collezione, con i suoi dischi.
struct ListaPagina: Identifiable, Hashable {
    let nome: String
    let dischi: [DiscoColl]
    var id: String { nome }
}

/// Un collegamento sotto il nome («Discogs», «Instagram»…).
struct LinkPagina: Identifiable, Hashable {
    let nome: String
    let url: URL
    var id: String { nome }
}

/// Tutto quello che una Page mostra: la mia, o quella di un altro.
struct DatiPagina {
    var nome: String                    // l'account Discogs: «@nome»
    var sigla: String
    var bio: String
    var link: [LinkPagina]
    var mia: Bool
    var pubblico: Bool
    var dischi: [DiscoColl]             // la collezione, dalla più recente
    var muro: [DiscoColl]
    var tutti: Bool                     // si vede la scheda Dischi
    var liste: [ListaPagina]            // solo quelle che si vedono
    var want: [DiscoColl]?              // nil = la Wantlist non si vede
    var avviso: String = ""             // es. la collezione su Discogs è privata
}

/// La riga della tabella «pagine».
struct RigaPagina: Codable, Equatable {
    struct Lista: Codable, Equatable {
        var n: String
        var i: [Int]
    }
    var id: UUID
    var pubblico: Bool
    var muro: [Int]?
    var tutti: Bool
    var wantlist: Bool
    var nascoste: [String]
    var liste: [Lista]
}

/// La Page di un altro, come la manda il server (solo se è pubblica).
struct RigaAltrui: Decodable {
    var id: UUID
    var discogs: String
    var nome: String?
    var muro: [Int]?
    var tutti: Bool
    var wantlist: Bool
    var liste: [RigaPagina.Lista]
}

@MainActor
@Observable
final class PaginaStore {
    static let shared = PaginaStore()

    // le mie scelte (Gestisci)
    private(set) var pubblico = false
    /// Le copie scelte per il Muro; nil = le ultime 9 arrivate.
    private(set) var muro: [Int]?
    private(set) var tutti = true
    private(set) var wantlistVisibile = true
    private(set) var nascoste: Set<String> = ["Uncategorized"]

    // quello che ho scritto di me su Discogs, e la mia wantlist
    private(set) var bio = ""
    private(set) var sito: URL?
    private(set) var want: [DiscoColl] = []
    var errore: String?

    private var carico = false
    private var letta = false
    private var io: UUID?
    private var inviata: RigaPagina?
    private var attesa: Task<Void, Never>?

    private static let chiave = "paginaScelte"
    private struct Scelte: Codable {
        var pubblico: Bool
        var muro: [Int]?
        var tutti: Bool
        var wantlist: Bool
        var nascoste: [String]
    }

    private init() {
        // le scelte dell'ultima volta: la pagina si vede subito, poi arriva il server
        if let d = UserDefaults.standard.data(forKey: Self.chiave), let s = try? JSONDecoder().decode(Scelte.self, from: d) {
            pubblico = s.pubblico; muro = s.muro; tutti = s.tutti; wantlistVisibile = s.wantlist; nascoste = Set(s.nascoste)
        }
    }

    private func ricorda() {
        let s = Scelte(pubblico: pubblico, muro: muro, tutti: tutti, wantlist: wantlistVisibile, nascoste: nascoste.sorted())
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.chiave) }
    }

    // MARK: leggere

    /// Legge le mie scelte dal server, e da Discogs quello che ho scritto di me e la wantlist (3 richieste, più una ogni
    /// 100 dischi della wantlist).
    func carica(_ seller: Seller) async {
        guard !carico, !seller.username.isEmpty else { return }
        carico = true
        defer { carico = false }
        let c = seller.client, u = seller.username
        async let profilo = c.user(u)
        async let voluti = c.wantlistDi(u)
        if !letta { await leggiScelte() }
        if let p = try? await profilo {
            bio = Self.pulita(p.profile ?? "")
            sito = Self.indirizzo(p.homePage)
        }
        if let v = try? await voluti { want = Self.recenti(v.map { Self.daWant($0) }) }
        allinea()
    }

    private func leggiScelte() async {
        guard let client = Backend.shared.client, let utente = try? await client.auth.session.user else { return }
        io = utente.id
        do {
            let righe: [RigaPagina] = try await client.from("pagine").select("id,pubblico,muro,tutti,wantlist,nascoste,liste")
                .eq("id", value: utente.id).limit(1).execute().value
            if let r = righe.first {
                pubblico = r.pubblico; muro = r.muro; tutti = r.tutti; wantlistVisibile = r.wantlist; nascoste = Set(r.nascoste)
                inviata = r
                ricorda()
            }
            letta = true
        } catch {
            errore = "Non riesco a leggere le scelte della Page: \(error.localizedDescription)"
        }
    }

    enum Esito {
        case pagina(RigaAltrui)
        case privata
        case errore(String)
    }

    /// La Page di un altro utente: c'è solo se l'ha resa pubblica (e non mi ha bloccato in Chat).
    func leggi(_ chi: UUID) async -> Esito {
        guard let client = Backend.shared.client else { return .errore("Manca il collegamento al server.") }
        do {
            let righe: [RigaAltrui] = try await client.rpc("pagina_di", params: ["chi": chi]).execute().value
            if let r = righe.first { return .pagina(r) }
            return .privata
        } catch {
            return .errore(error.localizedDescription)
        }
    }

    // MARK: cambiare (Gestisci)

    func metti(pubblico si: Bool) { pubblico = si; cambiato() }
    func metti(tutti si: Bool) { tutti = si; cambiato() }
    func metti(wantlist si: Bool) { wantlistVisibile = si; cambiato() }

    func mostra(lista nome: String, _ si: Bool) {
        if si { nascoste.remove(nome) } else { nascoste.insert(nome) }
        cambiato()
    }

    /// Mette o toglie una copia dal Muro. false = il Muro è pieno (15).
    @discardableResult
    func inverti(muro id: Int, dischi: [DiscoColl]) -> Bool {
        var m = muroDi(dischi).map(\.id)
        if let k = m.firstIndex(of: id) {
            m.remove(at: k)
        } else {
            guard m.count < 15 else { return false }
            m.append(id)
        }
        muro = m
        cambiato()
        return true
    }

    private func cambiato() {
        ricorda()
        attesa?.cancel()
        attesa = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await self?.invia()
        }
    }

    /// Dopo aver letto la collezione: se la Page è pubblica e le liste sono cambiate, il server si aggiorna.
    func allinea() {
        guard letta, pubblico, CollezioneStore.shared.letta, attesa == nil else { return }
        guard let riga = rigaDaMandare(), riga != inviata else { return }
        cambiato()
    }

    private func rigaDaMandare() -> RigaPagina? {
        guard let io else { return nil }
        let dischi = CollezioneStore.shared.dischi
        // le liste (con i numeri delle copie) partono solo se la Page è pubblica: privata, sul server non serve niente
        let liste = pubblico ? listeVisibili(dischi).map { RigaPagina.Lista(n: $0.nome, i: $0.dischi.map(\.id)) } : []
        return RigaPagina(id: io, pubblico: pubblico, muro: muro.map { Array($0.prefix(15)) }, tutti: tutti,
                          wantlist: wantlistVisibile, nascoste: Array(nascoste.sorted().prefix(300)), liste: liste)
    }

    private func invia() async {
        attesa = nil
        if io == nil {
            let utente = try? await Backend.shared.client?.auth.session.user
            io = utente?.id
        }
        guard let client = Backend.shared.client, let riga = rigaDaMandare() else {
            errore = "Scelte salvate solo su questo telefono: per la Page serve l'accesso con Apple."
            return
        }
        guard riga != inviata else { return }
        do {
            _ = try await client.from("pagine").upsert(riga, onConflict: "id").execute()
            inviata = riga
        } catch {
            errore = "Page non salvata sul server: \(error.localizedDescription)"
        }
    }

    // MARK: i conti della mia pagina

    /// Il Muro: le copie scelte che ho ancora, altrimenti le ultime 9 arrivate.
    func muroDi(_ dischi: [DiscoColl]) -> [DiscoColl] {
        guard let muro else { return Array(dischi.prefix(9)) }
        let perID = Dictionary(dischi.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return muro.compactMap { perID[$0] }
    }

    /// Tutte le liste (le cartelle della collezione), nell'ordine in cui si incontrano dalla copia più recente.
    func liste(_ dischi: [DiscoColl]) -> [ListaPagina] {
        var ordine: [String] = []
        var gruppi: [String: [DiscoColl]] = [:]
        for d in dischi {
            let n = d.cartella.isEmpty ? "Uncategorized" : d.cartella
            if gruppi[n] == nil { ordine.append(n) }
            gruppi[n, default: []].append(d)
        }
        return ordine.map { ListaPagina(nome: $0, dischi: gruppi[$0] ?? []) }
    }

    func listeVisibili(_ dischi: [DiscoColl]) -> [ListaPagina] { liste(dischi).filter { !nascoste.contains($0.nome) } }

    /// «Discogs» c'è sempre; prima, se l'ho scritto su Discogs, il mio sito.
    func link(_ username: String, sito: URL?) -> [LinkPagina] {
        var l: [LinkPagina] = []
        if let sito { l.append(LinkPagina(nome: Self.nomeSito(sito), url: sito)) }
        if let u = URL(string: "https://www.discogs.com/user/\(username)"), !l.contains(where: { $0.nome == "Discogs" }) {
            l.append(LinkPagina(nome: "Discogs", url: u))
        }
        return l
    }

    // MARK: attrezzi

    static func daWant(_ w: WantItem) -> DiscoColl {
        CollezioneStore.disco(CollectionItem(id: w.id, instanceId: w.id, folderId: nil, dateAdded: w.dateAdded,
                                             basicInformation: w.basicInformation, notes: nil),
                              cartelle: [:], campoCondizione: nil)
    }

    /// Dalla più recente aggiunta (chi non ha la data resta in fondo, nell'ordine di Discogs).
    static func recenti(_ dischi: [DiscoColl]) -> [DiscoColl] {
        dischi.enumerated().sorted { a, b in
            let x = a.element.aggiunto ?? .distantPast, y = b.element.aggiunto ?? .distantPast
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    /// Le prime due lettere o cifre, maiuscole (il tondo con la sigla).
    static func sigla(_ nome: String) -> String {
        String(nome.filter { $0.isLetter || $0.isNumber }.prefix(2)).uppercased()
    }

    /// Il testo del profilo Discogs senza i suoi segni ([b], [url=…], [a=…]).
    static func pulita(_ testo: String) -> String {
        testo.replacingOccurrences(of: #"\[/?[a-zA-Z]+(=[^\]]*)?\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func indirizzo(_ testo: String?) -> URL? {
        let t = (testo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let completo = t.lowercased().hasPrefix("http") ? t : "https://" + t
        guard let u = URL(string: completo), let h = u.host, h.contains(".") else { return nil }
        return u
    }

    static func nomeSito(_ u: URL) -> String {
        let h = (u.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "")
        if h.contains("instagram.") { return "Instagram" }
        if h.contains("discogs.") { return "Discogs" }
        if h.contains("soundcloud.") { return "SoundCloud" }
        if h.contains("bandcamp.") { return "Bandcamp" }
        if h.contains("youtube.") || h.contains("youtu.be") { return "YouTube" }
        return h.isEmpty ? "Sito" : h
    }
}

// MARK: - Le copertine della Page

/// Le copertine già pronte, rimpicciolite alla misura in cui si vedono: scorrendo non si rifà niente.
/// Si scaricano e si rimpiccioliscono fuori dal filo principale; in memoria ne restano al massimo 96 MB.
enum FotoPagina {
    private static let pronte: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()

    /// La misura in punti dello schermo → i pixel da tenere (tre misure sole, così la stessa foto si riusa).
    static func pixel(_ lato: CGFloat) -> Int { lato <= 140 ? 360 : (lato <= 200 ? 540 : 750) }

    private static func chiave(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.absoluteString)" as NSString }

    static func pronta(_ url: URL, _ px: Int) -> UIImage? { pronte.object(forKey: chiave(url, px)) }

    static func carica(_ url: URL, px: Int) async -> UIImage? {
        let k = chiave(url, px)
        if let i = pronte.object(forKey: k) { return i }
        guard let risposta = try? await URLSession.shared.data(from: url) else { return nil }
        guard let fonte = CGImageSourceCreateWithData(risposta.0 as CFData, nil) else { return nil }
        let scelte: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        guard let piccola = CGImageSourceCreateThumbnailAtIndex(fonte, 0, scelte as CFDictionary) else { return nil }
        let immagine = UIImage(cgImage: piccola)
        pronte.setObject(immagine, forKey: k, cost: piccola.bytesPerRow * piccola.height)
        return immagine
    }
}

/// Una copertina quadrata della Page.
struct FotoRemota: View {
    let url: URL?
    let lato: CGFloat
    @State private var immagine: UIImage?

    init(url: URL?, lato: CGFloat) {
        self.url = url
        self.lato = lato
        _immagine = State(initialValue: url.flatMap { FotoPagina.pronta($0, FotoPagina.pixel(lato)) })
    }

    var body: some View {
        ZStack {
            Color(hex: 0x141416)
            if let immagine {
                Image(uiImage: immagine).resizable().scaledToFill()
                    .frame(width: lato, height: lato)
                    .transition(.opacity)
            }
        }
        .frame(width: lato, height: lato)
        .clipped()
        .task(id: url) {
            guard let url else { immagine = nil; return }
            let px = FotoPagina.pixel(lato)
            if let p = FotoPagina.pronta(url, px) { immagine = p; return }
            let nuova = await FotoPagina.carica(url, px: px)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.16)) { immagine = nuova }
        }
    }
}
