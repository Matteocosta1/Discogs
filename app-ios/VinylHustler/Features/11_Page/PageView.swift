import PhotosUI
import SwiftUI
import UIKit

// V108 · PAGE — la pagina personale, come nel mock-up approvato: in alto il tondo con la sigla, «@nome», quello che hai
// scritto di te su Discogs e i collegamenti; sotto l'indirizzo della pagina; poi le schede con i numeri (Muro, Dischi,
// Liste, Wantlist), che restano ferme in alto mentre scorri.
//   Muro: fino a 15 dischi scelti (il primo grande), poi «Ultimi arrivi».
//   Dischi: tutta la Collection. Liste: le cartelle della Collection. Wantlist: i dischi che cerchi.
// Toccando una copertina il disco esce come nel Digging (Ascolta, Carrello, Condividi, Scheda).
// V109: come nella pagina di Plastic ci sono la foto, il testo e i collegamenti propri, le schede nell'ordine Muro, Liste,
// Dischi, Wantlist e, nella Page di un altro, «Segnala».
// «Gestisci» sceglie cosa si vede. La Page di un altro si apre dal suo nome in Chat: lì al posto di Gestisci c'è «Chat».

/// La sezione Page (la mia).
struct PageView: View {
    var body: some View { PaginaVista(altro: nil) }
}

struct PaginaVista: View {
    /// La Page di un altro utente (aperta dalla Chat).
    struct Altro {
        let id: UUID
        let nome: String
        let chiudi: () -> Void
    }

    /// Il disco uscito e da dove è partita la sua copertina, sullo schermo.
    struct Uscito: Identifiable {
        let id = UUID()
        let disco: DiscoColl
        let da: CGRect
    }

    enum Lettura {
        case leggo, pronta, privata
        case errore(String)
    }

    let altro: Altro?

    @Environment(Seller.self) private var seller
    @Environment(\.sezioneVisibile) private var visibile
    @State private var info: InfoTopic?
    @State private var scheda = "muro"
    @State private var lista: String?
    @State private var gestisci = false
    @State private var uscito: Uscito?
    @State private var ascolta: BersaglioAscolto?
    @State private var schedaDisco: VoceCerca?
    @State private var condividi: DiscoColl?
    @State private var mandaInChat: DiscoColl?
    @State private var avviso: String?
    @State private var altrui: DatiPagina?
    @State private var lettura = Lettura.leggo
    @State private var chiedoSegnala = false
    @State private var segnalata = false
    private let coll = CollezioneStore.shared
    private let store = PaginaStore.shared
    private let prezzi = PrezziCerca.shared
    private let carrello = Carrello.shared

    var body: some View {
        ZStack {
            if altro == nil {
                NavigationStack {
                    contenuto
                        .sfondoHUD()
                        .senzaTitolo("Page")
                        .titoloSezione("Page") { info = .page }
                        .sheet(item: $info) { InfoSheet(topic: $0) }
                }
            } else {
                VStack(spacing: 0) {
                    barraAltro
                    contenuto
                }
                .background(Theme.bg.ignoresSafeArea())
            }
            if let u = uscito {
                pagina(u)
                    .id(u.id)
                    .zIndex(2)
            }
            if let avviso {
                Text(avviso).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().stroke(Theme.glow.opacity(0.35), lineWidth: 1))
                    .padding(.horizontal, 16)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .finestraAscolto($ascolta, seller: seller)
        .sheet(item: $schedaDisco) { v in SchedaCerca(voce: v).environment(seller) }
        .sheet(item: $condividi) { d in
            FoglioCondividi(disco: d) { mandaInChat = d }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $mandaInChat) { d in ScegliChat(disco: d) { nome in mostra("Mandato in Chat a \(nome)") } }
        .sheet(isPresented: $gestisci) {
            GestisciPagina(nome: seller.username)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .task(id: visibile) {
            guard altro == nil else { return }
            guard visibile else {
                // uscendo dalla sezione il disco aperto si chiude e la pagina torna al Muro
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { uscito = nil; lista = nil; scheda = "muro" }
                return
            }
            if !coll.letta { await coll.carica(seller) }
            await store.carica(seller)
        }
        .task(id: altro?.id) {
            if let altro { await leggi(altro) }
        }
        .onChange(of: store.errore) { _, e in
            if let e, !gestisci { mostra(e); store.errore = nil }   // con Gestisci aperto si legge lì
        }
    }

    // MARK: Contenuto

    @ViewBuilder private var contenuto: some View {
        if let d = dati {
            PaginaCorpo(dati: d, scheda: $scheda, lista: $lista, nascosto: uscito?.disco.id,
                        apri: { disco, da in esce(disco, da) },
                        gestisci: {
                            Suoni.tocco()
                            Task { if await store.pronta() { gestisci = true } }
                        },
                        copia: copiaLink,
                        chat: { Suoni.tocco(); altro?.chiudi() })
        } else {
            attesa
        }
    }

    @ViewBuilder private var attesa: some View {
        VStack(spacing: 12) {
            Spacer()
            if altro != nil {
                switch lettura {
                case .privata:
                    Text("Questa Page non è pubblica.")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Si vede quando la persona la rende pubblica da Gestisci.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                case .errore(let e):
                    Text("Non riesco a leggere la Page: \(e)").font(.system(size: 14)).foregroundStyle(Theme.warn)
                default:
                    ProgressView("Leggo la Page…").tint(Theme.accent)
                }
            } else if let e = coll.errore, !coll.letta {
                Text(e).font(.system(size: 14)).foregroundStyle(Theme.warn)
            } else {
                ProgressView("Leggo la collezione…").tint(Theme.accent)
            }
            Spacer()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// In alto nella Page di un altro: «Chiudi», come nella conversazione.
    private var barraAltro: some View {
        HStack {
            Button("Chiudi") { Suoni.testa(); altro?.chiudi() }
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
            Spacer()
            if altrui != nil {
                Button("Segnala") { Suoni.tocco(); chiedoSegnala = true }
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .conferma("Segnalare questa Page?", messaggio: "La controlliamo noi. La persona non viene avvisata.",
                  isPresented: $chiedoSegnala,
                  tasti: [TastoConferma(titolo: "Segnala", rosso: true, azione: { segnala() })])
        .alert("Segnalazione inviata", isPresented: $segnalata) {} message: {
            Text("La controlliamo entro 24 ore; se serve l\u{2019}utente viene bloccato per tutti.")
        }
    }

    private func segnala() {
        guard let altro else { return }
        Task {
            if await ChatStore.shared.segnala(altro.id, motivo: "Page segnalata dall'app") { segnalata = true }
            else { mostra("Segnalazione non inviata: riprova.") }
        }
    }

    /// La pagina a schermo: la mia (dalla Collection e dalle scelte di Gestisci) o quella letta di un altro.
    private var dati: DatiPagina? {
        if altro != nil { return altrui }
        guard coll.letta else { return nil }
        let dischi = coll.dischi
        let u = seller.username
        let chat = ChatStore.shared.mioNome
        return DatiPagina(nome: u, sigla: PaginaStore.sigla(chat.isEmpty ? u : chat), foto: store.foto, bio: store.bio,
                          link: store.link(u, sito: store.sito, social: store.social, altri: store.linkMiei), mia: true, pubblico: store.pubblico,
                          dischi: dischi, muro: store.muroDi(dischi), tutti: store.tutti,
                          liste: store.listeVisibili(dischi), want: store.wantlistVisibile ? store.want : nil)
    }

    private func leggi(_ a: Altro) async {
        lettura = .leggo
        let riga: RigaAltrui
        switch await store.leggi(a.id) {
        case .pagina(let r): riga = r
        case .privata: lettura = .privata; return
        case .errore(let e): lettura = .errore(e); return
        }
        let c = seller.client, u = riga.discogs
        async let profilo = c.user(u)
        var dischi: [DiscoColl] = []
        var nota = ""
        do {
            dischi = try await c.collezione(u).map { CollezioneStore.disco($0, cartelle: [:], campoCondizione: nil) }
        } catch {
            nota = "La collezione di @\(u) non si può leggere: su Discogs può essere privata."
        }
        var want: [DiscoColl]?
        if riga.wantlist, let v = try? await c.wantlistDi(u) { want = PaginaStore.recenti(v.map { PaginaStore.daWant($0) }) }
        let p = try? await profilo
        let perID = Dictionary(dischi.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let muro = riga.muro.map { $0.compactMap { perID[$0] } } ?? Array(dischi.prefix(9))
        let liste = riga.liste.map { l in ListaPagina(nome: l.n, dischi: l.i.compactMap { perID[$0] }) }.filter { !$0.dischi.isEmpty }
        altrui = DatiPagina(nome: u, sigla: PaginaStore.sigla(riga.nome ?? u), foto: riga.foto,
                            bio: riga.bio ?? PaginaStore.pulita(p?.profile ?? ""),
                            link: store.link(u, sito: PaginaStore.indirizzo(p?.homePage), social: riga.social, altri: riga.link), mia: false, pubblico: true,
                            dischi: dischi, muro: muro, tutti: riga.tutti, liste: liste, want: want, avviso: nota)
        lettura = .pronta
    }

    // MARK: Il disco che esce

    private func esce(_ d: DiscoColl, _ da: CGRect) {
        guard uscito == nil else { return }
        Suoni.tocco()
        uscito = Uscito(disco: d, da: da)
    }

    private func voce(_ d: DiscoColl) -> VoceCerca {
        VoceCerca(id: d.releaseID, nome: d.nome, miniatura: (d.miniatura ?? d.copertina)?.absoluteString)
    }

    private func pagina(_ u: Uscito) -> some View {
        let d = u.disco
        let p = prezzi.prezzo(d.releaseID)
        let nota: String = p.map { $0.da == nil ? "" : "\($0.inVendita) in vendita" } ?? ""
        let nel = carrello.contiene(d.releaseID)
        let tasti: [TastoFuori] = [
            TastoFuori(nome: "Ascolta") { punto in
                apriFinestraAscolto(BersaglioAscolto(releaseID: d.releaseID, titolo: d.nome, origine: punto), in: $ascolta)
            },
            TastoFuori(nome: nel ? "Nel carrello" : "Carrello", acceso: nel) { _ in
                Suoni.tocco()
                if !carrello.contiene(d.releaseID) {
                    carrello.metti(voce(d), prezzo: prezzi.prezzo(d.releaseID), valuta: seller.currency)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            },
            TastoFuori(nome: "Condividi") { _ in Suoni.tocco(); condividi = d },
            TastoFuori(nome: "Scheda") { _ in Suoni.tocco(); uscito = nil; schedaDisco = voce(d) },
        ]
        let disco: [(String, String)] = [("Etichetta", d.etichetta), ("Uscita", d.annoTesto), ("Formato", d.formato), ("Genere", d.genere)]
        let stampa: [(String, String)] = [("Etichetta", d.etichetta), ("Uscita", d.annoTesto), ("Formato", d.formato), ("Stile", d.stile)]
        return DiscoFuori(copertina: d.copertina ?? d.miniatura, titolo: d.titolo, artista: d.artista, etichetta: d.etichetta,
                          prezzo: PrezziCerca.testo(p), nota: nota, disco: disco, stampa: stampa, tasti: tasti,
                          da: u.da, chiudi: { uscito = nil })
            .task { await prezzi.carica(d.releaseID, client: seller.client, valuta: seller.currency, bassa: false) }
    }

    // MARK: Attrezzi

    private func copiaLink() {
        Suoni.tocco()
        UIPasteboard.general.string = "https://vinylhustler.app/@\(seller.username)"
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        mostra("Link copiato: vinylhustler.app/@\(seller.username)")
    }

    private func mostra(_ testo: String) {
        withAnimation(.snappy) { avviso = testo }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation(.snappy) { if avviso == testo { avviso = nil } }
        }
    }
}

// MARK: - La pagina

struct PaginaCorpo: View {
    let dati: DatiPagina
    @Binding var scheda: String
    @Binding var lista: String?
    /// La copia uscita dalla pagina: la sua copertina nella griglia non si vede finché non torna.
    let nascosto: Int?
    let apri: (DiscoColl, CGRect) -> Void
    let gestisci: () -> Void
    let copia: () -> Void
    let chat: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var altoTesta: CGFloat = 220
    @State private var giu = false
    /// Quanto il sistema fa rientrare la pagina in alto (sotto la barra del titolo).
    @State private var rientro: CGFloat = 0
    @State private var posto = ScrollPosition(edge: .top)

    private struct Scheda: Identifiable {
        let id: String
        let nome: String
        let quanti: Int
    }

    private var schede: [Scheda] {
        var s = [Scheda(id: "muro", nome: "Muro", quanti: dati.muro.count)]
        if !dati.liste.isEmpty { s.append(Scheda(id: "liste", nome: "Liste", quanti: dati.liste.count)) }
        if dati.tutti { s.append(Scheda(id: "dischi", nome: "Dischi", quanti: dati.dischi.count)) }
        if let w = dati.want { s.append(Scheda(id: "want", nome: "Wantlist", quanti: w.count)) }
        return s
    }

    /// La scheda a schermo: se quella scelta non c'è più (tolta da Gestisci) si torna al Muro.
    private var attiva: String { schede.contains { $0.id == scheda } ? scheda : "muro" }

    var body: some View {
        GeometryReader { g in
            let largo = g.size.width
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    testa
                        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
                        .background(alignment: .top) { luce(largo) }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { altoTesta = $0 }
                    Section {
                        corpo(largo)
                        Text("Dati di Discogs. This application uses Discogs’ API but is not affiliated with, sponsored or endorsed by Discogs.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
                    } header: {
                        barraSchede
                    }
                }
            }
            .scrollPosition($posto)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > altoTesta - 4
            } action: { _, sotto in
                giu = sotto
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentInsets.top
            } action: { _, alto in
                rientro = alto
            }
        }
    }

    // MARK: In alto

    /// La luce dietro la testa prende il colore del primo disco del Muro.
    @ViewBuilder private func luce(_ largo: CGFloat) -> some View {
        if let primo = dati.muro.first, let u = primo.miniatura ?? primo.copertina {
            FotoRemota(url: u, lato: largo)
                .frame(width: largo, height: 330)
                .clipped()
                .overlay(Color.black.opacity(0.38))
                .saturation(1.35)
                .blur(radius: 46)
                .drawingGroup()                             // una figura sola, già sfocata: scorrendo non si ricalcola
                .scaleEffect(1.25)
                .opacity(0.55)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.25), .init(color: .clear, location: 0.88)],
                                     startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var testa: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                TondoPagina(foto: dati.foto, sigla: dati.sigla, lato: 86)
                    .shadow(color: .black.opacity(0.5), radius: 13, y: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        Text("@" + dati.nome)
                            .font(.system(size: 20, weight: .bold)).tracking(-0.3)
                            .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(dati.mia ? "Gestisci" : "Chat") { if dati.mia { gestisci() } else { chat() } }
                            .buttonStyle(PillolaPagina())
                    }
                    .frame(minHeight: 32)
                    if !dati.bio.isEmpty {
                        Text(dati.bio)
                            .font(.system(size: 14)).lineSpacing(2)
                            .foregroundStyle(Color.white.opacity(0.86))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout(spazio: 14, traRighe: 6) {
                        ForEach(dati.link) { l in
                            Button(l.nome) { openURL(l.url) }
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                                .buttonStyle(.plain)
                                .lineLimit(1)
                        }
                    }
                }
            }
            indirizzo
        }
    }

    @ViewBuilder private var indirizzo: some View {
        if dati.mia {
            HStack(spacing: 12) {
                Text(dati.pubblico ? "vinylhustler.app/@\(dati.nome)" : "Privato · lo vedi solo tu")
                    .font(Theme.mono(12.5, .medium)).foregroundStyle(Color(hex: 0xD6D6DA))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copia link", action: copia)
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 42)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Text("vinylhustler.app/@\(dati.nome)")
                .font(Theme.mono(11.5, .medium)).foregroundStyle(Theme.muted)
                .lineLimit(1)
        }
    }

    /// Le schede: il numero sopra, il nome sotto. Restano ferme in alto; da lì in giù hanno il fondo nero.
    private var barraSchede: some View {
        HStack(spacing: 0) {
            ForEach(schede) { s in
                let scelta = s.id == attiva
                Button {
                    guard !(scelta && lista == nil) else { return }
                    Suoni.tocco()
                    scheda = s.id
                    lista = nil
                    if giu { posto.scrollTo(y: altoTesta - rientro) }
                } label: {
                    VStack(spacing: 1) {
                        Text("\(s.quanti)")
                            .font(.system(size: 19, weight: .bold)).monospacedDigit()
                            .foregroundStyle(scelta ? Theme.glow : Color(hex: 0xC9C9CE))
                        Text(s.nome)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(scelta ? Theme.glow : Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8).padding(.bottom, 12)
                    .overlay(alignment: .bottom) {
                        GeometryReader { r in
                            Capsule().fill(Theme.glow)
                                .frame(width: r.size.width * 0.56, height: 2)
                                .scaleEffect(x: scelta ? 1 : 0, y: 1)
                                .frame(maxWidth: .infinity)
                        }
                        .frame(height: 2)
                        .padding(.bottom, 4)
                        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: scelta)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(s.nome), \(s.quanti)")
                .accessibilityAddTraits(scelta ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .background {
            Color.black
                .padding(.top, -160)
                .opacity(giu ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: giu)
        }
    }

    // MARK: Le schede

    @ViewBuilder private func corpo(_ largo: CGFloat) -> some View {
        let cella = max(40, ((largo - 36 - 16) / 3).rounded(.down))
        if !dati.avviso.isEmpty {
            vuoto(dati.avviso)
        } else {
            switch attiva {
            case "dischi":
                griglia(dati.dischi, cella)
            case "want":
                griglia(dati.want ?? [], cella)
            case "liste":
                if let nome = lista, let l = dati.liste.first(where: { $0.nome == nome }) {
                    unaLista(l, cella)
                } else {
                    liste(largo)
                }
            default:
                muro(cella)
            }
        }
    }

    private func vuoto(_ testo: String) -> some View {
        Text(testo)
            .font(.system(size: 14)).foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.vertical, 34)
    }

    /// Una copertina: toccandola il disco esce (parte da dove sta sullo schermo).
    private func copertina(_ d: DiscoColl, _ lato: CGFloat) -> some View {
        GeometryReader { g in
            Button {
                apri(d, g.frame(in: .global))
            } label: {
                FotoRemota(url: d.copertina ?? d.miniatura, lato: lato)
            }
            .buttonStyle(PremiCopertina())
        }
        .frame(width: lato, height: lato)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .opacity(nascosto == d.id ? 0 : 1)
        .accessibilityLabel(d.nome)
    }

    /// Il Muro: il primo disco grande (due colonne e due righe), gli altri a tre per riga; sotto, gli ultimi arrivi.
    @ViewBuilder private func muro(_ cella: CGFloat) -> some View {
        let m = dati.muro
        if m.isEmpty {
            vuoto(dati.mia ? "Il Muro è vuoto: scegli i dischi da Gestisci." : "Il Muro è vuoto.")
        } else {
            let grande = cella * 2 + 8
            let resto = Array(m.dropFirst(3))
            let righe = stride(from: 0, to: resto.count, by: 3).map { Array(resto[$0..<min($0 + 3, resto.count)]) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    copertina(m[0], grande)
                    VStack(spacing: 8) {
                        if m.count > 1 { copertina(m[1], cella) }
                        if m.count > 2 { copertina(m[2], cella) }
                    }
                    .frame(width: cella, height: grande, alignment: .top)
                }
                ForEach(righe.indices, id: \.self) { k in
                    HStack(spacing: 8) {
                        ForEach(righe[k]) { d in copertina(d, cella) }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        let arrivi = Array(dati.dischi.prefix(8))
        if !arrivi.isEmpty {
            Text("Ultimi arrivi")
                .font(.system(size: 19, weight: .bold)).tracking(-0.2).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 26).padding(.bottom, 10)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(arrivi) { d in
                        VStack(alignment: .leading, spacing: 1) {
                            copertina(d, 132)
                                .padding(.bottom, 6)
                            Text(d.titolo).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(d.artista).font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        .frame(width: 132, alignment: .leading)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private func griglia(_ dischi: [DiscoColl], _ cella: CGFloat) -> some View {
        if dischi.isEmpty {
            vuoto("Nessun disco.")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cella), spacing: 8), count: 3), spacing: 8) {
                ForEach(dischi) { d in copertina(d, cella) }
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
    }

    /// Le liste: un quadrato con le prime quattro copertine (una sola se sono meno di quattro), nome e quanti dischi.
    private func liste(_ largo: CGFloat) -> some View {
        let lato = max(60, ((largo - 36 - 14) / 2).rounded(.down))
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(lato), spacing: 14), count: 2), spacing: 20) {
            ForEach(dati.liste) { l in
                Button {
                    Suoni.tocco()
                    lista = l.nome
                    if giu { posto.scrollTo(y: altoTesta - rientro) }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        mosaico(l.dischi, lato)
                            .padding(.bottom, 8)
                        Text(l.nome).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(l.dischi.count == 1 ? "1 disco" : "\(l.dischi.count) dischi")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                    }
                    .frame(width: lato, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PremiCopertina())
            }
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }

    @ViewBuilder private func mosaico(_ dischi: [DiscoColl], _ lato: CGFloat) -> some View {
        Group {
            if dischi.count >= 4 {
                let m = ((lato - 2) / 2).rounded(.down)
                VStack(spacing: 2) {
                    HStack(spacing: 2) { tessera(dischi[0], m); tessera(dischi[1], m) }
                    HStack(spacing: 2) { tessera(dischi[2], m); tessera(dischi[3], m) }
                }
            } else if let primo = dischi.first {
                FotoRemota(url: primo.copertina ?? primo.miniatura, lato: lato)
            } else {
                Color(hex: 0x141416)
            }
        }
        .frame(width: lato, height: lato)
        .background(Color(hex: 0x141416))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func tessera(_ d: DiscoColl, _ lato: CGFloat) -> some View {
        FotoRemota(url: d.miniatura ?? d.copertina, lato: lato)
    }

    /// Una lista aperta: «‹ Nome  quanti» riporta alle liste.
    private func unaLista(_ l: ListaPagina, _ cella: CGFloat) -> some View {
        VStack(spacing: 0) {
            Button {
                Suoni.tocco()
                lista = nil
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("‹").font(.system(size: 24)).foregroundStyle(Theme.accent)
                    Text(l.nome).font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text("\(l.dischi.count)").font(.system(size: 14)).foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Torna alle liste")
            griglia(l.dischi, cella)
        }
    }
}

/// «Gestisci» e «Chat» accanto al nome: pillola col bordo verde.
struct PillolaPagina: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Color.black.opacity(0.35), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent, lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Una copertina sotto il dito si stringe appena.
struct PremiCopertina: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

// MARK: - Gestisci

/// Cosa si vede nella mia Page: pubblica o no, i dischi del Muro (al massimo 15), Dischi, le liste e la Wantlist.
struct GestisciPagina: View {
    let nome: String
    @Environment(\.dismiss) private var dismiss
    @State private var pieno = false
    @State private var scelta: PhotosPickerItem?
    private let store = PaginaStore.shared
    private let coll = CollezioneStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("GESTISCI").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                Spacer()
                Button("Fine") { Suoni.tocco(); dismiss() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 18).padding(.top, 14)
            GeometryReader { g in
                let lato = max(30, ((g.size.width - 36 - 16) / 5).rounded(.down))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        riga("Pubblico", store.pubblico ? "vinylhustler.app/@\(nome)" : "Lo vedi solo tu",
                             Binding(get: { store.pubblico }, set: { store.metti(pubblico: $0) }))
                        Text("PROFILO").font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
                            .padding(.top, 2)
                        profilo
                        Text(pieno ? "MURO · AL MASSIMO 15" : "MURO · \(muro.count) DI 15")
                            .font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(pieno ? Theme.warn : Theme.glow)
                            .padding(.top, 2)
                        scelta(lato)
                        Text("COSA SI VEDE").font(Theme.mono(10, .bold)).tracking(2).foregroundStyle(Theme.glow)
                            .padding(.top, 2)
                        VStack(spacing: 0) {
                            riga("Dischi", "\(coll.dischi.count) in Collection",
                                 Binding(get: { store.tutti }, set: { store.metti(tutti: $0) }))
                            ForEach(store.liste(coll.dischi)) { l in
                                riga(l.nome, l.dischi.count == 1 ? "1 disco" : "\(l.dischi.count) dischi",
                                     Binding(get: { !store.nascoste.contains(l.nome) }, set: { store.mostra(lista: l.nome, $0) }))
                            }
                            riga("Wantlist", store.want.count == 1 ? "1 disco" : "\(store.want.count) dischi",
                                 Binding(get: { store.wantlistVisibile }, set: { store.metti(wantlist: $0) }))
                        }
                    }
                    .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .onDisappear { store.errore = nil }
    }

    private var muro: [DiscoColl] { store.muroDi(coll.dischi) }

    // MARK: Profilo (V109)

    /// La foto, il testo, i quattro social e fino a cinque collegamenti. Si salva da solo mentre si scrive.
    private var profilo: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                TondoPagina(foto: store.foto, sigla: PaginaStore.sigla(ChatStore.shared.mioNome.isEmpty ? nome : ChatStore.shared.mioNome), lato: 56)
                    .opacity(store.caricoFoto ? 0.4 : 1)
                    .overlay { if store.caricoFoto { ProgressView().tint(Theme.accent) } }
                PhotosPicker(selection: $scelta, matching: .images) { Text(store.foto == nil ? "Scegli foto" : "Cambia foto") }
                    .buttonStyle(PillolaPagina())
                if store.foto != nil {
                    Button("Togli") { Suoni.tocco(); Task { await store.togliFoto() } }
                        .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.muted)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
            }
            .disabled(store.caricoFoto)
            .padding(.vertical, 8)
            .onChange(of: scelta) { _, nuova in
                guard let nuova else { return }
                scelta = nil
                Task {
                    if let dati = try? await nuova.loadTransferable(type: Data.self), let img = UIImage(data: dati) {
                        await store.metti(foto: img)
                    } else {
                        store.errore = "Questa foto non si apre."
                    }
                }
            }
            if let e = store.errore {
                Text(e).font(.system(size: 12.5)).foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
            }
            campo("Testo", store.bioDiscogs.isEmpty ? "Due righe su di te" : store.bioDiscogs, righe: 4,
                  Binding(get: { store.bioMia ?? "" }, set: { store.metti(bio: $0) }))
            ForEach(SocialPagina.allCases) { s in
                campo(s.nome, "nome", indirizzo: true,
                      Binding(get: { store.social[s.rawValue] ?? "" }, set: { store.metti(s, $0) }))
            }
            ForEach(0..<min(5, store.linkMiei.count + 1), id: \.self) { k in
                campo("Link", "sito.it", indirizzo: true,
                      Binding(get: { store.linkMiei.indices.contains(k) ? store.linkMiei[k] : "" }, set: { store.metti(link: k, $0) }))
            }
        }
    }

    private func campo(_ titolo: String, _ esempio: String, righe: Int = 1, indirizzo: Bool = false, _ testo: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(titolo).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: 84, alignment: .leading)
            TextField(titolo, text: testo, prompt: Text(esempio).foregroundStyle(Theme.muted.opacity(0.7)), axis: righe > 1 ? .vertical : .horizontal)
                .font(.system(size: 15)).foregroundStyle(Theme.text)
                .lineLimit(1...righe)
                .keyboardType(indirizzo ? .URL : .default)
                .textInputAutocapitalization(indirizzo ? .never : .sentences)
                .autocorrectionDisabled(indirizzo)
                .submitLabel(.done)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private func riga(_ titolo: String, _ sotto: String, _ acceso: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titolo).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(sotto).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle(titolo, isOn: acceso).labelsHidden().tint(Theme.accent)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    /// Tutta la Collection, cinque per riga: i dischi del Muro sono accesi, col numero del loro posto.
    private func scelta(_ lato: CGFloat) -> some View {
        let ordine = muro.map(\.id)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(lato), spacing: 4), count: 5), spacing: 4) {
            ForEach(coll.dischi) { d in
                let k = ordine.firstIndex(of: d.id)
                Button {
                    if store.inverti(muro: d.id, dischi: coll.dischi) {
                        Suoni.tocco()
                    } else {
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                        avvisaPieno()
                    }
                } label: {
                    FotoRemota(url: d.miniatura ?? d.copertina, lato: lato)
                        .opacity(k == nil ? 0.38 : 1)
                        .overlay { if k != nil { Rectangle().strokeBorder(Theme.glow, lineWidth: 2) } }
                        .overlay(alignment: .topTrailing) {
                            if let k {
                                Text("\(k + 1)")
                                    .font(Theme.mono(9, .bold)).foregroundStyle(Theme.glow)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(Color.black, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.glow, lineWidth: 1))
                                    .padding(3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.nome)
                .accessibilityAddTraits(k == nil ? [] : .isSelected)
            }
        }
    }

    private func avvisaPieno() {
        pieno = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            pieno = false
        }
    }
}
