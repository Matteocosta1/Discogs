import AVFoundation
import Foundation
import MusicKit
import Observation

/// ASCOLTA (V59): le tracce del disco appena riconosciuto.
/// Per ogni brano della tracklist Discogs cerca, in quest'ordine:
///   1. Apple Music, brano intero: solo se l'utente ha l'abbonamento (e MusicKit è attivo sull'app);
///   2. Apple, anteprima di 30 secondi: per tutti, gratis (la stessa che si sente su iTunes);
///   3. il video della scheda Discogs (YouTube), se qualcuno l'ha collegato a quel brano.
/// Se non c'è niente il brano resta in lista con "—": lo spazio del lettore non resta mai vuoto finché c'è qualcosa.
@MainActor
@Observable
final class Ascolto {
    static let shared = Ascolto()

    enum Fonte: Equatable { case intero, anteprima, video, nessuna }

    struct Brano: Identifiable, Equatable {
        let id: Int
        let posizione: String          // "A1"
        let titolo: String
        let durataTesto: String        // "9:22", dalla tracklist Discogs
        var appleID: String?           // id del brano nel catalogo Apple
        var anteprima: URL?            // 30 secondi
        var secondiApple: Double?
        var video: String?             // id YouTube del video Discogs
        var secondiVideo: Double?

        /// Il lato del vinile, dalla posizione ("B2" -> "B").
        var lato: String { posizione.first.map { $0.isLetter ? String($0).uppercased() : "" } ?? "" }
    }

    private(set) var releaseID: Int?
    /// V90 · La stampa da cui vengono le tracce: di solito è `releaseID`; con B è la principale dello stesso album.
    private var releaseTracce: Int?
    private(set) var titoloDisco = ""
    private(set) var artista = ""
    private(set) var copertina: URL?
    private(set) var brani: [Brano] = []
    private(set) var cercando = false
    private(set) var indice = 0
    private(set) var suona = false
    private(set) var tempo: Double = 0
    private(set) var durata: Double = 0
    private(set) var fonte: Fonte = .nessuna
    /// Il video che sta suonando adesso (lo mostra il lettore grande).
    private(set) var videoID: String?
    /// Comandi al lettore YouTube ("play", "pausa", "stop"): lo collega la vista del video.
    var comandoVideo: ((String) -> Void)?

    private var abbonato = false
    private var usatoApple = false
    private var lettore30: AVPlayer?
    private var orologio: Task<Void, Never>?

    private init() { ascoltaSistema() }

    // MARK: - V91 · Chiamate, Siri, sveglie e cuffie

    /// Suonava quando è arrivata la chiamata (o Siri, una sveglia…).
    private var suonavaPrima = false

    private func ascoltaSistema() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let tipo = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let opzioni = AVAudioSession.InterruptionOptions(rawValue: (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0)
            MainActor.assumeIsolated { self?.interruzione(tipo, riprendi: opzioni.contains(.shouldResume)) }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let motivo = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            // cuffie tolte, AirPods scollegate: in pausa (la musica non parte dall'altoparlante)
            MainActor.assumeIsolated { if motivo == .oldDeviceUnavailable { self?.pausaDalSistema() } }
        }
    }

    /// Chiamata, Siri, sveglia: in pausa; finita, riparte da sola solo se iOS dice che si può.
    private func interruzione(_ tipo: AVAudioSession.InterruptionType?, riprendi: Bool) {
        switch tipo {
        case .began:
            suonavaPrima = suona
            pausaDalSistema()
        case .ended:
            if suonavaPrima && riprendi && !suona {
                SessioneAudio.traccia()
                playPausa()
            }
            suonavaPrima = false
        default:
            break
        }
    }

    private func pausaDalSistema() {
        guard suona else { return }
        switch fonte {
        case .intero: ApplicationMusicPlayer.shared.pause()
        case .anteprima: lettore30?.pause()
        case .video: comandoVideo?("pausa")
        case .nessuna: break
        }
        suona = false
    }

    var corrente: Brano? { brani.indices.contains(indice) ? brani[indice] : nil }

    /// Da dove suonerà (o suona) un brano.
    func fonteDi(_ b: Brano) -> Fonte {
        if b.appleID != nil && abbonato { return .intero }
        if b.anteprima != nil { return .anteprima }
        if b.video != nil { return .video }
        return .nessuna
    }

    /// La fonte da scrivere sotto il lettore: quella in corso, o quella del brano scelto.
    var fonteMostrata: Fonte {
        if fonte != .nessuna { return fonte }
        return corrente.map { fonteDi($0) } ?? .nessuna
    }

    static func scritta(_ f: Fonte) -> String {
        switch f {
        case .intero: "APPLE MUSIC · BRANO INTERO"
        case .anteprima: "APPLE · ANTEPRIMA 30 S"
        case .video: "VIDEO DISCOGS · YOUTUBE"
        case .nessuna: "NON DISPONIBILE"
        }
    }

    static func breve(_ f: Fonte) -> String {
        switch f {
        case .intero: "APPLE"
        case .anteprima: "30 S"
        case .video: "VIDEO"
        case .nessuna: "—"
        }
    }

    // MARK: - Preparazione: tracklist, Apple, video

    /// Il disco riconosciuto è cambiato: nuova tracklist e nuove ricerche. Lo stesso disco: niente.
    /// V90 · `come`: le tracce di `r` per la stampa `come` (B: la stampa in lista è muta, si ascolta la principale).
    func prepara(_ r: Release, come: Int? = nil) async {
        let chiave = come ?? r.id
        guard chiave != releaseID || r.id != releaseTracce else { return }
        fermaRiproduzione()
        releaseID = chiave
        releaseTracce = r.id
        titoloDisco = r.title
        artista = r.artist.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression)
        let img = r.sortedImages.first
        copertina = (img?.uri150 ?? img?.uri).flatMap(URL.init(string:))
        indice = 0
        let tracce = (r.tracklist ?? []).filter { ($0.type_ ?? "track") == "track" && !($0.title ?? "").isEmpty }
        var lista: [Brano] = []
        for (n, t) in tracce.enumerated() {
            lista.append(Brano(id: n, posizione: t.position ?? "", titolo: t.title ?? "", durataTesto: t.duration ?? ""))
        }
        Self.abbinaVideo(&lista, videos: r.videos ?? [])
        brani = lista
        guard !lista.isEmpty else { return }
        cercando = true
        let canzoni = await Self.cercaSuApple(r, artista: artista)
        guard releaseID == chiave, releaseTracce == r.id else { return }      // nel frattempo è cambiato disco
        var conApple = brani
        Self.abbinaApple(&conApple, canzoni: canzoni)
        brani = conApple
        if MusicAuthorization.currentStatus == .authorized {
            abbonato = (try? await MusicSubscription.current)?.canPlayCatalogContent ?? false
        }
        cercando = false
    }

    /// Fine: il disco è stato deciso o la fotocamera si chiude.
    func chiudi() {
        fermaRiproduzione()
        releaseID = nil
        releaseTracce = nil
        brani = []
        copertina = nil
        cercando = false
    }

    /// V90 · Nessun brano ha qualcosa da suonare (né Apple né video): la stampa è muta.
    var muta: Bool { !brani.contains { fonteDi($0) != .nessuna } }

    // MARK: - Comandi

    func metti(_ i: Int) {
        guard brani.indices.contains(i) else { return }
        fermaRiproduzione()
        indice = i
        let b = brani[i], mio = giro
        Task { await avvia(b, giro: mio) }
    }

    /// V106 · Sceglie la traccia senza farla partire: parte con ▶ (Digging, niente autoplay).
    func scegli(_ i: Int) {
        guard brani.indices.contains(i) else { return }
        fermaRiproduzione()
        indice = i
    }

    func playPausa() {
        switch fonte {
        case .intero:
            let p = ApplicationMusicPlayer.shared
            if suona { p.pause(); suona = false } else { Task { try? await p.play() } }
        case .anteprima:
            guard let p = lettore30 else { return }
            if suona {
                p.pause()
            } else {
                if tempo >= durata - 0.5 { p.seek(to: .zero) }
                p.play()
            }
        case .video:
            comandoVideo?(suona ? "pausa" : "play")
        case .nessuna:
            metti(indice)
        }
    }

    func avanti() { if !brani.isEmpty { metti((indice + 1) % brani.count) } }
    func indietro() { if !brani.isEmpty { metti((indice + brani.count - 1) % brani.count) } }

    /// Il lettore YouTube racconta dov'è arrivato.
    func statoVideo(tempo t: Double, durata d: Double, suona s: Bool) {
        guard fonte == .video else { return }
        aggiorna(tempo: t, durata: d, suona: s)
    }

    /// Il lettore grande si è chiuso mentre c'era un video: il video si ferma (YouTube vuole che si veda).
    func videoChiuso(_ id: String) {
        guard fonte == .video, videoID == id else { return }      // solo se è ancora quel video
        comandoVideo = nil
        videoID = nil
        fonte = .nessuna
        suona = false
        tempo = 0
        durata = 0
    }

    // MARK: - Riproduzione

    /// V110 · Cresce ogni volta che il lettore si ferma o cambia traccia: quello che era partito prima e arriva dopo si butta
    /// (prima, chiudendo il lettore mentre Apple Music caricava, la canzone partiva lo stesso a lettore chiuso).
    @ObservationIgnored private var giro = 0
    /// Il giro dell'ultima canzone mandata ad Apple Music.
    @ObservationIgnored private var giroApple = -1

    private func avvia(_ b: Brano, giro mio: Int) async {
        if let id = b.appleID, await puoIntero(), mio == giro, await suonaIntero(id: id, brano: b, giro: mio) { return }
        guard mio == giro else { return }
        if let u = b.anteprima {
            suonaAnteprima(u)
        } else if let v = b.video {
            SessioneAudio.traccia()
            fonte = .video
            videoID = v
            durata = b.secondiVideo ?? 0
            tempo = 0
        } else {
            fonte = .nessuna
        }
    }

    /// Abbonamento Apple Music: la prima volta l'iPhone chiede il permesso.
    private func puoIntero() async -> Bool {
        var stato = MusicAuthorization.currentStatus
        if stato == .notDetermined { stato = await MusicAuthorization.request() }
        guard stato == .authorized else { abbonato = false; return false }
        let ok = (try? await MusicSubscription.current)?.canPlayCatalogContent ?? false
        abbonato = ok
        return ok
    }

    private func suonaIntero(id: String, brano b: Brano, giro mio: Int) async -> Bool {
        SessioneAudio.traccia()
        do {
            let richiesta = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
            guard let song = try await richiesta.response().items.first, mio == giro else { return false }
            let p = ApplicationMusicPlayer.shared
            giroApple = mio
            p.queue = ApplicationMusicPlayer.Queue(for: [song])
            try await p.play()
            guard mio == giro else {                    // fermata o cambiata mentre caricava: non deve suonare
                if giroApple == mio { p.stop() }
                return false
            }
            usatoApple = true
            fonte = .intero
            durata = song.duration ?? b.secondiApple ?? 0
            tempo = 0
            suona = true
            avviaOrologio()
            return true
        } catch {
            return false                    // MusicKit non attivo o brano non suonabile: si passa all'anteprima
        }
    }

    private func suonaAnteprima(_ u: URL) {
        SessioneAudio.traccia()                         // V91: parte una nostra traccia, la musica di fuori si ferma
        let p = AVPlayer(url: u)
        lettore30 = p
        p.play()
        fonte = .anteprima
        durata = 30
        tempo = 0
        suona = true
        avviaOrologio()
    }

    private func avviaOrologio() {
        orologio?.cancel()
        orologio = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.leggi()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func leggi() {
        switch fonte {
        case .intero:
            let p = ApplicationMusicPlayer.shared
            aggiorna(tempo: p.playbackTime, durata: nil, suona: p.state.playbackStatus == .playing)
        case .anteprima:
            guard let p = lettore30 else { return }
            aggiorna(tempo: p.currentTime().seconds, durata: p.currentItem?.duration.seconds, suona: p.timeControlStatus != .paused)
        case .video, .nessuna:
            break
        }
    }

    /// V110 · Si scrive solo quello che è cambiato: in pausa il lettore non fa ridisegnare niente (prima 4 volte al secondo).
    private func aggiorna(tempo t: Double, durata d: Double?, suona s: Bool) {
        if t.isFinite, t != tempo { tempo = t }
        if let d, d.isFinite, d > 0, d != durata { durata = d }
        if s != suona { suona = s }
    }

    private func fermaRiproduzione() {
        giro += 1
        orologio?.cancel()
        orologio = nil
        if usatoApple {
            ApplicationMusicPlayer.shared.stop()
            usatoApple = false
        }
        lettore30?.pause()
        lettore30 = nil
        if fonte == .video { comandoVideo?("stop") }
        videoID = nil
        fonte = .nessuna
        suona = false
        tempo = 0
        durata = 0
    }

    // MARK: - Ricerche e abbinamenti

    /// "So What (Live)" -> "so what"
    nonisolated static func norma(_ s: String) -> String {
        var t = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        t = t.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    nonisolated static func simili(_ a: String, _ b: String) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return !a.isEmpty && a == b }
        return a == b || a.contains(b) || b.contains(a)
    }

    /// Video YouTube della scheda: a ogni brano quello col titolo che lo contiene.
    nonisolated static func abbinaVideo(_ lista: inout [Brano], videos: [ReleaseVideo]) {
        var utili: [VideoUtile] = []
        for v in videos {
            guard let id = youtubeID(v.uri ?? "") else { continue }
            utili.append(VideoUtile(id: id, titolo: norma(v.title ?? ""), secondi: v.duration.map { Double($0) }))
        }
        for i in lista.indices {
            let t = norma(lista[i].titolo)
            guard t.count >= 3, let v = utili.first(where: { $0.titolo.contains(t) }) else { continue }
            lista[i].video = v.id
            lista[i].secondiVideo = v.secondi
        }
    }

    struct VideoUtile { var id: String; var titolo: String; var secondi: Double? }

    nonisolated static func youtubeID(_ uri: String) -> String? {
        guard let c = URLComponents(string: uri), let host = c.host?.lowercased() else { return nil }
        if host.contains("youtu.be") { return c.path.split(separator: "/").first.map(String.init) }
        guard host.contains("youtube") else { return nil }
        if let v = c.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty { return v }
        let parti = c.path.split(separator: "/")
        if let i = parti.firstIndex(where: { $0 == "embed" || $0 == "shorts" }), i + 1 < parti.count { return String(parti[i + 1]) }
        return nil
    }

    /// I brani Apple abbinati a quelli di Discogs: per titolo, oppure in ordine se il numero è lo stesso.
    nonisolated static func abbinaApple(_ lista: inout [Brano], canzoni: [VoceApple]) {
        guard !canzoni.isEmpty else { return }
        let ordinate = canzoni.sorted { ($0.discNumber ?? 1, $0.trackNumber ?? 0) < ($1.discNumber ?? 1, $1.trackNumber ?? 0) }
        var usate = Set<Int>()
        for i in lista.indices {
            let t = norma(lista[i].titolo)
            if let k = ordinate.indices.first(where: { !usate.contains($0) && simili(norma(ordinate[$0].trackName ?? ""), t) }) {
                usate.insert(k)
                applica(&lista[i], ordinate[k])
            }
        }
        // stessa quantità di brani e quasi nessun titolo abbinato: si va in ordine
        if usate.count < lista.count / 2, ordinate.count == lista.count {
            for i in lista.indices { applica(&lista[i], ordinate[i]) }
        }
    }

    nonisolated private static func applica(_ b: inout Brano, _ c: VoceApple) {
        b.appleID = c.trackId.map(String.init)
        b.anteprima = c.previewUrl.flatMap(URL.init(string:))
        b.secondiApple = c.trackTimeMillis.map { Double($0) / 1000 }
    }

    /// Una voce della ricerca Apple (iTunes Search API: gratis, senza account).
    struct VoceApple: Decodable, Sendable {
        var wrapperType: String?
        var kind: String?
        var collectionId: Int?
        var collectionName: String?
        var artistName: String?
        var trackId: Int?
        var trackName: String?
        var previewUrl: String?
        var trackTimeMillis: Int?
        var trackNumber: Int?
        var discNumber: Int?
    }

    private struct RispostaApple: Decodable { var results: [VoceApple] }

    /// L'album su Apple: prima col codice a barre (esatto), poi per artista e titolo.
    nonisolated static func cercaSuApple(_ r: Release, artista: String) async -> [VoceApple] {
        let paese = (Locale.current.region?.identifier ?? "IT").lowercased()
        if let upc = r.barcode {
            let canzoni = await brani(query: ["upc": upc, "entity": "song", "country": paese, "limit": "200"], percorso: "lookup")
            if !canzoni.isEmpty { return canzoni }
        }
        let album = await chiedi(percorso: "search", query: ["term": "\(artista) \(r.title)", "entity": "album",
                                                            "country": paese, "limit": "10"])
        let titolo = norma(r.title), chi = norma(artista)
        guard let scelto = album.first(where: { a in
            simili(norma(a.collectionName ?? ""), titolo) && (chi.isEmpty || simili(norma(a.artistName ?? ""), chi))
        }), let id = scelto.collectionId else { return [] }
        return await brani(query: ["id": String(id), "entity": "song", "country": paese, "limit": "200"], percorso: "lookup")
    }

    nonisolated private static func brani(query: [String: String], percorso: String) async -> [VoceApple] {
        await chiedi(percorso: percorso, query: query).filter { $0.wrapperType == "track" && ($0.kind ?? "song") == "song" }
    }

    nonisolated private static func chiedi(percorso: String, query: [String: String]) async -> [VoceApple] {
        var c = URLComponents(string: "https://itunes.apple.com/\(percorso)")!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        guard let risposta = try? await URLSession.shared.data(for: req),
              let r = try? JSONDecoder().decode(RispostaApple.self, from: risposta.0) else { return [] }
        return r.results
    }
}

/// V91 · Chi comanda l'audio (V92, deciso da Alessandro: entrando nell'app la musica di fuori si ferma).
///   · nell'app: l'audio è dell'app, la musica delle altre app si ferma (la ferma iOS);
///   · parte una nostra traccia (anteprima, brano intero, video): l'audio resta nostro;
///   · fuori dall'app: l'audio torna alle altre app (Musica di Apple riparte da sola; altre app, se lo fanno).
/// Le chiamate vincono sempre: lo decide iOS.
@MainActor
enum SessioneAudio {
    static func inApp() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
    }

    static func traccia() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setActive(true)
    }

    static func fuori() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
