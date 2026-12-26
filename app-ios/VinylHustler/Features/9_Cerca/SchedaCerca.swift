import AVFoundation
import SwiftData
import SwiftUI
import QuartzCore
import UIKit

// V79 — Cerca › la scheda del disco, Scansiona e Scava (come nel mock-up approvato).

extension VoceCerca {
    /// «Artista - Titolo (etichetta, paese, anno)» del riconoscimento → senza la parentesi finale.
    static func dalRiconoscimento(_ c: Candidate) -> VoceCerca {
        let nome = c.title.replacingOccurrences(of: #"\s*\([^()]*\)\s*$"#, with: "", options: .regularExpression)
        return VoceCerca(id: c.id, nome: nome, miniatura: c.coverURL)
    }
}

/// La Wantlist toccata da qui (Discogs non dice in una richiesta sola se un disco è già nella Wantlist).
enum WantlistLocale {
    static let chiave = "wantlistV79"
    static func contiene(_ id: Int) -> Bool { (UserDefaults.standard.array(forKey: chiave) as? [Int] ?? []).contains(id) }
    static func segna(_ id: Int, _ si: Bool) {
        var l = UserDefaults.standard.array(forKey: chiave) as? [Int] ?? []
        l.removeAll { $0 == id }
        if si { l.append(id) }
        UserDefaults.standard.set(l, forKey: chiave)
    }
}

// MARK: - La scheda del disco

struct SchedaCerca: View {
    let voce: VoceCerca
    @Environment(Seller.self) private var seller
    @Environment(\.dismiss) private var dismiss
    @State private var attuale = 0                 // la stampa scelta (release id)
    @State private var release: Release?
    @State private var versioni: [MasterVersion] = []
    @State private var inWantlist = false
    @State private var copieColl: [CopiaCollezione] = []   // V95: le copie di questa stampa nella collezione Discogs
    @State private var lavoroColl = false
    @State private var chiediColl = false                  // V95: già in collezione → «Aggiungi un'altra copia» o «Togli una copia»
    @State private var lavoro = false
    @State private var ascolta: BersaglioAscolto?
    @State private var copie = false                // V83: COPIE · N, la pagina di Discogs con tutte le copie in vendita
    @State private var condividi: DiscoColl?         // V96: Condividi, come in Collection (anche nella Chat di Vinyl Hustler)
    @State private var mandaInChat: DiscoColl?
    /// V91 · l'artista o l'etichetta toccati: la loro pagina (uguale per tutti e due).
    @State private var pagina: ArtistaTrovato?
    /// V93 · Sell a Copy: il disco nuovo da mettere in vendita (si apre la scheda annuncio, come dopo uno scatto in Foto).
    @State private var vendi: VenditaAperta?
    @State private var preparoVendita = false
    @State private var venduto: Disc?
    struct VenditaAperta: Identifiable { let id = UUID(); let disc: Disc }
    @Environment(\.modelContext) private var context
    private let prezzi = PrezziCerca.shared

    private var id: Int { attuale == 0 ? voce.id : attuale }
    private var copertina: URL? {
        let img = release?.sortedImages.first
        return (img?.uri ?? img?.uri150).flatMap(URL.init(string:)) ?? voce.copertina ?? voce.miniatura
    }
    private var artista: String {
        let a = release?.artist.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression) ?? ""
        return a.isEmpty ? voce.artista : a
    }
    private var titolo: String { release?.title ?? voce.album }
    private var meta: String {
        let anno = release?.year.map { String($0) } ?? voce.anno
        return [anno, release?.country ?? voce.paese, release?.formats?.first.map { f in ([f.name ?? ""] + (f.descriptions ?? []).prefix(2)).filter { !$0.isEmpty }.joined(separator: ", ") } ?? voce.formato]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// V96 · Il disco della scheda per il foglio Condividi (lo stesso di Collection: nome e link alla pagina Discogs).
    private var discoDaCondividere: DiscoColl {
        DiscoColl(id: id, releaseID: id, cartellaID: 0, cartella: "", artista: artista, titolo: titolo,
                  anno: release?.year, formato: voce.formato, etichetta: nomeEtichetta, genere: voce.genere, stile: "",
                  copertina: copertina, miniatura: voce.miniatura, aggiunto: nil, condizione: "")
    }

    private var nomeEtichetta: String { ArtistaTrovato.pulito(release?.labels?.first?.name ?? voce.etichetta) }
    /// V91 · l'artista e l'etichetta della stampa, da toccare (non «Various» né «Not On Label»: non hanno una pagina vera).
    private var paginaArtista: ArtistaTrovato? {
        guard let a = release?.artists?.first, let i = a.id, i > 0, a.name != "Various" else { return nil }
        return ArtistaTrovato(id: i, nome: ArtistaTrovato.pulito(a.name), foto: nil)
    }
    private var paginaEtichetta: ArtistaTrovato? {
        guard let l = release?.labels?.first, let i = l.id, i > 0, !l.name.hasPrefix("Not On Label") else { return nil }
        return ArtistaTrovato(id: i, nome: ArtistaTrovato.pulito(l.name), foto: nil, etichetta: true)
    }
    private var nome: String { artista.isEmpty ? titolo : "\(artista) – \(titolo)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        ImmagineRete(url: copertina) { Theme.panelHigh }
                            .frame(width: 112, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            if let a = paginaArtista {
                                Button { Suoni.tocco(); pagina = a } label: {
                                    Text(artista + " ›").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Apre la pagina dell'artista")
                            } else {
                                Text(artista).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Text(titolo).font(.system(size: 20, weight: .bold)).lineLimit(3)
                            Text(meta).font(.system(size: 12)).foregroundStyle(Theme.muted)
                            HStack(spacing: 0) {
                                if let e = paginaEtichetta {
                                    Button { Suoni.tocco(); pagina = e } label: {
                                        Text(nomeEtichetta + " ›").fontWeight(.semibold).foregroundStyle(Theme.accent).lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Apre la pagina dell'etichetta")
                                } else if !nomeEtichetta.isEmpty {
                                    Text(nomeEtichetta).lineLimit(1)
                                }
                                if !voce.genere.isEmpty { Text((nomeEtichetta.isEmpty ? "" : " · ") + voce.genere).lineLimit(1) }
                            }
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                    }
                    numeri
                    HStack(spacing: 6) {
                        // V93: «Sell a Copy» al posto di «Aggiungi al carrello» (come su Discogs): mettine in vendita una copia tua
                        // V95: tre tasti, con Collection (come «Add to Collection» su Discogs)
                        Button { Task { await sellACopy() } } label: {
                            tastoBordo(preparoVendita ? "Calcolo il prezzo…" : "Sell a Copy", acceso: false)
                        }
                        .buttonStyle(.plain)
                        .disabled(preparoVendita)
                        Button { Task { await wantlist() } } label: {
                            tastoBordo(inWantlist ? "In Wantlist ✓" : "Wantlist", acceso: inWantlist)
                        }
                        .buttonStyle(.plain)
                        .disabled(lavoro)
                        Button {
                            if copieColl.isEmpty { Task { await aggiungiColl() } } else { Suoni.testa(); chiediColl = true }
                        } label: {
                            tastoBordo(copieColl.count > 1 ? "In Collection · \(copieColl.count)" : (copieColl.isEmpty ? "Collection" : "In Collection ✓"),
                                       acceso: !copieColl.isEmpty)
                        }
                        .buttonStyle(.plain)
                        .disabled(lavoroColl)
                    }
                    // V96: sei riquadri uguali su due righe; sotto Ascolta · For Sale · Condividi
                    HStack(spacing: 6) {
                        GeometryReader { g in
                            Button {
                                let f = g.frame(in: .global)
                                apriFinestraAscolto(BersaglioAscolto(releaseID: id, titolo: nome, origine: CGPoint(x: f.midX, y: f.midY)), in: $ascolta)
                            } label: { tastoBordo("Ascolta", acceso: false) }
                            .buttonStyle(.plain)
                        }
                        .frame(height: 44)
                        // V84: For Sale prende il posto di «Compra su Discogs»: apre COPIE, tutte le copie in vendita dentro l'app
                        Button { Suoni.tocco(); copie = true } label: {
                            tastoBordo(prezzi.prezzo(id).map { "For Sale · \($0.inVendita)" } ?? "For Sale", acceso: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Apre tutte le copie in vendita")
                        Button { Suoni.tocco(); condividi = discoDaCondividere } label: {
                            tastoBordo("Condividi", acceso: false)
                        }
                        .buttonStyle(.plain)
                    }
                    if !versioni.isEmpty {
                        Text("VERSIONI · \(versioni.count)").font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
                            .padding(.top, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(versioni.enumerated()), id: \.element.id) { coppia in
                                rigaVersione(coppia.element, ultima: coppia.offset == versioni.count - 1)
                            }
                        }
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Text("Dati di Discogs. This application uses Discogs’ API but is not affiliated with, sponsored or endorsed by Discogs.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .sfondoHUD()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("DISCO").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Chiudi") { Suoni.chiudi(); dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .task(id: id) { await carica() }
            // V102: il riquadro di conferma dell'app (uguale ovunque e su ogni iOS)
            .conferma(copieColl.count > 1 ? "Hai \(copieColl.count) copie di questo disco nella collezione." : "Questo disco è già nella tua collezione.",
                      isPresented: $chiediColl,
                      tasti: [TastoConferma(titolo: "Aggiungi un'altra copia") { Task { await aggiungiColl() } },
                              TastoConferma(titolo: "Togli una copia", rosso: true) { Task { await togliColl() } }])
            .finestraAscolto($ascolta, seller: seller)
            .sheet(item: $condividi) { d in
                FoglioCondividi(disco: d) { mandaInChat = d }
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $mandaInChat) { d in
                ScegliChat(disco: d) { _ in Suoni.fatto(); UINotificationFeedbackGenerator().notificationOccurred(.success) }
            }
            .sheet(isPresented: $copie) {
                CopieView(releaseID: id, quante: prezzi.prezzo(id)?.inVendita, nome: nome)
            }
            .sheet(item: $pagina) { p in ArtistaView(artista: p).environment(seller) }
            // V93 · Sell a Copy: la scheda annuncio («Metti online» / «Salva in bozza»); chiusa senza pubblicare, il disco non resta
            .sheet(item: $vendi, onDismiss: lasciaVendita) { v in
                ListingEditor(target: .disc(v.disc)).environment(seller)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var numeri: some View {
        let p = prezzi.prezzo(id)
        return HStack(spacing: 6) {
            // V84: le voci di Discogs; For Sale ora è il tasto sotto, accanto ad Ascolta
            numero("FROM", p?.da.map { soldiIT($0, p?.valuta ?? seller.currency) } ?? (p == nil ? "…" : "—"), Theme.money)
            // V81: i termini di Discogs, nello stesso ordine della pagina del disco: Have, poi Want
            numero("HAVE", (release?.community?.have ?? voce.have).formatted(.number.locale(Locale(identifier: "it_IT"))), Theme.text)
            numero("WANT", (release?.community?.want ?? voce.want).formatted(.number.locale(Locale(identifier: "it_IT"))), Theme.text)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func numero(_ titolo: String, _ valore: String, _ colore: Color, titoloAcceso: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(titolo).font(Theme.mono(8.5, .bold)).tracking(1.1).foregroundStyle(titoloAcceso ? Theme.accent : Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(valore).font(.system(size: 15, weight: .bold)).foregroundStyle(colore).lineLimit(1).minimumScaleFactor(0.7)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tastoBordo(_ t: String, acceso: Bool) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold))
            .foregroundStyle(acceso ? Theme.money : Theme.accent)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(acceso ? Theme.military : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(acceso ? Color.clear : Theme.accent, lineWidth: 1.5))
            .contentShape(Rectangle())
    }

    private func rigaVersione(_ v: MasterVersion, ultima: Bool) -> some View {
        let scelta = v.id == id
        let p = prezzi.prezzo(v.id)
        let testo = [v.released ?? "", v.country ?? "", v.format ?? "", v.label ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            guard !scelta else { return }
            Suoni.tocco()
            attuale = v.id
        } label: {
            HStack(spacing: 10) {
                if scelta { Circle().fill(Theme.glow).frame(width: 7, height: 7) }
                Text(testo).font(.system(size: 14)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(PrezziCerca.testo(p)).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.money).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(scelta ? Theme.glow.opacity(0.08) : Color.clear)
            .overlay(alignment: .bottom) { if !ultima { Rectangle().fill(Theme.line).frame(height: 0.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task { await prezzi.carica(v.id, client: seller.client, valuta: seller.currency) }
    }

    private func carica() async {
        inWantlist = WantlistLocale.contiene(id)
        copieColl = []
        Task { await leggiColl() }
        async let p: Void = prezzi.carica(id, client: seller.client, valuta: seller.currency, bassa: false)
        let letta = await seller.scheda(id)
        if !Task.isCancelled { release = letta }        // V110: se intanto è stata scelta un'altra stampa, vale quella
        await p
        if Task.isCancelled { return }
        if versioni.isEmpty, let m = release?.masterId ?? voce.masterID, m > 0,
           let v = try? await seller.client.masterVersions(m) {
            versioni = v
        }
    }

    /// V93 · Sell a Copy: un disco nuovo per questa stampa, col prezzo calcolato come dopo uno scatto (suggerimento di Discogs
    /// per il grado, mercato e regole di Settings › Prezzi), poi la scheda annuncio. Grado di partenza VG+, si cambia nella scheda.
    private func sellACopy() async {
        Suoni.tocco()
        preparoVendita = true
        defer { preparoVendita = false }
        let d = Disc(lot: "Sell a Copy", photoFiles: [], media: .vgPlus, sleeve: .vgPlus)
        d.releaseID = id
        d.releaseTitle = nome
        d.method = "manuale"
        d.candidates = [Candidate(id: id, title: nome, coverURL: copertina?.absoluteString)]
        d.supportoRaw = Supporto.da(formato: release?.formatsText ?? voce.formato).rawValue
        context.insert(d)
        await seller.price(d)
        try? context.save()
        venduto = d
        vendi = VenditaAperta(disc: d)
    }

    /// La scheda annuncio si è chiusa: se il disco non è andato su Discogs (né in vendita né in bozza), non resta nell'app.
    private func lasciaVendita() {
        guard let d = venduto else { return }
        venduto = nil
        if d.listingID == nil { context.delete(d); try? context.save() }
    }

    /// V95 · Quante copie di questa stampa ci sono nella collezione (chiesto a Discogs).
    private func leggiColl() async {
        let r = id
        guard let c = try? await seller.client.copieInCollezione(seller.username, releaseID: r), r == id else { return }
        copieColl = c
    }

    /// V95 · «Add to Collection»: una copia in più (cartella Uncategorized, come su Discogs).
    private func aggiungiColl() async {
        lavoroColl = true
        defer { lavoroColl = false }
        do {
            let nuova = try await seller.client.aggiungiAllaCollezione(seller.username, releaseID: id)
            copieColl.append(nuova)                    // subito ✓, poi si riallinea con Discogs
            await leggiColl()
            Suoni.fatto(); UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            Suoni.nego()
        }
    }

    /// V95 · Toglie l'ultima copia aggiunta di questa stampa dalla collezione.
    private func togliColl() async {
        guard let c = copieColl.max(by: { $0.instanceId < $1.instanceId }) else { return }
        lavoroColl = true
        defer { lavoroColl = false }
        do {
            try await seller.client.togliDallaCollezione(seller.username, cartella: c.folderId, release: id, istanza: c.instanceId)
            copieColl.removeAll { $0.instanceId == c.instanceId }
            await leggiColl()
            Suoni.svuota()
        } catch {
            Suoni.nego()
        }
    }

    private func wantlist() async {
        lavoro = true
        defer { lavoro = false }
        let aggiungi = !inWantlist
        do {
            try await seller.client.wantlist(seller.username, releaseID: id, aggiungi: aggiungi)
            inWantlist = aggiungi
            WantlistLocale.segna(id, aggiungi)
            if aggiungi { Suoni.fatto(); UINotificationFeedbackGenerator().notificationOccurred(.success) } else { Suoni.svuota() }
        } catch {
            Suoni.nego()
        }
    }
}

// MARK: - Scansiona: fotografi un disco (anche in un negozio) e si apre la sua scheda con prezzo e copie su Discogs

struct ScansionaView: View {
    let trovato: (VoceCerca) -> Void
    @Environment(Seller.self) private var seller
    @Environment(\.dismiss) private var dismiss
    @State private var motore = MotoreOcchio()
    @State private var rec = RECVivo()
    @State private var pronto = false
    @State private var stato = "INQUADRA UN DISCO"
    @State private var lavoro = false
    @State private var preso = false
    @State private var lampo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("SCANSIONA").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                Spacer()
                Button { Suoni.chiudi(); motore.ferma(); dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .overlay(Circle().stroke(Theme.accent.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Chiudi")
            }
            ZStack {
                Color.black
                AnteprimaOcchio(motore: motore, rec: rec).opacity(pronto ? 1 : 0)
                angoli.allowsHitTesting(false)
                Color.white.opacity(lampo ? 0.85 : 0).allowsHitTesting(false)
            }
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(stato)
                .font(Theme.mono(11, .semibold)).tracking(2.5).foregroundStyle(Theme.accent)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.black.opacity(0.5), in: Capsule())
                .frame(maxWidth: .infinity)
            Button(action: scatta) {
                ZStack {
                    Circle().stroke(Theme.accent, lineWidth: 3).frame(width: 74, height: 74)
                    Circle().fill(Theme.accent).frame(width: 58, height: 58)
                    if lavoro { ProgressView().tint(.black) } else {
                        Image(systemName: "camera.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(Color.black)
                    }
                }
                .shadow(color: Theme.accent.opacity(0.6), radius: 10)
            }
            .buttonStyle(.plain)
            .disabled(!pronto || lavoro)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Scatta una foto")
            Text("Anche in un negozio: fotografi la copertina e vedi subito prezzo e copie su Discogs.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).padding(.top, 18)
        .background(Color(red: 0.043, green: 0.059, blue: 0.047).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { stato = "ACCESSO NEGATO · IMPOSTAZIONI › FOTOCAMERA"; return }
            let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in motore.avvia { c.resume(returning: $0) } }
            pronto = ok
            if !ok { stato = "FOTOCAMERA NON DISPONIBILE" }
        }
        .onDisappear { motore.ferma() }
    }

    /// I quattro angoli verdi: tenui mentre cerca, accesi sulla copertina quando la trova («LOCK»).
    private var angoli: some View {
        GeometryReader { g in
            let lato = preso ? min(g.size.width, g.size.height) * 0.62 : min(g.size.width, g.size.height) * 0.78
            let r = CGRect(x: (g.size.width - lato) / 2, y: (g.size.height - lato) / 2, width: lato, height: lato)
            Path { p in
                let b: CGFloat = 24
                let vertici: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(r.minX, r.minY, 1, 1), (r.maxX, r.minY, -1, 1),
                                                                      (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)]
                for (x, y, sx, sy) in vertici {
                    p.move(to: CGPoint(x: x, y: y + sy * b)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + sx * b, y: y))
                }
            }
            .stroke(Theme.glow.opacity(preso ? 1 : 0.45), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .shadow(color: Theme.glow.opacity(preso ? 0.8 : 0), radius: 6)
            .animation(.spring(duration: 0.35, bounce: 0.4), value: preso)
        }
    }

    private func scatta() {
        guard pronto, !lavoro else { return }
        Suoni.tocco()
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        withAnimation(.easeOut(duration: 0.06)) { lampo = true }
        withAnimation(.easeIn(duration: 0.45).delay(0.06)) { lampo = false }
        lavoro = true
        preso = false
        stato = "ANALISI"
        Suoni.schedaApre()
        motore.scatta { dati in
            DispatchQueue.global(qos: .userInitiated).async {
                let img = dati.flatMap { OcchioView.riduci($0) }.flatMap(UIImage.init(data:))
                Task { @MainActor in await riconosci(img) }
            }
        }
    }

    private func riconosci(_ img: UIImage?) async {
        guard let img else { lavoro = false; stato = "SCATTO NON RIUSCITO · RIPROVA"; Suoni.errore(); return }
        let conAI = await Backend.shared.accessToken() != nil
        let esito = await Recognizer(client: seller.client, ai: conAI ? AIService() : nil).scan([img], video: false)
        lavoro = false
        guard let c = esito.found.first?.candidates.first else {
            stato = "NON RICONOSCIUTO · RIPROVA"
            Suoni.errore()
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        let v = VoceCerca.dalRiconoscimento(c)
        preso = true
        stato = "● LOCK · " + (v.artista.isEmpty ? v.album : v.artista).uppercased()
        Suoni.schedaPronta()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        try? await Task.sleep(for: .milliseconds(900))
        motore.ferma()
        trovato(v)
    }
}

// MARK: - Scava (Digging): lo scaffale 3D della Collection; il disco al centro suona quando la fila si ferma

/// V105 · Il Digging gira sullo stesso scaffale 3D della Collection (costine, copertine, pizzico, orizzontale): la fila
/// parte con le copertine aperte; sotto restano nome, prezzo, traccia e i tasti ✕ / play / carrello del disco al centro.
/// Tocco su una copertina: la scheda del disco. Il carrello sta sul suo tasto.
struct ScavaView: View {
    /// V85: Digging continua da solo con le pagine dopo (tutte le uscite, non solo quelle già lette).
    @State private var voci: [VoceCerca]
    let totale: Int?
    let sorgente: SorgenteDigging?
    @State private var rifornisco = false
    @State private var fermo = false                // la pagina dopo non è arrivata (rete): la fila finisce qui
    @Environment(Seller.self) private var seller
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var altezza
    /// Il disco fermo al centro: quello che suona (cambia quando la fila si ferma, non mentre scorre).
    @State private var pos = 0
    @State private var scheda: VoceCerca?
    @State private var versioniDi: VoceCerca?            // V96: il carrello apre VERSIONI (si sceglie la stampa)
    @State private var leggo = true
    @State private var scaffale = ScaffaleScena()
    /// V107 · il disco uscito dalla fila (la sua pagina) e da dove è partito
    @State private var uscito: Uscito?
    @State private var condividiLink: Uscito?
    struct Uscito: Identifiable {
        let id = UUID()
        let voce: VoceCerca
        let da: CGRect
        let fila: FilaDisco
    }
    private let ascolto = Ascolto.shared
    private let carrello = Carrello.shared
    private let prezzi = PrezziCerca.shared
    private static let chi = "digging"

    init(voci: [VoceCerca], totale: Int? = nil, sorgente: SorgenteDigging? = nil) {
        _voci = State(initialValue: voci)
        self.totale = totale
        self.sorgente = sorgente
    }

    /// Quanti in tutto: quelli detti da Discogs, mai meno di quelli già in fila.
    private var quanti: Int { max(totale ?? voci.count, voci.count) }
    private var finiti: Bool { !rifornisco && (fermo || (sorgente?.finita ?? true)) }
    /// Cambia quando cambia il disco davanti (anche se arriva dopo, a fine fila).
    private var discoDavanti: Int { pos < voci.count ? voci[pos].id : 0 }
    /// Telefono girato: lo scaffale a tutta larghezza, sotto disco, traccia e tasti su una riga.
    private var largo: Bool { altezza == .compact }
    /// Il telefono può girare solo con il Digging a schermo e niente sopra.
    private var puoGirare: Bool { scheda == nil && versioniDi == nil && uscito == nil && !voci.isEmpty }
    /// Il disco di cui si leggono nome e prezzo: mentre la fila scorre quello che passa al centro, da ferma quello che suona.
    private var mostrato: Int {
        let k = scaffale.stato.fermo ? pos : scaffale.stato.foco
        return min(max(0, k), max(0, voci.count - 1))
    }

    /// V90 · Il video YouTube della traccia sta sopra lo scaffale, al centro (YouTube vuole che si veda): solo dopo ▶
    /// (V106) e finché il suo disco è quello al centro. Scorrendo via si chiude, e il video si ferma.
    private var videoMostrato: Bool {
        ascolto.fonte == .video && ascolto.videoID != nil && pos < voci.count && ascolto.releaseID == voci[pos].id
            && (scaffale.stato.fermo || scaffale.stato.foco == pos)
    }

    var body: some View {
        GeometryReader { g in
            let bordo: CGFloat = largo ? max(0, 16 - g.safeAreaInsets.leading) : 18
            VStack(spacing: largo ? 0 : 12) {
                HStack(spacing: 10) {
                    Text("DIGGING").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                    // V113: conto, nome, traccia e tasti sono viste loro: mentre la ruota corre si riscrivono solo queste righe,
                    // non tutta la pagina con lo sfoglio (come in Collection dalla V110)
                    VistaSua { Text(voci.isEmpty ? "" : "\(RigaCerca.numero(mostrato + 1)) / \(RigaCerca.numero(quanti))").font(Theme.mono(10)).tracking(1).foregroundStyle(Theme.muted) }
                    Spacer()
                    Button("Chiudi") { Suoni.chiudi(); ascolto.chiudi(); inVerticale { dismiss() } }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                .frame(minHeight: largo ? 30 : nil)
                if !voci.isEmpty {
                    zona
                        .padding(.horizontal, -bordo)                      // lo scaffale arriva ai bordi dello schermo
                        .padding(.bottom, largo ? 4 : 0)
                    if largo {
                        HStack(spacing: 22) {
                            VistaSua { info(voci[mostrato]) }
                            VistaSua { brano }.frame(maxWidth: 270)
                            VistaSua { comandi }
                        }
                    } else {
                        VistaSua { info(voci[mostrato]) }
                        VistaSua { brano }
                        VistaSua { comandi }
                    }
                } else if !finiti {
                    Spacer()
                    ProgressView().tint(Theme.accent)
                    Spacer()
                } else {
                    Spacer()
                    Text("FINITI").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                    Text("Hai sfogliato tutti i dischi").font(.system(size: 15)).foregroundStyle(Theme.muted)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, bordo)
            .padding(.top, largo ? 6 : 12)
            .padding(.bottom, largo ? max(0, 8 - g.safeAreaInsets.bottom) : 16)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay { if let u = uscito { pagina(u).id(u.id) } }
        .preferredColorScheme(.dark)
        .sheet(item: $condividiLink) { u in
            if let link = URL(string: "https://www.discogs.com/release/\(u.voce.id)") {
                FoglioLink(testo: u.voce.nome, link: link).presentationDetents([.medium, .large])
            }
        }
        .task {
            Suoni.chatCarica()
            try? await Task.sleep(for: .milliseconds(500))
            Suoni.chatPronta()
        }
        .task(id: discoDavanti) { await suonaDisco() }
        .task(id: discoDavanti) {
            // il prezzo solo del disco fermo al centro: scorrendo non parte una richiesta per ogni disco
            guard pos < voci.count else { return }
            await prezzi.carica(voci[pos].id, client: seller.client, valuta: seller.currency)
        }
        .task(id: pos) { await rifornisci() }
        .onAppear {
            scaffale.fermato = { k in if voci.indices.contains(k) { pos = k } }
            scaffale.metti(voci.map(\.perScaffale), copertine: true)
            scaffale.avvia()
        }
        .onDisappear {
            scaffale.ferma()
            scaffale.fermato = nil
            Orientamento.shared.libera(false, per: Self.chi)
            ascolto.chiudi()
        }
        .onChange(of: voci.count) { _, _ in scaffale.metti(voci.map(\.perScaffale), copertine: true) }
        .onChange(of: puoGirare, initial: true) { _, si in Orientamento.shared.libera(si, per: Self.chi) }
        .sheet(item: $scheda) { v in SchedaCerca(voce: v).environment(seller) }
        .sheet(item: $versioniDi) { v in VersioniSheet(voce: v).environment(seller) }
    }

    // MARK: Lo scaffale

    /// Lo scaffale 3D; sopra, al centro, il lettore ufficiale di YouTube quando la traccia è un video.
    private var zona: some View {
        TelaScaffale(scena: scaffale, margineTasto: 14) { id, da in
            guard let v = voci.first(where: { $0.id == id }) else { return }
            esce(v, da)
        }
        .overlay {
            GeometryReader { g in
                if videoMostrato, let id = ascolto.videoID {
                    // 16:9, mai meno di 200 di altezza (il minimo del lettore di YouTube)
                    let W = g.size.width, H = g.size.height
                    let hv = min(H - 8, max(200, (W - 36) * 9 / 16))
                    let wv = min(W - 36, hv * 16 / 9)
                    VideoYouTube(videoID: id, ascolto: ascolto).id(id)
                        .frame(width: wv, height: hv)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.65), radius: 18, y: 9)
                        .position(x: W / 2, y: H / 2)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: videoMostrato)
    }

    /// V107 · Il disco esce dalla fila con la sua pagina: Ascolta, Carrello, Condividi, Scheda (la scheda completa di prima).
    /// Con il telefono girato, prima l'app torna dritta.
    private func esce(_ v: VoceCerca, _ da: CGRect) {
        guard uscito == nil else { return }
        Suoni.tocco()
        if ascolto.fonte == .video, ascolto.suona { ascolto.playPausa() }      // il video non può suonare coperto (regola di YouTube)
        if largo {
            inVerticale {
                uscito = Uscito(voce: v, da: CGRect(x: 180, y: 300, width: 6, height: 150), fila: FilaDisco(scaffale, v.id))
                scaffale.esce(v.id)
            }
        } else {
            uscito = Uscito(voce: v, da: da, fila: FilaDisco(scaffale, v.id))
            scaffale.esce(v.id)
        }
    }

    private func pagina(_ u: Uscito) -> some View {
        let v = u.voce
        let p = prezzi.prezzo(v.id)
        let nota: String = p.map { $0.da == nil ? "" : "\($0.inVendita) in vendita" } ?? ""
        return DiscoFuori(copertina: v.copertina ?? v.miniatura, titolo: v.album, artista: v.artista, etichetta: v.etichetta,
                          prezzo: PrezziCerca.testo(p), nota: nota,
                          disco: [("Etichetta", v.etichetta), ("Uscita", v.anno), ("Formato", v.formato), ("Genere", v.genere),
                                  ("Have · Want", "\(RigaCerca.numero(v.have)) · \(RigaCerca.numero(v.want))")],
                          stampa: [("Etichetta", v.etichetta), ("Paese", v.paese), ("Uscita", v.anno), ("Formato", v.formato)],
                          tasti: [TastoFuori(nome: "Ascolta") { _ in
                                      Suoni.tocco()
                                      chiudiPagina()
                                      if let k = voci.firstIndex(where: { $0.id == v.id }) {
                                          if pos != k { pos = k } else { ascolto.playPausa() }
                                      }
                                  },
                                  TastoFuori(nome: carrello.contiene(v.id) ? "Nel carrello" : "Carrello", acceso: carrello.contiene(v.id)) { _ in
                                      Suoni.tocco()
                                      if v.masterID != nil { chiudiPagina(); versioniDi = v; return }      // con più stampe si sceglie quale
                                      if !carrello.contiene(v.id) {
                                          carrello.metti(v, prezzo: prezzi.prezzo(v.id), valuta: seller.currency)
                                          UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                      }
                                  },
                                  TastoFuori(nome: "Condividi") { _ in Suoni.tocco(); condividiLink = u },
                                  TastoFuori(nome: "Scheda") { _ in Suoni.tocco(); chiudiPagina(); scheda = v }],
                          da: u.da,
                          fila: u.fila,
                          chiudi: { chiudiPagina() })
    }

    private func chiudiPagina() {
        uscito = nil
        scaffale.esce(nil)
    }

    /// Scheda, stampe e uscita si aprono in verticale: se il telefono è girato, prima l'app torna dritta.
    private func inVerticale(_ poi: @escaping () -> Void) {
        guard largo else { poi(); return }
        Orientamento.shared.libera(false, per: Self.chi)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            poi()
        }
    }

    /// Nel carrello (dal suo tasto), poi la prossima.
    private func nelCarrello() {
        let k = mostrato
        guard voci.indices.contains(k) else { return }
        let v = voci[k]
        Suoni.tocco()
        // V96: con più stampe si sceglie quale in VERSIONI
        if v.masterID != nil {
            inVerticale { versioniDi = v }
            return
        }
        if !carrello.contiene(v.id) {
            carrello.metti(v, prezzo: prezzi.prezzo(v.id), valuta: seller.currency)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        if k < voci.count - 1 { scaffale.porta(k + 1) }
    }

    /// ✕: la prossima.
    private func salta() {
        Suoni.tocco()
        let k = mostrato
        if k < voci.count - 1 { scaffale.porta(k + 1) }
    }

    private func info(_ v: VoceCerca) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(v.nome).font(.system(size: largo ? 18 : 20, weight: .bold)).lineLimit(1)
                .onTapGesture { if let s = scaffale.centrale(), s.id == v.id { esce(v, s.riquadro) } }   // V107: il disco al centro esce dal suo nome
            Text(v.meta).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
            let p = prezzi.prezzo(v.id)
            (Text(PrezziCerca.testo(p)).foregroundColor(Theme.money).fontWeight(.bold)
                + Text((p.map { $0.da == nil ? "" : " · \($0.inVendita) in vendita" } ?? "") + (carrello.contiene(v.id) ? " · nel carrello" : "")))
                .font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var brano: some View {
        VStack(spacing: 6) {
            HStack {
                Text(ascolto.corrente.map { "\($0.posizione) · \($0.titolo.uppercased())" } ?? (ascolto.cercando || leggo ? "CERCO LE TRACCE…" : "NESSUNA TRACCIA"))
                    .lineLimit(1)
                Spacer()
                if ascolto.durata > 0 { Text("\(LettoreGrande.mmss(ascolto.tempo)) / \(LettoreGrande.mmss(ascolto.durata))").monospacedDigit() }
            }
            .font(Theme.mono(11)).tracking(1).foregroundStyle(Theme.glow)
            GeometryReader { g in
                let f = ascolto.durata > 0 ? min(1, max(0, ascolto.tempo / ascolto.durata)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.glow.opacity(0.15))
                    Capsule().fill(Theme.glow).frame(width: g.size.width * CGFloat(f)).shadow(color: Theme.glow.opacity(0.8), radius: 4)
                }
            }
            .frame(height: 4)
        }
    }

    private var comandi: some View {
        HStack(spacing: largo ? 18 : 30) {
            tondo("xmark", "Salta") { salta() }
            Button { Suoni.tocco(); ascolto.playPausa() } label: {
                Image(systemName: ascolto.suona ? "pause.fill" : "play.fill").font(.system(size: 24, weight: .bold)).foregroundStyle(Color.black)
                    .frame(width: 68, height: 68).background(Theme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ascolto.suona ? "Pausa" : "Riproduci")
            tondo("cart.badge.plus", "Nel carrello") { nelCarrello() }
        }
    }

    private func tondo(_ simbolo: String, _ nome: String, _ azione: @escaping () -> Void) -> some View {
        Button(action: azione) {
            Image(systemName: simbolo).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 58, height: 58)
                .overlay(Circle().stroke(Theme.accent.opacity(0.45), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nome)
    }

    /// Quando mancano pochi dischi alla fine della fila, legge la pagina dopo.
    private func rifornisci() async {
        guard pos >= voci.count - 3, !rifornisco, let s = sorgente, !s.finita else { return }
        rifornisco = true
        defer { rifornisco = false }
        // V110: la pagina dopo si legge fino in fondo anche se intanto si gira la ruota (prima ogni disco che passava annullava la
        // richiesta e la rifaceva da capo)
        while pos >= voci.count - 3, !s.finita {
            let gia = voci
            let nuove = await Task { await s.altre(dopo: gia) }.value
            if nuove.isEmpty {
                if !s.finita { fermo = true }
                return
            }
            fermo = false
            voci += nuove
        }
    }

    /// La copertina grande di una scheda letta (dalla pagina artista/etichetta arrivano solo quelle piccole).
    private static func grande(_ r: Release) -> URL? {
        r.sortedImages.first.flatMap { ($0.uri ?? $0.uri150).flatMap(URL.init(string:)) }
    }

    /// V106: la prima traccia che si può ascoltare è pronta, ma parte solo con ▶ (niente autoplay).
    private func suonaDisco() async {
        guard pos < voci.count else { ascolto.chiudi(); return }
        let id = voci[pos].id
        leggo = true
        defer { leggo = false }
        guard let r = await seller.scheda(id), !Task.isCancelled else { return }
        if let u = Self.grande(r) { scaffale.migliora(id, u) }          // V91: la copertina grande, appena letta
        // V91: la scheda del disco dopo, già pronta quando arriva al centro (copertina grande; la richiesta è la stessa che
        // partirebbe arrivandoci, solo un po' prima)
        if pos + 1 < voci.count {
            let dopo = voci[pos + 1].id
            Task { if let s = await seller.scheda(dopo), let u = Self.grande(s) { scaffale.migliora(dopo, u) } }
        }
        await seller.preparaAscolto(r)                  // V90 · B: se la stampa è muta, le tracce della principale
        guard !Task.isCancelled, ascolto.releaseID == id else { return }
        if let i = ascolto.brani.firstIndex(where: { ascolto.fonteDi($0) != .nessuna }) { ascolto.scegli(i) }
    }
}

/// Una parte di pagina che si aggiorna da sola: quello che legge mentre si disegna rifà lei, non la pagina che la contiene.
struct VistaSua<Contenuto: View>: View {
    @ViewBuilder let fai: () -> Contenuto
    var body: some View { fai() }
}

extension VoceCerca {
    var perScaffale: DiscoScaffale {
        DiscoScaffale(id: id, artista: artista, titolo: album, etichetta: etichetta, formato: formato, copertina: copertina ?? miniatura)
    }
}
