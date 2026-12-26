import Combine
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

@main
struct VinylHustlerApp: App {
    @UIApplicationDelegateAdaptor(DelegatoApp.self) private var delegato      // V104: l'orizzontale solo per lo scaffale
    @State private var seller = Seller()
    @Environment(\.scenePhase) private var phase

    init() {
        OrderWatcher.register()
        Theme.configureUIKit()
        UNUserNotificationCenter.current().delegate = NotificheDelegate.shared     // V79: «Prezzo sceso» → Carrello
        SessioneAudio.inApp()                           // V91: prima del suono d'apertura
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(seller)
                .task {
                    CarrelloDiscogs.shared.usa(seller.client)       // V103: il programmino usa lo stesso collegamento all'API
                    await seller.refreshAccount()
                }
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: Disc.self)
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { OrderWatcher.schedule() }
            // V92: entrando la musica di fuori si ferma; uscendo l'audio torna alle altre app
            if newPhase == .active {
                SessioneAudio.inApp()
                CarrelloDiscogs.shared.allineaSeServe(client: seller.client)    // programmino: solo se acceso, max ogni 30 min
            }
            if newPhase == .background { SessioneAudio.fuori() }
        }
    }
}

/// Le 9 sezioni: Foto, Bozze, Inventario, Ordini, Cerca, Collection, Page, Chat, Settings (V108: Page; V68: barra disegnata da noi, la barra di Apple su iPhone ne tiene 5).
/// V93: dopo l'accesso a Discogs, alla prima apertura l'accesso con Apple; finita la prova di 2 giorni, «Prova scaduta».
struct RootView: View {
    @Environment(Seller.self) private var seller
    @Environment(\.modelContext) private var context
    @AppStorage("selectedTab") private var tab = 0
    @State private var splash = true
    /// V60 · proposta 7: quando parte l'entrata delle icone (nil = finita o non c'è).
    @State private var avvio: Date?
    @Environment(\.horizontalSizeClass) private var larghezza
    @Environment(\.verticalSizeClass) private var altezza
    /// Le sezioni già aperte restano vive (come faceva la barra di Apple).
    @State private var viste: Set<Int> = []
    @State private var tastiera = false
    @Environment(\.scenePhase) private var fase
    private let prova = ProvaStore.shared
    private let minuto = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if !seller.isLoggedIn {
                LoginView()
            } else if prova.accessoApple == false {
                AccessoAppleView()                          // V93: «Ultimo passo: accedi con Apple»
            } else if case .scaduta(let inizio, let fine) = prova.stato {
                ProvaScadutaView(inizio: inizio, fine: fine) // V93: finiti i 2 giorni di prova
            } else {
                tabs
            }
        }
        // V93: la prova degli artisti (il server la fa partire la prima volta); si ricontrolla tornando nell'app e ogni minuto
        .task(id: seller.username) { if seller.isLoggedIn { await prova.controlla(discogs: seller.username) } }
        .onChange(of: fase) { _, f in
            if f == .active, seller.isLoggedIn { Task { await prova.controlla(discogs: seller.username); await seller.ricollega() } }
        }
        .onReceive(minuto) { _ in
            guard seller.isLoggedIn else { return }
            Task {
                await prova.ricontrolla(discogs: seller.username)
                if prova.admin { await ProvaFeedback.controlla(); await prova.leggiAdmin() }
                await seller.ricollega()
            }
        }
        .overlay {
            if splash { SplashView().transition(.opacity) }
        }
        .task { seller.startup(context: context) }
        .task {
            // all'apertura il marchio si accende come un neon, con il suono d'apertura, poi sfuma
            _ = Avvio.quando                                // il momento dell'avvio (per «IN LINEA» in Foto)
            Suoni.apertura()
            try? await Task.sleep(for: .milliseconds(500))
            Suoni.prepara()                                 // V110: i suoni dei tocchi già pronti, mentre c'è il marchio
            try? await Task.sleep(for: .milliseconds(1200))
            // V60: la barra in basso si copre subito, poi le icone entrano una dopo l'altra mentre la scritta sfuma
            avvio = Date()
            withAnimation(.easeOut(duration: 0.5)) { splash = false }
            if seller.isLoggedIn { await AvvioIcone.suona() }
            try? await Task.sleep(for: .milliseconds(Int(AvvioIcone.durata * 1000) - 750))
            avvio = nil
        }
        .onChange(of: tab) { _, _ in Suoni.sezione() }      // V111: il click leggero sulle icone in basso
        .onChange(of: seller.lastError) { _, e in if e != nil { Suoni.nego() } }
        .onAppear {
            // V85: ogni volta che l'app si apre (da chiusa) parte da Foto; se l'ha aperta una notifica, va dove porta la notifica.
            // Tornando da un'altra app RootView non riappare: resta dov'era.
            if UserDefaults.standard.bool(forKey: NotificheDelegate.chiaveApertura) {
                UserDefaults.standard.set(false, forKey: NotificheDelegate.chiaveApertura)
            } else {
                tab = 0
            }
            if !(0...8).contains(tab) { tab = 0 }
        }
        .alert(seller.lastError ?? "", isPresented: Binding(get: { seller.lastError != nil },
                                                            set: { if !$0 { seller.lastError = nil } })) {}
    }

    private var tabs: some View {
        // V76: le sezioni sopra, la barra sotto, una dopo l'altra: le pagine finiscono esattamente dove inizia la barra
        // (prima la barra stava sopra le pagine e su alcuni iPhone copriva il fondo di Foto, angoli della fotocamera compresi).
        VStack(spacing: 0) {
            ZStack {
                ForEach(0..<9, id: \.self) { i in
                    if viste.contains(i) || tab == i {
                        sezione(i)
                            .opacity(tab == i ? 1 : 0)
                            .allowsHitTesting(tab == i)
                            .accessibilityHidden(tab != i)
                            .environment(\.sezioneVisibile, tab == i)
                    }
                }
                // V106: con V.I.N.Y.L. aperto, un tocco fuori dalla finestra la chiude
                if Vinyl.shared.aperta {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { Vinyl.shared.chiudi() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if barraVisibile {
                // V100: niente numero su Bozze (i dischi da decidere restano aperti in Foto)
                BarraSezioni(tab: $tab, avvio: avvio, badge: [5: ChatStore.shared.nonLetti])
            }
        }
        // V106 · V.I.N.Y.L.: la finestra sale dalla barra in basso (tenendola premuta)
        .overlay(alignment: .bottom) {
            if Vinyl.shared.aperta {
                FinestraVinyl()
                    .padding(.horizontal, 10)
                    .padding(.bottom, barraVisibile ? 57 : 8)
                    .transition(.modifier(active: SchiacciaVinyl(y: 0.02, o: 0), identity: SchiacciaVinyl(y: 1, o: 1)))
            }
        }
        .onChange(of: barraVisibile) { _, si in if !si && !tastiera { Vinyl.shared.chiudi() } }
        .onChange(of: tab, initial: true) { _, t in viste.insert(t) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in tastiera = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in tastiera = false }
        .task(id: seller.username) { ChatStore.shared.avvia(discogs: seller.username) }      // i non letti della Chat anche dalle altre sezioni
    }

    /// V104: con lo scaffale in orizzontale la barra non c'è; con la tastiera nemmeno.
    private var barraVisibile: Bool { !tastiera && !(Orientamento.shared.libero && altezza == .compact) }

    @ViewBuilder private func sezione(_ i: Int) -> some View {
        switch i {
        case 0: SessionView()
        case 1: DraftsTab()
        case 2: WarehouseView()
        case 3: OrdersView()
        case 4: CercaView()                             // V79: cercare dischi su Discogs, ascoltarli, Carrello
        case 5: ChatView()
        case 7: CollectionView()                        // V93: la collezione Discogs (nella barra prima di Chat)
        case 8: PageView()                              // V108: la pagina personale (nella barra tra Collection e Chat)
        default: ConsoleView()
        }
    }
}

/// V68 — la barra delle sezioni (V79: sette; V93: otto, con Collection prima di Chat), uguale a quella di Apple (nero, riga sottile in alto, icona e nome),
/// con l'entrata delle icone all'avvio (proposta 7: una dopo l'altra, ogni 150 ms).
struct BarraSezioni: View {
    @Binding var tab: Int
    let avvio: Date?
    let badge: [Int: Int]

    private static let nomi = ["Foto", "Bozze", "Inventario", "Ordini", "Cerca", "Chat", "Settings", "Collection", "Page"]
    private static let simboli = ["camera", "tray.full", "square.stack.3d.up", "shippingbox", "magnifyingglass", "bubble.left.and.text.bubble.right", "gearshape", "books.vertical", "person.crop.rectangle"]   // Collection (7) e Page (8) in realtà sono IconaCollection e IconaPage
    /// V93: l'ordine nella barra. Collection ha il numero 7 (così i numeri delle altre sezioni non cambiano), ma sta prima di Chat.
    /// V108: Page ha il numero 8 e sta tra Collection e Chat, come nel mock-up.
    private static let ordine = [0, 1, 2, 3, 4, 7, 8, 5, 6]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120, paused: avvio == nil)) { ctx in
            HStack(spacing: 0) {
                ForEach(Array(Self.ordine.enumerated()), id: \.element) { posto, k in
                    Button {
                        if Vinyl.shared.toccoGiaUsato() { return }      // V106: il tocco lungo ha aperto V.I.N.Y.L.
                        Suoni.fermaStampa(); tab = k
                    } label: { icona(k, posto: posto, t: avvio.map { ctx.date.timeIntervalSince($0) }) }
                        .buttonStyle(.plain)
                        // V106: tenendo premuta la barra (mezzo secondo) si apre V.I.N.Y.L.
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.48).onEnded { _ in Vinyl.shared.tenutoPremuto() })
                        .accessibilityLabel(Self.nomi[k])
                        .accessibilityAddTraits(tab == k ? .isSelected : [])
                }
            }
            .frame(height: 49)
            .padding(.top, 1)
            .background(alignment: .top) {
                // V106: quando si apre V.I.N.Y.L. la riga in alto si accende un attimo
                let acceso = Vinyl.shared.barraAccesa
                Rectangle().fill(acceso ? Theme.glow : Color.white.opacity(0.08)).frame(height: acceso ? 2 : 0.5)
                    .shadow(color: Theme.glow.opacity(acceso ? 0.5 : 0), radius: 13, y: -5)
                    .animation(.easeOut(duration: 0.2), value: acceso)
            }
            .background(Color.black.ignoresSafeArea(edges: .bottom))
        }
    }

    /// V94: l'icona di Collection è disegnata (due dorsi dritti e uno inclinato, senza le righette in alto), come nel mock-up.
    @ViewBuilder private func simbolo(_ k: Int) -> some View {
        if k == 7 {
            IconaCollection()
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
        } else if k == 8 {
            IconaPage()
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 24)
        } else {
            Image(systemName: Self.simboli[k]).font(.system(size: 21, weight: .regular))
        }
    }

    private func icona(_ k: Int, posto: Int, t: Double?) -> some View {
        let p = t.map { morbido(($0 - 0.15 - Double(posto) * 0.15) / 0.35) } ?? 1
        let n = badge[k] ?? 0
        return VStack(spacing: 3) {
            simbolo(k)
                .frame(height: 24)
                .overlay(alignment: .topTrailing) {
                    if n > 0 {
                        Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                            .background(Theme.warn, in: Capsule())
                            .offset(x: 12, y: -5)
                    }
                }
            Text(Self.nomi[k]).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)   // V108: nove nomi
        }
        .foregroundStyle(k == tab ? Theme.accent : Theme.muted)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .scaleEffect(0.4 + 0.6 * p)
        .offset(y: 26 * (1 - p))
        .opacity(p)
    }
}

/// V94 · Collection nella barra delle sezioni: lo stesso disegno del mock-up (riquadro 24 × 24).
struct IconaCollection: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var path = Path()
        path.addRect(CGRect(origin: p(4, 4), size: CGSize(width: 3.2 * s, height: 16 * s)))
        path.addRect(CGRect(origin: p(9.4, 4), size: CGSize(width: 3.2 * s, height: 16 * s)))
        path.move(to: p(15, 5.3))
        path.addLine(to: p(18, 4.5))
        path.addLine(to: p(21.4, 19.5))
        path.addLine(to: p(18.4, 20.3))
        path.closeSubpath()
        return path
    }
}

/// V108 · Page nella barra delle sezioni: lo stesso disegno del mock-up (un cartellino con la persona, riquadro 24 × 24).
struct IconaPage: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var path = Path()
        path.addRoundedRect(in: CGRect(origin: p(4, 3), size: CGSize(width: 16 * s, height: 18 * s)),
                            cornerSize: CGSize(width: 3 * s, height: 3 * s))
        path.addEllipse(in: CGRect(origin: p(9.4, 7), size: CGSize(width: 5.2 * s, height: 5.2 * s)))
        path.move(to: p(7.4, 17.4))
        path.addCurve(to: p(12, 13.6), control1: p(8.1, 14.9), control2: p(9.8, 13.6))
        path.addCurve(to: p(16.6, 17.4), control1: p(14.2, 13.6), control2: p(15.9, 14.9))
        return path
    }
}

private struct SezioneVisibileKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// V68: false nelle sezioni tenute vive ma non guardate (la barra delle sezioni).
    var sezioneVisibile: Bool {
        get { self[SezioneVisibileKey.self] }
        set { self[SezioneVisibileKey.self] = newValue }
    }
}


/// Primo avvio: collegare l'account Discogs.
struct LoginView: View {
    @Environment(Seller.self) private var seller
    @State private var token = ""
    @State private var error: String?
    @State private var showManual = false

    private var hasMacToken: Bool { !AppConfig.discogsPersonalToken.isEmpty }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            // il bagliore verde dietro al marchio, come nella schermata d'accesso di Discosizer
            RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .init(x: 0.5, y: 0.36),
                           startRadius: 10, endRadius: 280)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    HustlerTag(size: 70)
                        .padding(.top, 150)

                    VStack(spacing: 12) {
                        if hasMacToken {
                            Button("Usa il token del Mac") {
                                Task { await seller.connect(.personalToken(AppConfig.discogsPersonalToken)) }
                            }
                            .buttonStyle(SignalButtonStyle())
                        }
                        Button("Accedi con Discogs") {
                            Task {
                                do {
                                    let credentials = try await DiscogsLogin().login()
                                    await seller.connect(credentials)
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                        .buttonStyle(TastoBordoStyle(grassetto: true))   // V93: col bordo, come nel mock-up (mai verde pieno)

                        Button(showManual ? "Nascondi token personale" : "Ho un token personale") {
                            withAnimation(.snappy) { showManual.toggle() }
                        }
                        .font(.system(size: 15)).foregroundStyle(Theme.muted).padding(.top, 8)

                        if showManual {
                            HStack(spacing: 8) {
                                SecureField("Token personale Discogs", text: $token).fieldStyle()
                                PasteButton(payloadType: String.self) { strings in
                                    let pasted = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                                    Task { @MainActor in token = pasted }
                                }
                                .labelStyle(.iconOnly)
                            }
                            Button("Usa il token") {
                                Task { await seller.connect(.personalToken(token.trimmingCharacters(in: .whitespaces))) }
                            }
                            .buttonStyle(SignalButtonStyle(filled: false))
                            .disabled(token.count < 10)
                        }
                        if let error {
                            Text(error).font(Theme.mono(12)).foregroundStyle(Theme.warn)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, 40)
                }
                .padding(20)
            }
        }
    }
}

/// Apertura: nero, bagliore verde e la scritta che si accende a scatti come un neon.
struct SplashView: View {
    @State private var light = 0.0
    @State private var glow = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(glow ? 0.18 : 0), .clear], center: .center,
                           startRadius: 10, endRadius: 300)
                .ignoresSafeArea()
            HustlerTag(size: 70).opacity(light)
        }
        .task {
            // (luce, durata): tremolio del neon che si accende
            let steps: [(Double, Int)] = [(0, 180), (0.9, 40), (0.1, 70), (1, 40), (0.35, 90), (1, 60), (0.75, 120), (1, 0)]
            for (value, ms) in steps {
                withAnimation(.linear(duration: 0.03)) { light = value }
                try? await Task.sleep(for: .milliseconds(ms))
            }
            withAnimation(.easeOut(duration: 0.8)) { glow = true }
        }
    }
}
