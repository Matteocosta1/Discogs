import AVFoundation
import UIKit

/// I suoni dell'interfaccia: V111, quelli di JARVIS di oggi (Mark XVI), più leggeri e con volumi vicini tra loro, con la
/// stessa logica di JARVIS (file in Resources/Suoni). Prima (V60) erano quelli di ottobre.
/// Lo stesso suono vuol dire sempre la stessa cosa, come nel mock-up approvato:
///   «tick»            un tocco: bottoni, «Chiudi», icone della barra in basso; nel REC un tick per ogni disco agganciato
///   «sezione»         la fotocamera si apre
///   «iconaavvio»      V78: ogni icona della barra che entra all'avvio, scelto da Alessandro
///   «dock»            le icone in alto (menu, carrello, grafico, «i»)
///   «apertura»        l'app si apre (mp3 scelto da Alessandro: resta quello di prima)
///   «scheda» → «olo»  qualcosa carica → è pronto (il primo sfuma quando parte il secondo):
///                     scatto → disco riconosciuto, Statistiche che contano → grafico disegnato
///   «chatcarica»      il testo che si stampa (Bozze, Magazzino, Settings, finestra Ascolto); sfuma con `chatPronta()`
///   «filovia»         qualcosa che si toglie: Elimina, Pubblica che svuota le Bozze, ordine annullato
///   «pronto»          il «fatto»: online su Discogs, Spedito, Pubblica finita, fine del REC
///   «filo»            qualcosa che arriva: un messaggio, un ordine
/// La ruota di Collection e Digging è muta: c'è già la vibrazione.
/// L'errore (non riconosciuto) è un doppio segnale basso generato al volo.
/// Si spengono in Settings › Suoni dell'interfaccia.
@MainActor
enum Suoni {
    static var attivi: Bool { UserDefaults.standard.object(forKey: "suoni") as? Bool ?? true }

    // MARK: - I suoni

    /// Un tocco.
    static func tocco() {
        ultimoTocco = Date()
        riproduci("tick", volume: 1.0)
    }
    private static var ultimoTocco = Date.distantPast
    /// Un'icona in basso che si carica all'avvio (V78: «iconaavvio»).
    static func icona() { riproduci("iconaavvio", volume: 0.6) }
    /// Il tocco su un'icona della barra in basso (V111: il click leggero dei bottoni).
    /// Se a cambiare sezione è un bottone che ha appena suonato (per esempio «Chat» in una Page) il click resta uno solo.
    static func sezione() {
        if Date().timeIntervalSince(ultimoTocco) > 0.15 { tocco() }
    }
    /// Le icone in alto.
    static func testa() { riproduci("dock", volume: 0.85) }
    /// «Chiudi» e le X: come un tocco, come in JARVIS (V111).
    static func chiudi() { tocco() }
    /// Arriva un messaggio o un ordine (V111).
    static func arrivo() { riproduci("filo", volume: 0.6) }
    /// L'app si apre (file «apertura»).
    static func apertura() { riproduci("apertura", volume: 0.8) }
    /// La fotocamera si apre.
    static func camera() { riproduci("sezione", volume: 1.0) }
    /// Il «fatto».
    static func fatto() { riproduci("pronto", volume: 0.37) }
    /// Qualcosa si toglie o si svuota.
    static func svuota() { riproduci("filovia", volume: 0.7) }

    /// Qualcosa carica («scheda»): sfuma quando arriva `schedaPronta()`.
    static func schedaApre() {
        guard attivi, let p = lettore("scheda", volume: 1.0) else { return }
        lettoreScheda?.stop()
        lettoreScheda = p
        p.play()
    }
    /// È pronto: il caricamento sfuma e parte «olo».
    static func schedaPronta() {
        guard attivi else { return }
        sfuma(lettoreScheda, 0.18)
        lettoreScheda = nil
        riproduci("olo", volume: 0.28)
    }
    /// V91 · La stampa delle liste (Bozze, Inventario, Cerca): il suono del caricamento si ripete finché serve e si chiude
    /// esattamente quando l'ultimo disco è stampato (sfuma negli ultimi 60 ms). Ogni stampa spegne solo il suo suono.
    static func stampa(_ secondi: Double) {
        fermaStampa()
        guard attivi, secondi > 0, let p = lettore("chatcarica", volume: 0.7) else { return }
        p.numberOfLoops = -1
        lettoreStampa = p
        let giro = giroStampa
        p.play()
        let sfumo = min(0.06, secondi / 3)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int((secondi - sfumo) * 1000)))
            guard giro == giroStampa, let q = lettoreStampa else { return }
            lettoreStampa = nil
            sfuma(q, sfumo)
        }
    }
    /// V91 · Si cambia sezione: il suono della stampa si spegne nell'istante del tocco (30 ms, solo per non fare «clic»).
    static func fermaStampa() {
        giroStampa += 1
        sfuma(lettoreStampa, 0.03)
        lettoreStampa = nil
    }

    /// Il testo che si stampa: sfuma con `chatPronta()`.
    static func chatCarica() {
        guard attivi, let p = lettore("chatcarica", volume: 0.7) else { return }
        lettoreChat?.stop()
        lettoreChat = p
        p.play()
    }
    static func chatPronta() {
        sfuma(lettoreChat, 0.25)
        lettoreChat = nil
    }

    // MARK: - I nomi di prima (chi li chiama non cambia: cambia solo il suono)

    static func avvio() { camera() }
    /// Dopo lo scatto, mentre cerca il disco.
    static func guardo() { schedaApre() }
    /// Disco riconosciuto.
    static func riconosciuto() { schedaPronta() }
    /// Si apre una scheda accessoria (scheda annuncio, Versioni).
    static func apri() { tocco() }
    static func click() { tocco() }
    /// Vendi / Bozza: parte l'annuncio.
    static func carica() { tocco() }
    /// L'annuncio è su Discogs.
    static func online() { fatto() }
    /// Pubblica tutto: tocco alla partenza, «fatto» alla fine.
    static func pubblico() { tocco() }
    static func fine() { fatto() }
    /// Spunte, − / + del prezzo, Seleziona.
    static func seleziona() { tocco() }
    /// Discogs rifiuta o non risponde.
    static func nego() { errore() }
    static func nuovoOrdine() { arrivo() }
    /// Statistiche: il caricamento lo fanno `schedaApre` / `schedaPronta`.
    static func elaboro() {}
    static func pronto() {}

    /// Non riconosciuto.
    static func errore() {
        guard attivi else { return }
        sfuma(lettoreScheda, 0.18)
        lettoreScheda = nil
        let dati = cacheErrore ?? generaErrore()
        cacheErrore = dati
        guard let p = try? AVAudioPlayer(data: dati) else { return }
        p.volume = 0.3
        tieni(p)
        p.play()
    }

    // MARK: - Lettori

    private static var lettoreScheda: AVAudioPlayer?
    private static var lettoreChat: AVAudioPlayer?
    private static var lettoreStampa: AVAudioPlayer?
    private static var giroStampa = 0
    private static var lettori: [AVAudioPlayer] = []
    private static var cacheErrore: Data?

    private static func sfuma(_ p: AVAudioPlayer?, _ secondi: TimeInterval) {
        guard let p, p.isPlaying else { return }
        p.setVolume(0, fadeDuration: secondi)
        DispatchQueue.main.asyncAfter(deadline: .now() + secondi + 0.02) { p.stop() }
    }

    // V110 · i tocchi: i lettori già pronti si riusano (prima ogni tocco riapriva il file del suono dal disco, sul filo
    // principale). Stessi suoni e stessi volumi; due tocchi vicini suonano ancora uno sopra l'altro, come prima.
    private static var file: [String: URL] = [:]
    private static var pronti: [String: [AVAudioPlayer]] = [:]
    private static let prontiMax = 4

    private static func indirizzo(_ nome: String) -> URL? {
        if let u = file[nome] { return u }
        let u = ["m4a", "mp3", "wav", "caf"].lazy.compactMap { Bundle.main.url(forResource: nome, withExtension: $0) }.first
        if let u { file[nome] = u }
        return u
    }

    /// All'avvio: i suoni dei tocchi più frequenti, già aperti prima del primo tocco.
    static func prepara() {
        guard attivi else { return }
        for nome in ["tick", "dock", "sezione"] where pronti[nome] == nil {
            guard let p = lettore(nome, volume: 1) else { continue }
            p.prepareToPlay()
            pronti[nome] = [p]
        }
    }

    private static func lettore(_ nome: String, volume: Float) -> AVAudioPlayer? {
        guard let url = indirizzo(nome), let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        // V91: la sessione audio la decide SessioneAudio (prima ogni tick la rimetteva «mescola», anche mentre suonava una traccia)
        p.volume = volume
        return p
    }

    private static func riproduci(_ nome: String, volume: Float) {
        guard attivi else { return }
        if let p = pronti[nome]?.first(where: { !$0.isPlaying }) {
            p.currentTime = 0
            p.volume = volume
            if p.play() { return }
            pronti[nome] = nil                      // iOS ha chiuso i lettori (servizi audio ripartiti): se ne aprono di nuovi
        }
        guard let p = lettore(nome, volume: volume) else { return }
        if (pronti[nome]?.count ?? 0) < prontiMax { pronti[nome, default: []].append(p) } else { tieni(p) }
        p.play()
    }

    private static func tieni(_ p: AVAudioPlayer) {
        lettori.removeAll { !$0.isPlaying }
        lettori.append(p)
    }

    /// Due toni bassi, morbidi (come «errore» in JARVIS), scritti come WAV in memoria.
    private static func generaErrore() -> Data {
        let freq = 44100.0
        let note: [(da: Double, a: Double, inizio: Double, durata: Double)] = [(240, 200, 0, 0.12), (240, 200, 0.16, 0.12)]
        let campioni = Int(freq * 0.31)
        var pcm = [Float](repeating: 0, count: campioni)
        for n in note {
            let da = Int(n.inizio * freq), lunghezza = Int(n.durata * freq)
            var fase = 0.0
            for k in 0..<lunghezza where da + k < campioni {
                let p = Double(k) / Double(lunghezza)
                fase += 2 * .pi * (n.da + (n.a - n.da) * p) / freq
                let inviluppo = min(1, p * 25) * pow(1 - p, 1.6)
                pcm[da + k] += Float((sin(fase) + 0.25 * sin(2 * fase)) * inviluppo * 0.45)
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let byte = UInt32(pcm.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + byte); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(byte)
        for v in pcm { u16(UInt16(bitPattern: Int16(max(-1, min(1, v)) * 32767))) }
        return d
    }
}
