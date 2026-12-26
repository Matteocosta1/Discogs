import AVFoundation
import Foundation
import Observation
import Speech
import SwiftUI
import UIKit

/// V106 · V.I.N.Y.L. (Visionary Independent Neural Yard Label): il «JARVIS» che gestisce Vinyl Hustler, come nel mock-up.
/// Si apre tenendo premuta la barra in basso; si parla (riconoscimento vocale di Apple, sul telefono quando si può)
/// o si scrive. Le frasi dell'elenco approvato le capisce il telefono (regole fisse, gratis); le altre vanno a Haiku
/// sul server (funzione `vinyl`, con il tetto AI del mese). Risponde con la scritta e la voce Apple.
/// A voce NON fa: eliminare, pubblicare, Vacanza, comprare, prezzi. Porta alla schermata giusta e il tasto lo premi tu.
@MainActor @Observable
final class Vinyl {
    static let shared = Vinyl()

    /// Quello che V.I.N.Y.L. chiede a una sezione (la sezione lo fa con i suoi dati e, se serve, risponde).
    enum Cosa: String {
        case scatta, registra, ferma
        case quanteBozze
        case dove, quantiInVendita, cercaInventario
        case daSpedire, incassato
        case carrello, digging, cerca
        case valore, cercaCollezione
        case scriviA
        case indietro
    }

    struct Richiesta: Equatable {
        let id: UUID
        let sezione: Int
        let cosa: Cosa
        let testo: String
    }

    /// Un'azione dell'elenco (gli stessi nomi della funzione `vinyl` sul server).
    struct Azione: Decodable {
        var azione: String
        var testo: String = ""
        var sezione: String = ""
        var risposta: String = ""
    }

    // MARK: Stato della finestra

    private(set) var aperta = false
    private(set) var ascolta = false
    private(set) var stato = ""
    private(set) var detto = ""
    private(set) var risposta = ""
    /// La barra in basso si accende un attimo quando la finestra si apre.
    private(set) var barraAccesa = false
    /// La richiesta in corso per una sezione (la sezione la guarda con `.vinyl(...)`).
    private(set) var richiesta: Richiesta?

    static let proposte = ["Dov’è London Calling", "Ordini da spedire", "Digging Aux 88", "Quanto vale la mia collezione", "Messaggi non letti"]
    private static let nomi = ["Foto", "Bozze", "Inventario", "Ordini", "Cerca", "Chat", "Settings", "Collection", "Page"]
    /// Le sezioni che ci sono nell'app (con il nome che usa il server).
    private static let sezioniServer: [String: Int] = ["foto": 0, "bozze": 1, "inventario": 2, "ordini": 3, "cerca": 4,
                                                       "chat": 5, "settings": 6, "collection": 7, "pagina": 8]     // V110: Page
    private static let sezioniQui = ["foto", "bozze", "inventario", "ordini", "cerca", "chat", "settings", "collection", "pagina"]
    /// Le azioni che questa versione dell'app sa fare (Negozi, Orecchio e BPM arriveranno con le loro sezioni).
    private static let azioniQui = ["apri", "indietro", "chiudi", "scatta", "registra", "ferma", "quante_bozze", "dove",
                                    "quanti_in_vendita", "cerca_inventario", "da_spedire", "incassato", "carrello", "digging",
                                    "valore_collezione", "cerca_collezione", "cerca", "scrivi_a", "non_letti",
                                    "elimina", "pubblica", "vacanza", "compra"]
    private static let nonCapito = "Non ho capito. Prova «apri Ordini», «dov’è London Calling» o «digging Aux 88»."

    @ObservationIgnored private var lungoQuando: Date?
    @ObservationIgnored private var chiusura: Task<Void, Never>?
    @ObservationIgnored private var scadenza: Task<Void, Never>?

    private init() {}

    private var tab: Int { UserDefaults.standard.integer(forKey: "selectedTab") }

    // MARK: Aprire e chiudere

    /// Il dito resta sulla barra (mezzo secondo): si apre. Il tocco che l'ha aperta non cambia sezione.
    func tenutoPremuto() {
        lungoQuando = Date()
        apri()
    }

    /// Il tasto della barra chiede se il tocco era quello lungo che ha aperto V.I.N.Y.L. (allora non cambia sezione).
    func toccoGiaUsato() -> Bool {
        guard let l = lungoQuando else { return false }
        lungoQuando = nil
        return Date().timeIntervalSince(l) < 10
    }

    func apri() {
        chiusura?.cancel()
        guard !aperta else { return }
        stato = "DOVE VUOI ANDARE?"
        detto = ""
        risposta = ""
        withAnimation(.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.32)) { aperta = true }
        barraAccesa = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            barraAccesa = false
        }
        Suoni.tocco()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func chiudi() {
        chiusura?.cancel()
        fermaAscolto()
        guard aperta else { return }
        withAnimation(.easeIn(duration: 0.3)) { aperta = false }
    }

    // MARK: Il microfono

    private let riconoscitore = SFSpeechRecognizer(locale: Locale(identifier: "it-IT"))
    @ObservationIgnored private var motore: AVAudioEngine?
    @ObservationIgnored private var voce: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var compito: SFSpeechRecognitionTask?
    @ObservationIgnored private var silenzio: Task<Void, Never>?
    @ObservationIgnored private var sentitoFinora = ""

    /// Tocco sul microfono: ascolta; di nuovo, smette.
    func microfono() {
        if ascolta {
            fermaAscolto()
            stato = "DOVE VUOI ANDARE?"
            return
        }
        chiusura?.cancel()
        Task { @MainActor in await ascoltaOra() }
    }

    private func ascoltaOra() async {
        guard await Self.permessi() else { stato = "MICROFONO NON DISPONIBILE · SCRIVI"; return }
        guard aperta, !ascolta, let r = riconoscitore, r.isAvailable else {
            if aperta, !ascolta { stato = "MICROFONO NON DISPONIBILE · SCRIVI" }
            return
        }
        let sessione = AVAudioSession.sharedInstance()
        do {
            try sessione.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try sessione.setActive(true)
        } catch {
            stato = "MICROFONO NON DISPONIBILE · SCRIVI"
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }   // sul telefono: niente rete
        let m = AVAudioEngine()
        guard Self.collega(m, a: req) else {
            SessioneAudio.inApp()
            stato = "MICROFONO NON DISPONIBILE · SCRIVI"
            return
        }
        motore = m
        voce = req
        sentitoFinora = ""
        ascolta = true
        stato = "TI ASCOLTO"
        detto = ""
        risposta = ""
        compito = Self.riconosci(r, req) { testo, finale, errore in
            Task { @MainActor in Vinyl.shared.sentito(testo, finale: finale, errore: errore) }
        }
        aspettaSilenzio(secondi: 6)                     // se non parla nessuno, dopo 6 secondi smette
    }

    private func sentito(_ testo: String?, finale: Bool, errore: Bool) {
        guard ascolta else { return }
        if let t = testo, !t.isEmpty {
            sentitoFinora = t
            detto = "«\(t)»"
            aspettaSilenzio(secondi: 1.3)               // una pausa dopo le parole: la frase è finita
        }
        if finale || errore { finisci() }
    }

    private func aspettaSilenzio(secondi: Double) {
        silenzio?.cancel()
        silenzio = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(secondi * 1000)))
            if !Task.isCancelled { finisci() }
        }
    }

    private func finisci() {
        guard ascolta else { return }
        let frase = sentitoFinora
        fermaAscolto()
        if frase.trimmingCharacters(in: .whitespaces).isEmpty { stato = "DOVE VUOI ANDARE?" } else { esegui(frase) }
    }

    private func fermaAscolto() {
        silenzio?.cancel()
        silenzio = nil
        guard ascolta || motore != nil else { return }
        ascolta = false
        if let m = motore {
            m.stop()
            m.inputNode.removeTap(onBus: 0)
        }
        voce?.endAudio()
        compito?.cancel()
        motore = nil
        voce = nil
        compito = nil
        SessioneAudio.inApp()
    }

    /// Microfono e riconoscimento vocale: la prima volta l'iPhone chiede il permesso.
    nonisolated private static func permessi() async -> Bool {
        let parla = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { s in c.resume(returning: s == .authorized) }
        }
        guard parla else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Il suono del microfono va al riconoscimento (il blocco gira sul filo dell'audio, non sul principale).
    nonisolated private static func collega(_ m: AVAudioEngine, a req: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        let ingresso = m.inputNode
        let formato = ingresso.outputFormat(forBus: 0)
        guard formato.sampleRate > 0, formato.channelCount > 0 else { return false }
        ingresso.installTap(onBus: 0, bufferSize: 1024, format: formato) { buffer, _ in req.append(buffer) }
        m.prepare()
        do {
            try m.start()
            return true
        } catch {
            ingresso.removeTap(onBus: 0)
            return false
        }
    }

    /// Le parole riconosciute arrivano su un filo qualsiasi: `fine` le riporta sul principale.
    nonisolated private static func riconosci(_ r: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest,
                                              _ fine: @escaping @Sendable (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        r.recognitionTask(with: req) { risultato, errore in
            fine(risultato?.bestTranscription.formattedString, risultato?.isFinal ?? false, errore != nil)
        }
    }

    // MARK: Capire la frase

    /// Una frase detta, scritta o toccata (le proposte).
    func esegui(_ frase: String) {
        let pulita = frase.trimmingCharacters(in: .whitespacesAndNewlines)
        let f = Self.normale(pulita)
        guard !f.isEmpty else { return }
        fermaAscolto()
        chiusura?.cancel()
        detto = "«\(pulita)»"
        risposta = ""
        if let a = regole(f, originale: pulita) {
            stato = "FATTO"
            fai(a)
        } else {
            stato = "HAIKU"
            Task { @MainActor in await chiediAHaiku(pulita) }
        }
    }

    /// Minuscole, senza punteggiatura e senza il nome (v.i.n.y.l., jarvis) e le cortesie.
    private static func normale(_ s: String) -> String {
        var f = s.lowercased()
        f = f.replacingOccurrences(of: #"[.,!?;:«»"]"#, with: " ", options: .regularExpression)
        f = f.replacingOccurrences(of: #"\b(v ?i ?n ?y ?l|vinyl|jarvis|per favore|grazie|ehi|hey)\b"#, with: " ", options: .regularExpression)
        f = f.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return f.trimmingCharacters(in: .whitespaces)
    }

    /// I gruppi della prima corrispondenza (0 = tutta), o nil.
    private static func trova(_ s: String, _ schema: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: schema) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    private static func c(_ s: String, _ schema: String) -> Bool { trova(s, schema) != nil }

    /// Toglie «il disco», «l'album»… davanti al nome.
    private static func senzaArticolo(_ t: String) -> String {
        t.replacingOccurrences(of: #"^(il disco|l'album|l’album|album|disco)\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Le regole fisse dell'elenco approvato (le stesse del mock-up). nil = la frase va a Haiku.
    private func regole(_ f: String, originale: String) -> Azione? {
        // le parole come le hai dette (maiuscole comprese)
        let F = originale.replacingOccurrences(of: #"[.,!?;:«»"]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        func O(_ t: String) -> String {
            guard let r = F.range(of: t, options: .caseInsensitive) else { return t }
            return String(F[r])
        }
        func dopo(_ schema: String) -> String {
            guard let m = Self.trova(f, schema), let ultimo = m.last else { return "" }
            return O(Self.senzaArticolo(ultimo))
        }
        func A(_ nome: String, _ testo: String = "", sezione: String = "") -> Azione {
            Azione(azione: nome, testo: testo, sezione: sezione)
        }
        if Self.c(f, #"\b(chiudi|niente|basta|annulla|lascia stare)\b"#) { return A("chiudi") }
        // quello che a voce non fa: porta lì e basta
        if Self.c(f, #"\b(elimina|cancella|togli)\b"#) { return A("elimina", dopo(#"(?:elimina|cancella|togli)\s+(.+)$"#)) }
        if Self.c(f, #"\bpubblica\b"#) { return A("pubblica") }
        if Self.c(f, #"\bvacanz"#) { return A("vacanza") }
        if Self.c(f, #"\b(compra|comprare|acquista|cambia il prezzo|metti il prezzo)\b"#) {
            return A("compra", dopo(#"(?:compra|comprare|acquista)\s+(.+)$"#))
        }
        // ovunque
        if Self.c(f, #"^(indietro|torna indietro)$"#) { return A("indietro") }
        // Foto
        if Self.c(f, #"^(scatta|fai una foto|foto al disco)\b"#) { return A("scatta") }
        if Self.c(f, #"^(registra|rec|avvia il rec)\b"#) { return A("registra") }
        if Self.c(f, #"^(ferma|stop)( il rec| la registrazione)?$"#) { return A("ferma") }
        // Bozze
        if Self.c(f, #"quant[ei] bozz"#) { return A("quante_bozze") }
        // Inventario
        if let m = Self.trova(f, #"^dov[’' ]?(?:è|e|sta|stanno)\s+(.+)$"#) { return A("dove", O(Self.senzaArticolo(m[1]))) }
        if Self.c(f, #"quanti dischi (ho )?in vendita"#) { return A("quanti_in_vendita") }
        if let m = Self.trova(f, #"^(?:cerca|trova)\s+(.+?)\s+(?:in|nell[’']?)\s*inventario$"#) { return A("cerca_inventario", O(m[1])) }
        // Ordini
        if Self.c(f, #"(ordini )?da spedire"#) { return A("da_spedire") }
        if Self.c(f, #"quanto ho incassato|incassat"#) { return A("incassato") }
        // Cerca
        if Self.c(f, #"carrello"#) { return A("carrello") }
        if let m = Self.trova(f, #"^(?:fai )?(?:digging|scava)\s+(.+)$"#) { return A("digging", O(m[1])) }
        // Collection (prima di «cerca X» generico)
        if Self.c(f, #"(quanto vale|valore|vale)"#) && Self.c(f, #"(collezion|collection)"#) { return A("valore_collezione") }
        if let m = Self.trova(f, #"^(?:cerca|trova)\s+(.+?)\s+(?:in|nella)\s+(?:mia\s+)?(?:collezione|collection)$"#) {
            return A("cerca_collezione", O(m[1]))
        }
        if let m = Self.trova(f, #"^(?:cerca(?:mi)?|trova(?:mi)?)\s+(?!(?:i |il |dei |un )?negoz)(.+)$"#) {
            return A("cerca", O(Self.senzaArticolo(m[1])))
        }
        // Chat
        if let m = Self.trova(f, #"^(?:scrivi|manda un messaggio|apri la chat)\s+(?:a|con)\s+(.+)$"#) { return A("scrivi_a", O(m[1])) }
        if Self.c(f, #"(messaggi )?non lett"#) { return A("non_letti") }
        // le sezioni (Negozi, Orecchio e BPM non ci sono ancora nell'app)
        let sezioni: [(String, String)] = [
            ("bozze", #"bozz"#), ("inventario", #"(inventario|magazzino|in vendita)"#), ("ordini", #"(ordin|spedi|incass)"#),
            ("collection", #"(collezion|collection)"#), ("chat", #"(chat|messagg)"#), ("settings", #"(impostazion|settings|piano|abbonament)"#),
            ("pagina", #"\b(page|profilo|mia pagina)\b"#),
            ("foto", #"(foto|fotocamera|scatt|riconosc)"#), ("cerca", #"(cerca|ricerca)"#),
        ]
        if let s = sezioni.first(where: { Self.c(f, $0.1) }) { return A("apri", sezione: s.0) }
        return nil
    }

    // MARK: Fare

    private func fai(_ a: Azione) {
        let t = a.testo.trimmingCharacters(in: .whitespaces)
        switch a.azione {
        case "chiudi":
            rispondi("Va bene.", chiudiDopo: 0.7)
        case "elimina":
            vai(2)
            if !t.isEmpty { manda(.cercaInventario, 2, t) }
            rispondi("Eliminare lo fai tu: ti porto al disco.")
        case "pubblica":
            vai(1)
            rispondi("Pubblicare lo fai tu: ecco le bozze.")
        case "vacanza":
            vai(6)
            rispondi("La Vacanza la attivi tu, da qui.")
        case "compra":
            vai(4)
            if !t.isEmpty { manda(.cerca, 4, t) }
            rispondi("Questo lo fai tu: ti porto lì.")
        case "indietro":
            manda(.indietro, tab, "", scade: 0.4, altrimenti: "Sei già alla pagina principale.")
        case "scatta":
            vai(0)
            manda(.scatta, 0, "", scade: 8)
            rispondi("Scatto.")
        case "registra":
            vai(0)
            manda(.registra, 0, "", scade: 8)
            rispondi("Registro.")
        case "ferma":
            if tab == 0 { manda(.ferma, 0, "", scade: 2) }
            rispondi("Fermo.")
        case "quante_bozze":
            vai(1)
            manda(.quanteBozze, 1, "", altrimenti: "Non riesco a leggere le bozze adesso.")
        case "dove" where !t.isEmpty:
            vai(2)
            manda(.dove, 2, t, altrimenti: "Non riesco a leggere l’Inventario adesso.")
        case "quanti_in_vendita":
            vai(2)
            manda(.quantiInVendita, 2, "", altrimenti: "Non riesco a leggere l’Inventario adesso.")
        case "cerca_inventario" where !t.isEmpty:
            vai(2)
            manda(.cercaInventario, 2, t)
            rispondi("Cerco \(t) nell’Inventario.")
        case "da_spedire":
            vai(3)
            manda(.daSpedire, 3, "", altrimenti: "Non riesco a leggere gli ordini adesso.")
        case "incassato":
            vai(3)
            manda(.incassato, 3, "", altrimenti: "Non riesco a leggere gli ordini adesso.")
        case "carrello":
            vai(4)
            manda(.carrello, 4, "")
            rispondi("Il tuo carrello.")
        case "digging" where !t.isEmpty:
            vai(4)
            manda(.digging, 4, t, scade: 20)
            rispondi("Digging: \(t).")
        case "valore_collezione":
            vai(7)
            manda(.valore, 7, "", altrimenti: "Non riesco a leggere il valore della collezione adesso.")
        case "cerca_collezione" where !t.isEmpty:
            vai(7)
            manda(.cercaCollezione, 7, t)
            rispondi("Cerco \(t) nella tua collezione.")
        case "cerca" where !t.isEmpty:
            vai(4)
            manda(.cerca, 4, t)
            rispondi("Cerco \(t) su Discogs.")
        case "scrivi_a" where !t.isEmpty:
            vai(5)
            manda(.scriviA, 5, t, altrimenti: "Non trovo \(t) tra gli utenti.")
        case "non_letti":
            vai(5)
            let n = ChatStore.shared.nonLetti
            rispondi(n == 0 ? "Nessun messaggio non letto." : (n == 1 ? "Hai 1 messaggio non letto." : "Hai \(n) messaggi non letti."))
        case "apri":
            if let k = Self.sezioniServer[a.sezione] {
                vai(k)
                rispondi(Self.nomi[k] + ".")
            } else {
                rispondi(Self.nonCapito, chiudiDopo: nil)
            }
        case "dove", "cerca_inventario":                    // senza il nome del disco: l'Inventario
            vai(2)
            rispondi("Inventario.")
        case "digging", "cerca":
            vai(4)
            rispondi("Cerca.")
        case "cerca_collezione":
            vai(7)
            rispondi("Collection.")
        case "scrivi_a":
            vai(5)
            rispondi("Chat.")
        default:                                            // "nessuna" (o un'azione che questa versione non ha)
            rispondi(a.risposta.isEmpty ? Self.nonCapito : a.risposta, chiudiDopo: nil)
        }
    }

    /// Cambia sezione (come toccare la sua icona in basso).
    private func vai(_ k: Int) {
        if tab != k { UserDefaults.standard.set(k, forKey: "selectedTab") }
    }

    /// Chiede una cosa alla sezione `sezione`. Se nessuno la fa entro `scade` secondi, si lascia perdere
    /// (e, se c'è, si dice `altrimenti`).
    private func manda(_ cosa: Cosa, _ sezione: Int, _ testo: String, scade: Double = 12, altrimenti: String? = nil) {
        let r = Richiesta(id: UUID(), sezione: sezione, cosa: cosa, testo: testo)
        richiesta = r
        scadenza?.cancel()
        scadenza = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(scade * 1000)))
            guard !Task.isCancelled, richiesta?.id == r.id else { return }
            richiesta = nil
            if let altrimenti { rispondi(altrimenti) }
        }
    }

    /// La sezione ha fatto la richiesta `r`.
    func fatto(_ r: Richiesta) {
        guard richiesta?.id == r.id else { return }
        richiesta = nil
        scadenza?.cancel()
    }

    /// La risposta: scritta e voce Apple; poi (se `chiudiDopo` non è nil) la finestra si chiude.
    func rispondi(_ t: String, chiudiDopo: Double? = 1.9) {
        risposta = t
        Voice.shared.diciApple(t)
        chiusura?.cancel()
        guard let attesa = chiudiDopo else { return }
        chiusura = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(attesa * 1000)))
            if !Task.isCancelled, !ascolta { chiudi() }
        }
    }

    // MARK: Haiku (le frasi che le regole non capiscono)

    private func chiediAHaiku(_ frase: String) async {
        guard let base = AppConfig.supabaseURL, let token = await Backend.shared.accessToken() else {
            stato = "FATTO"
            rispondi(Self.nonCapito, chiudiDopo: nil)
            return
        }
        var req = URLRequest(url: base.appendingPathComponent("functions/v1/vinyl"), timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(AppConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let qui = Self.sezioniQui.indices.contains(tab) ? Self.sezioniQui[tab] : ""
        let corpo: [String: Any] = ["frase": frase, "azioni": Self.azioniQui, "sezioni": Self.sezioniQui, "qui": qui]
        req.httpBody = try? JSONSerialization.data(withJSONObject: corpo)
        let esito = try? await URLSession.shared.data(for: req)
        guard detto == "«\(frase)»" else { return }        // nel frattempo è arrivata un'altra frase
        stato = "FATTO"
        guard let esito else { rispondi(Self.nonCapito, chiudiDopo: nil); return }
        let dati = esito.0
        let codice = (esito.1 as? HTTPURLResponse)?.statusCode ?? 0
        if codice == 402 { rispondi("Il tetto AI del mese è finito.", chiudiDopo: nil); return }
        guard codice == 200, let a = try? JSONDecoder().decode(Azione.self, from: dati) else {
            rispondi(Self.nonCapito, chiudiDopo: nil)
            return
        }
        fai(a)
    }
}

extension Vinyl.Azione {
    /// Dal server: i campi che mancano restano vuoti.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Chiavi.self)
        azione = try c.decodeIfPresent(String.self, forKey: .azione) ?? "nessuna"
        testo = try c.decodeIfPresent(String.self, forKey: .testo) ?? ""
        sezione = try c.decodeIfPresent(String.self, forKey: .sezione) ?? ""
        risposta = try c.decodeIfPresent(String.self, forKey: .risposta) ?? ""
    }

    private enum Chiavi: String, CodingKey { case azione, testo, sezione, risposta }
}

// MARK: - Le sezioni ascoltano V.I.N.Y.L.

@MainActor
private struct AscoltaVinyl<V: Equatable>: ViewModifier {
    let sezione: Int
    let quando: V
    let fai: @MainActor (Vinyl.Richiesta) -> Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: Vinyl.shared.richiesta, initial: true) { _, _ in prova() }
            .onChange(of: quando) { _, _ in prova() }
    }

    private func prova() {
        guard let r = Vinyl.shared.richiesta, r.sezione == sezione else { return }
        if fai(r) { Vinyl.shared.fatto(r) }
    }
}

extension View {
    /// V106 · La sezione `sezione` fa le richieste di V.I.N.Y.L. `fai` torna true quando l'ha fatta; se i dati non sono
    /// ancora pronti torna false e si riprova quando cambia `quando`.
    @MainActor
    func vinyl<V: Equatable>(_ sezione: Int, quando: V, fai: @escaping @MainActor (Vinyl.Richiesta) -> Bool) -> some View {
        modifier(AscoltaVinyl(sezione: sezione, quando: quando, fai: fai))
    }
}

// MARK: - La finestra (come nel mock-up)

/// Sopra la barra in basso: onda, V.I.N.Y.L. e il nome per esteso, lo stato, la frase, la risposta, le proposte,
/// il campo per scrivere e il microfono.
struct FinestraVinyl: View {
    private var v: Vinyl { Vinyl.shared }
    @State private var scritto = ""
    @FocusState private var scrivo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                OndaVinyl(attiva: v.ascolta)
                VStack(alignment: .leading, spacing: 2) {
                    Text("V.I.N.Y.L.").font(Theme.mono(15, .bold)).tracking(3).foregroundStyle(Theme.glow)
                        .shadow(color: Theme.glow.opacity(0.45), radius: 5)
                    Text("VISIONARY INDEPENDENT NEURAL YARD LABEL").font(Theme.mono(9, .semibold)).tracking(1)
                        .foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                    if !v.stato.isEmpty {
                        Text(v.stato).font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow).padding(.top, 3)
                    }
                }
            }
            if !v.detto.isEmpty {
                Text(v.detto).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            }
            if !v.risposta.isEmpty {
                Text(v.risposta).font(.system(size: 14)).foregroundStyle(Theme.muted).lineSpacing(2)
            }
            FlowLayout(spazio: 6) {
                ForEach(Vinyl.proposte, id: \.self) { p in
                    Button { Suoni.tocco(); v.esegui(p) } label: {
                        Text(p).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .overlay(Capsule().stroke(Theme.glow.opacity(0.4), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                TextField("Scrivi o tocca il microfono", text: $scritto)
                    .font(.system(size: 15)).foregroundStyle(.white)
                    .focused($scrivo)
                    .submitLabel(.go)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.glow.opacity(scrivo ? 0.6 : 0.25), lineWidth: 1))
                    .onSubmit {
                        let t = scritto
                        scritto = ""
                        scrivo = false
                        v.esegui(t)
                    }
                    .accessibilityLabel("Comando")
                Button { v.microfono() } label: {
                    Image(systemName: "mic").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.accent)
                        .frame(width: 40, height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(v.ascolta ? Theme.glow : Theme.glow.opacity(0.5), lineWidth: 1))
                        .shadow(color: Theme.glow.opacity(v.ascolta ? 0.55 : 0), radius: 6)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(v.ascolta ? "Smetti di ascoltare" : "Parla")
            }
        }
        .padding(14)
        .background(Color(red: 6 / 255, green: 12 / 255, blue: 7 / 255).opacity(0.94),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.glow.opacity(0.45), lineWidth: 1))
        .shadow(color: Theme.glow.opacity(0.18), radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comandi a voce")
        .onChange(of: v.aperta) { _, si in if !si { scritto = ""; scrivo = false } }
    }
}

/// Le cinque barrette dell'onda: ferme a 6 punti, mentre ascolta salgono e scendono (0,9 s, una dopo l'altra).
private struct OndaVinyl: View {
    let attiva: Bool
    @Environment(\.accessibilityReduceMotion) private var piano

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120, paused: !attiva || piano)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(Theme.glow)
                        .frame(width: 3, height: altezza(i, t))
                        .shadow(color: Theme.glow, radius: 3)
                }
            }
            .frame(height: 22)
        }
        .accessibilityHidden(true)
    }

    private func altezza(_ i: Int, _ t: Double) -> CGFloat {
        guard attiva else { return 6 }
        if piano { return 12 }
        let fase = (t - Double(i) * 0.12) / 0.9 * 2 * .pi
        return CGFloat(5 + 15 * (0.5 - 0.5 * cos(fase)))
    }
}

/// L'apertura della finestra: dalla barra in su (solo in altezza), come nel mock-up.
struct SchiacciaVinyl: ViewModifier {
    let y: CGFloat
    let o: Double
    func body(content: Content) -> some View {
        content.scaleEffect(x: 1, y: y, anchor: .bottom).opacity(o)
    }
}
