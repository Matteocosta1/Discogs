import SwiftUI

/// Il titolo di una sezione con la (i) accanto: le spiegazioni stanno lì dentro,
/// così sotto le sezioni non c'è testo che occupa spazio.
struct InfoHeader: View {
    let title: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            // V76: verde come i titoli di Settings (continuità)
            Text(title.uppercased())
                .font(Theme.mono(11, .bold)).tracking(2)
                .foregroundStyle(Theme.glow)
                .shadow(color: Theme.glow.opacity(0.4), radius: 3)
            Button(action: action) {
                SimboloInfo(colore: Theme.accent)                      // V85: la stessa «i» della fotocamera
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Informazioni su \(title)")
            Spacer()
        }
        .textCase(nil)
    }
}

/// V93 · Il nome della sezione in alto a sinistra con la «i» subito accanto (come nel mock-up):
/// uguale in Foto, Bozze, Inventario, Ordini, Cerca, Collection, Chat e Settings.
struct TitoloSezione: View {
    let title: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(title.uppercased())
                .font(Theme.mono(10, .bold)).tracking(2)
                .foregroundStyle(Theme.glow)
                .lineLimit(1)
                .fixedSize()
            Button {
                Suoni.testa()
                action()
            } label: {
                SimboloInfo(colore: Theme.accent)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Come funziona \(title.capitalized)")
        }
    }
}

extension View {
    /// V93 · Il nome della sezione nella barra in alto, a sinistra (sulla riga delle icone), con la «i» accanto.
    /// Da iOS 26 senza la bolla di vetro dietro (è una scritta, non un tasto).
    func titoloSezione(_ nome: String, info: @escaping () -> Void) -> some View {
        modifier(TitoloNellaBarra(nome: nome, info: info))
    }
}

private struct TitoloNellaBarra: ViewModifier {
    let nome: String
    let info: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) { TitoloSezione(title: nome, action: info) }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) { TitoloSezione(title: nome, action: info) }
            }
        }
    }
}

/// V93 · Le icone della barra in alto più vicine tra loro (come nel mock-up): un gruppo solo, con poco spazio.
/// V95: ancora più vicine (spazio dimezzato): ogni icona sta nel suo riquadro da 30 punti (IconaBarraStyle).
struct IconeBarra<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 2) { content }
    }
}

/// V95 · Le icone della barra in alto (⋯, grafico, fotocamera, carrello): 19 punti (3 in meno di prima),
/// verdi, in un riquadro da 30 punti; si attenuano mentre le premi.
struct IconaBarraStyle: ButtonStyle {
    var misura: CGFloat = 19        // V97: in Cerca 17 (fotocamera e carrello più piccoli e più distanti)
    var riquadro: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: misura, weight: .regular))
            .foregroundStyle(Theme.accent)
            .frame(width: riquadro, height: riquadro)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

extension View {
    /// V94 · Le icone e le scritte a destra nella barra in alto. Da iOS 26 senza la bolla di vetro in comune
    /// (prima Pubblica e ⋯, fotocamera e carrello finivano in una bolla sola): come su iOS 18 e nel mock-up.
    func iconeNellaBarra<Icone: View>(@ViewBuilder _ icone: () -> Icone) -> some View {
        modifier(IconeNellaBarra(icone: icone()))
    }
}

private struct IconeNellaBarra<Icone: View>: ViewModifier {
    let icone: Icone

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) { IconeBarra { icone } }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) { IconeBarra { icone } }
            }
        }
    }
}

/// V85 · La «i» delle spiegazioni (pagina Foto e fotocamera): tonda, con la «i» nel carattere dell'app (versione 1 del mock-up).
struct SimboloInfo: View {
    var colore: Color
    var body: some View {
        Text("i").font(.system(size: 11, weight: .bold)).foregroundStyle(colore)
            .frame(width: 17, height: 17)
            .overlay(Circle().stroke(colore.opacity(0.7), lineWidth: 1))
    }
}

/// Le spiegazioni della Sessione.
enum InfoTopic: String, Identifiable {
    case posizione, condizione, commenti, fotocamera
    /// V93: una «i» per ogni sezione, accanto al suo nome in alto
    case foto, bozze, inventario, ordini, cerca, collection, page, chat, settings, prova
    var id: String { rawValue }

    var title: String {
        switch self {
        case .posizione: "Posizione"
        case .condizione: "Condizione"
        case .commenti: "Commenti"
        case .fotocamera: "Fotocamera"
        case .foto: "Foto"
        case .bozze: "Bozze"
        case .inventario: "Inventario"
        case .ordini: "Ordini"
        case .cerca: "Cerca"
        case .collection: "Collection"
        case .page: "Page"
        case .chat: "Chat"
        case .settings: "Settings"
        case .prova: "Prova"
        }
    }

    /// Blocchi: titolo e righe. Una riga che inizia con "•" è un punto elenco, con "1." un passo.
    var blocks: [(String, [String])] {
        switch self {
        case .posizione:
            return [
                ("Cos'è", [
                    "È il posto fisico dove metti i dischi che stai fotografando: una scatola, uno scaffale, l'archivio.",
                    "Su Discogs corrisponde al campo «Location» dell'annuncio. È privato: lo vedi solo tu, i compratori no.",
                ]),
                ("Come si usa", [
                    "1. Scegli il contenitore: Archivio, Scatola o Scaffale.",
                    "2. Scrivi il numero o il nome accanto: 12, A3, Rosso…",
                    "3. Fotografa. Ogni disco si porta dietro questa posizione, finché non la cambi.",
                ]),
                ("Esempio", [
                    "Stai riempiendo la scatola numero 12: tocca Scatola e scrivi 12.",
                    "Fotografi 30 dischi: tutti e 30 avranno «Scatola 12».",
                    "Passi alla scatola dopo? Scrivi 13 prima di continuare: da lì in poi i dischi avranno «Scatola 13».",
                ]),
                ("Dove la ritrovi", [
                    "• Sull'annuncio Discogs, nel campo privato «Location».",
                    "• In Inventario, sotto ogni disco (la puoi correggere lì).",
                    "• Negli Ordini: quando un disco si vende, ti dice «Preleva da Scatola 12». Vai a colpo sicuro.",
                ]),
                ("I contenitori", [
                    "• Archivio, Scatola e Scaffale ci sono sempre.",
                    "• Con + ne aggiungi altri, per esempio Casa o Mobile.",
                    "• Per eliminarne uno creato da te, tienilo premuto e scegli Elimina. I dischi già fotografati tengono la loro posizione.",
                ]),
            ]
        case .condizione:
            return [
                ("Cos'è", [
                    "È lo stato del disco, con gli stessi gradi che chiede Discogs quando metti in vendita:",
                    "• Vinile = «Media Condition», lo stato del disco.",
                    "• Copertina = «Sleeve Condition», lo stato della copertina.",
                ]),
                ("I gradi, dal migliore al peggiore", [
                    "• M (Mint): nuovo, mai suonato.",
                    "• NM (Near Mint): quasi perfetto, come nuovo.",
                    "• VG+ (Very Good Plus): lievi segni d'uso, suona bene.",
                    "• VG (Very Good): segni evidenti, qualche fruscio.",
                    "• G+ e G (Good): molto usato, rumori e difetti.",
                ]),
                ("Funziona a blocchi", [
                    "La condizione che scegli qui vale per TUTTI i dischi che fotografi dopo, finché non la cambi.",
                    "Per questo conviene prima dividere i dischi per condizione, e poi fotografarli un blocco alla volta.",
                ]),
                ("Esempio", [
                    "1. Metti da parte 20 dischi quasi perfetti. Scegli Vinile NM e Copertina VG+. Fotografali tutti.",
                    "2. Poi prendi 15 dischi più rovinati. Cambia in Vinile VG e Copertina G+. Fotografa questi.",
                    "Risultato: i primi 20 sono NM / VG+, gli altri 15 sono VG / G+. Ognuno con la sua condizione giusta.",
                ]),
                ("Attenzione", [
                    "Se cambi la condizione a metà di un blocco, i dischi già fotografati restano con quella di prima: cambia solo per i prossimi.",
                ]),
            ]
        case .commenti:
            return [
                ("Cos'è", [
                    "È il testo che i compratori leggono nell'annuncio, sotto la condizione. Su Discogs si chiama «Comments».",
                    "Quello che scrivi qui vale per TUTTI i dischi che fotografi dopo, finché non lo cambi: così non lo ripeti disco per disco.",
                ]),
                ("Esempi", [
                    "• «Copertina con leggeri segni da scaffale.»",
                    "• «Prima stampa, con inserto originale.»",
                    "• «Disco lavato a ultrasuoni.»",
                ]),
                ("Come finisce nell'annuncio", [
                    "L'app scrive da sola la descrizione: condizione, le tue note e il testo fisso di Settings. Questo commento entra lì dentro.",
                    "Puoi sempre cambiarlo disco per disco: tocca il disco in Bozze o in Inventario e apri la scheda annuncio.",
                ]),
                ("Attenzione", [
                    "Vale per i dischi che fotografi dopo. Quelli già fotografati tengono il loro.",
                    "Lascialo vuoto se non serve.",
                ]),
            ]
        case .fotocamera:
            // V82: lo stesso testo della (i) accanto a VINYL HUSTLER nella fotocamera (come nel mock-up);
            // «Prima di aprirla» si vede solo dalla pagina Foto
            return [
                ("Prima di aprirla", [
                    "Controlla Posizione, Condizione e Commenti qui sopra: valgono per tutto quello che fotografi.",
                    "Poi tocca il tasto con la fotocamera.",
                ]),
                ("Tre fotocamere", [
                    "Sopra lo scatto scegli VINILE, CD o CASSETTA. L'app cerca su Discogs solo quel supporto e in Versioni ti propone solo stampe dello stesso supporto.",
                    "L'ultima scelta resta per la volta dopo.",
                ]),
                ("Foto = 1 disco", [
                    "Tocca lo scatto. Basta una foto sola. Va bene:",
                    "• la copertina (o la custodia) davanti;",
                    "• il retro, dove c'è il codice a barre: il modo più veloce e sicuro;",
                    "• l'etichetta del vinile, il CD o la cassetta.",
                    "Se non lo riconosce, tocca «Altra foto» e fotografa un altro lato.",
                ]),
                ("Video = più dischi", [
                    "Tieni premuto lo scatto: parte il video. Passa i dischi davanti al telefono, uno dopo l'altro, fermandoli un attimo: ognuno si aggancia e viene riconosciuto.",
                    "Lascia il dito per fermare. Il video dura al massimo 1 minuto.",
                ]),
                ("Dopo lo scatto", [
                    "• «Vendi»: calcola il prezzo e lo mette subito online.",
                    "• «Bozza»: lo salva come bozza su Discogs, lo ritrovi in Bozze.",
                    "• «Versioni»: le altre stampe dello stesso supporto. Puoi cambiarla quante volte vuoi, anche per tornare alla prima.",
                ]),
                ("Consigli", [
                    "• Luce buona, niente riflessi sulla plastica.",
                    "• Avvicinati: le scritte devono essere leggibili.",
                    "• Un disco alla volta nell'inquadratura, se fai foto.",
                ]),
            ]
        case .foto:
            return [
                ("Cos'è", [
                    "Il primo passo: fotografi i dischi e l'app li riconosce su Discogs.",
                ]),
                ("Come si usa", [
                    "1. Posizione: dove metti i dischi (scatola, scaffale, archivio).",
                    "2. Condizione: lo stato del vinile e della copertina.",
                    "3. Commenti: il testo per i compratori, se serve.",
                    "4. Fotocamera: uno scatto per un disco, oppure tieni premuto per il video e passi più dischi.",
                ]),
                ("Funziona a blocchi", [
                    "Posizione, Condizione e Commenti valgono per tutti i dischi che fotografi dopo, finché non li cambi.",
                ]),
                ("Dopo lo scatto", [
                    "• Vendi: il disco va online, lo trovi in Inventario.",
                    "• Bozza: lo trovi in Bozze.",
                ]),
                ("Più dettagli", [
                    "Ogni voce ha la sua «i» accanto al nome, con la spiegazione completa.",
                ]),
            ]
        case .bozze:
            return [
                ("Cos'è", [
                    "Le bozze sono dischi già salvati su Discogs ma non ancora in vendita. I compratori non le vedono.",
                    "Ci sono quelle salvate con «Bozza» dopo lo scatto e quelle fatte direttamente su Discogs.",
                ]),
                ("Su ogni bozza", [
                    "• Titolo: apre la bozza su Discogs.",
                    "• Tasto con le levette: la scheda annuncio (prezzo, condizione, commenti, posizione).",
                    "• ▶: ascolti il disco.",
                    "• Cestino: elimini la bozza.",
                    "• Vendi: la metti online.",
                ]),
                ("Tutte insieme", [
                    "• «Pubblica · N» mette online tutte le bozze in un colpo.",
                    "• Il tasto ⋯ in alto: «Cancella tutte le bozze».",
                    "• La ricerca trova per titolo, artista o scatola.",
                ]),
                ("Esempio", [
                    "Hai fotografato 30 dischi e li hai salvati come bozza.",
                    "Con calma controlli i prezzi e sistemi quelli che non vanno dalla scheda annuncio.",
                    "Poi tocchi «Pubblica · 30»: sono tutti in vendita.",
                ]),
                ("Attenzione", [
                    "Quando una bozza va online passa in Inventario: qui non la trovi più.",
                ]),
            ]
        case .inventario:
            return [
                ("Cos'è", [
                    "È il tuo inventario vero su Discogs, nello stesso ordine di Discogs (dal più recente).",
                    "In alto: quanti dischi sono online, quante bozze e il totale dei prezzi in euro.",
                ]),
                ("Su ogni disco", [
                    "• Titolo: apre l'annuncio su Discogs.",
                    "• Sotto: condizione e posizione (per esempio Scatola 12).",
                    "• Tasto con le levette: la scheda annuncio, per cambiare prezzo, condizione, commenti, posizione.",
                    "• ▶: ascolti il disco.",
                    "• Scorri a sinistra: lo togli dalla vendita.",
                ]),
                ("Tasti in alto", [
                    "• ⋯ › Seleziona: scegli più dischi insieme e cambi la posizione a tutti, oppure li elimini.",
                    "• Grafico: le statistiche delle vendite e dei prezzi.",
                    "• ⋯: apri l'inventario su Discogs.",
                    "• Cerca: per titolo, artista o posizione.",
                ]),
                ("Esempio", [
                    "Hai spostato 10 dischi dalla Scatola 3 allo Scaffale.",
                    "Tocca ⋯ › Seleziona, scegli i 10 dischi, poi Posizione › Scaffale.",
                    "Quando uno si vende, Ordini ti dice dove prenderlo.",
                ]),
            ]
        case .ordini:
            return [
                ("Cos'è", [
                    "Gli ordini che ricevi su Discogs.",
                    "L'app li controlla ogni 3 minuti mentre è aperta, e in sottofondo quando iOS lo permette: ti avvisa con «Nuovo ordine».",
                    "In alto: il netto del mese, poi tre riquadri: ordini aperti, spediti e incassato.",
                ]),
                ("La scheda", [
                    "• Copertina, disco, compratore e prezzo.",
                    "• Da dove prelevarlo: la posizione che hai dato in Foto (per esempio «Preleva da Scatola 12»).",
                    "• Totale, commissione Discogs e Netto: quello che resta a te.",
                ]),
                ("Tre passi", [
                    "• Preso: hai preso il disco dalla scatola.",
                    "• Imballato: su Discogs l'ordine diventa «In preparazione».",
                    "• Spedito: scrivi il tracking; il compratore lo riceve insieme allo stato «Shipped».",
                    "La spunta segna il passo fatto, l'anello acceso quello da fare.",
                ]),
                ("Pagamento", [
                    "Finché il compratore non ha pagato, Spedito resta bloccato: puoi sollecitarlo o annullare l'ordine.",
                ]),
                ("Dettaglio", [
                    "Tocca una scheda: l'indirizzo da copiare, i messaggi dell'ordine da leggere e scrivere, e il link a Discogs.",
                ]),
            ]
        case .cerca:
            return [
                ("Cos'è", [
                    "Cerchi dischi in tutto Discogs, li ascolti e li compri.",
                    "Scrivi artista, titolo, etichetta o codice a barre. Senza ricerca vedi i più cercati su Discogs.",
                ]),
                ("Tasti", [
                    "• Tutti / Vinile / CD / Cassetta: il supporto.",
                    "• Filtri: genere, stile, decennio, paese e l'ordine.",
                    "• Fotocamera in alto: fotografi un disco e lo trovi subito.",
                    "• Carrello: i dischi che vuoi comprare.",
                ]),
                ("Su ogni disco", [
                    "• «da X €»: il prezzo più basso in vendita; accanto, quante copie ci sono.",
                    "• Have / Want: quanti utenti Discogs ce l'hanno e quanti lo cercano.",
                    "• ▶: ascolti. +: nel carrello.",
                    "• Tocco: la scheda del disco, con Sell a Copy, Wantlist, Collection, Ascolta, For Sale (tutte le copie in vendita) e Condividi.",
                ]),
                ("Digging", [
                    "Scorri i dischi trovati come nella cassa di un negozio. ▶ fa sentire quello al centro; passando a un altro disco la musica si ferma.",
                    "Tocca una copertina, o il nome sotto: il disco esce con Ascolta, Carrello, Condividi e Scheda.",
                ]),
                ("Comprare", [
                    "L'acquisto si conclude su Discogs, dal venditore che hai scelto.",
                ]),
            ]
        case .collection:
            return [
                ("Cos'è", [
                    "La tua collezione su Discogs: i dischi che hai, non quelli in vendita.",
                    "In alto Min, Medio e Max: quanto vale la collezione. Sono il prezzo mediano a cui si è venduta su Discogs, il mercato di oggi (i prezzi più bassi in vendita adesso) e il massimo a cui si è venduta, dal più basso al più alto.",
                ]),
                ("Due viste (View)", [
                    "• Lista: tutti i dischi, dal più recente, con il valore e la variazione degli ultimi 30 giorni.",
                    "• Scaffale: i dischi in piedi, da sfogliare col dito come le pagine di un libro; dopo l'ultimo torna il primo. Con due dita (o l'icona in alto a destra) le copertine si chiudono in costine.",
                    "Girando il telefono lo Scaffale prende tutto lo schermo.",
                ]),
                ("Filtri", [
                    "Le stesse voci di Discogs: cartella, artista, formato, etichetta, anno, genere, stile, paese, condizione.",
                    "Lo Scaffale mostra solo i dischi già filtrati.",
                ]),
                ("Ricerca", [
                    "• Sopra: i tuoi dischi con quel nome (artista, titolo o etichetta).",
                    "• Sotto: i dischi del catalogo Discogs. Accanto il prezzo più basso in vendita; il + lo mette nella tua collezione, nella cartella Uncategorized.",
                ]),
                ("Tocca un disco", [
                    "Sale al centro con i suoi dati e quattro tasti:",
                    "• Ascolta.",
                    "• For Sale: le copie in vendita su Discogs.",
                    "• Condividi: in Chat o fuori dall'app.",
                    "• Elimina: lo togli dalla collezione Discogs (serve un secondo tocco su «Conferma»).",
                    "Tocca la copertina o il nero per rimetterlo a posto.",
                    "Nello Scaffale: tocca una copertina, o il nome sotto, e il disco esce dalla fila con il suo vinile; «Chiudi», un tocco fuori o tirando giù lo rimette al suo posto. Tocca una costina per aprire lì le copertine.",
                ]),
            ]
        case .page:
            return [
                ("Cos'è", [
                    "La tua pagina personale: i dischi che vuoi mostrare, presi dalla tua collezione su Discogs.",
                    "In alto la tua foto, il tuo nome Discogs, due righe su di te e i tuoi collegamenti.",
                ]),
                ("Le schede", [
                    "• Muro: fino a 15 dischi scelti da te, il primo più grande. Sotto, gli ultimi arrivi.",
                    "• Liste: le cartelle della tua collezione su Discogs.",
                    "• Dischi: tutta la tua Collection.",
                    "• Wantlist: i dischi che cerchi.",
                    "Tocca una copertina: il disco esce con Ascolta, Carrello, Condividi e Scheda.",
                ]),
                ("Gestisci", [
                    "• Pubblico: acceso, gli altri utenti di Vinyl Hustler vedono la tua Page. Spento, la vedi solo tu.",
                    "• Profilo: la foto, il testo, Instagram, YouTube, TikTok, X e fino a 5 link. Se non scrivi il testo si vede quello del tuo profilo Discogs.",
                    "• Muro: tocca i dischi per metterli o toglierli. Il numero è il loro posto.",
                    "• Cosa si vede: accendi o spegni Dischi, ogni lista e la Wantlist.",
                ]),
                ("Le pagine degli altri", [
                    "In Chat tocca il nome della persona in alto: si apre la sua Page, se l'ha resa pubblica.",
                    "Il tasto Chat ti riporta alla conversazione. Segnala ci avvisa se in una Page c'è qualcosa che non va.",
                    "I dischi si leggono da Discogs: se la sua collezione su Discogs è privata, non si vedono.",
                ]),
            ]
        case .chat:
            return [
                ("Cos'è", [
                    "Le chat con gli altri utenti di Vinyl Hustler. Ti trovano col tuo nome Discogs.",
                    "Il tuo nome in chat è «Nome · account Discogs».",
                ]),
                ("Come si usa", [
                    "• Cerca un utente per nome Discogs, poi Aggiungi o Scrivi.",
                    "• Invita: mandi l'app a un amico.",
                    "• CONTATTO: una persona dei tuoi contatti.",
                    "• RICHIESTA: ti ha scritto qualcuno che non è tra i contatti.",
                ]),
                ("Nella chat", [
                    "• Testo e foto. Il tasto +: Foto, Galleria o Disco.",
                    "• Un disco si manda come Annuncio (apre l'annuncio vero su Discogs) o come Parere: l'altro risponde Alza, Giusto o Abbassa sul prezzo.",
                ]),
                ("Sicurezza", [
                    "Nel tasto ⋯ della chat: Segnala o Blocca.",
                ]),
            ]
        case .settings:
            return [
                ("Cos'è", [
                    "Le regole dell'app. Sotto ogni riquadro c'è la spiegazione di quel riquadro.",
                ]),
                ("I riquadri", [
                    "• Account: nome, account Discogs (toccalo per le impostazioni su Discogs), valuta, Vacanza.",
                    "• Feedback: scrivici cosa ti piace, cosa no, cosa manca.",
                    "• Chat: il tuo nome in chat.",
                    "• API Discogs: quante richieste usa l'app in questo minuto (al massimo 60).",
                    "• Riconoscimento: l'AI che riconosce i dischi e quanto è costata.",
                    "• Voce: la voce di Vinyl Hustler.",
                    "• Annunci: come si mette in vendita.",
                    "• Prezzi: come l'app calcola il prezzo.",
                    "• Esporta: Inventario e Ordini in Excel, Catalogo in PDF.",
                ]),
            ]
        case .prova:
            return [
                ("Cos'è", [
                    "Vinyl Hustler si prova gratis per 2 giorni, dalla prima volta che entri con il tuo account Discogs.",
                ]),
                ("Quando finisce", [
                    "L'app si ferma su questa pagina. I tuoi annunci, le bozze e gli ordini restano su Discogs: non perdi niente.",
                ]),
                ("Feedback", [
                    "Scrivi cosa ti è piaciuto, cosa no e cosa manca, poi tocca Invia: lo leggiamo noi e ci aiuta a migliorare l'app.",
                ]),
            ]
        }
    }
}

struct InfoSheet: View {
    let topic: InfoTopic
    /// V82: aperta dalla (i) dentro la fotocamera: senza «Prima di aprirla» (la fotocamera è già aperta).
    var dallaFotocamera = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(Array(topic.blocks.filter { !(dallaFotocamera && $0.0 == "Prima di aprirla") }.enumerated()), id: \.offset) { _, block in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(block.0.uppercased())
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            ForEach(Array(block.1.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.leading, line.hasPrefix("•") || line.first?.isNumber == true ? 6 : 0)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    }
                }
                .padding()
            }
            .background(Theme.bg)
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Fatto") { dismiss() }.tint(Theme.accent) }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}
