import SwiftUI
import UIKit

/// Family feeling Discosizer: nero puro, schede grigie arrotondate come iOS, carattere di sistema,
/// e il verde Discosizer in quattro gradazioni. Tutti i colori e i caratteri stanno qui:
/// per cambiare il look dell'app si tocca solo questo file.
enum Theme {
    // MARK: Colori (presi dall'app Discosizer)
    static let bg = Color.black                   // fondo
    static let panel = Color(hex: 0x1C1C1E)       // schede
    static let panelHigh = Color(hex: 0x262629)   // pastiglie, tasti secondari
    static let field = Color(hex: 0x141414)       // campi di testo
    static let line = Color.white.opacity(0.08)   // separatori
    static let text = Color.white
    static let muted = Color(hex: 0x8E8E93)       // testo secondario
    // La scala di verdi
    static let glow = Color(hex: 0x39FF14)        // verdino chiaro: logo, luce, riconosciuto
    static let accent = Color(hex: 0x0AED0C)      // verde Discosizer: azioni
    static let money = Color(hex: 0x30D158)       // valori positivi, online
    static let military = Color(hex: 0x1F3C28)    // verde scuro: fondo delle pastiglie
    // Rosso
    static let warn = Color(hex: 0xFF453A)
    static let warnSoft = Color(hex: 0x452323)

    static let radius: CGFloat = 16

    // MARK: Caratteri: San Francisco, come Discosizer
    /// Titoli e cifre grandi.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight)
    }

    /// Scritte da console (etichette maiuscole, mirino, stati): monospace, come nel mock-up.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Barre di navigazione e delle schede (UIKit), da chiamare una volta all'avvio.
    static func configureUIKit() {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = .black
        nav.shadowColor = .clear
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = .black
        tab.shadowColor = UIColor(white: 1, alpha: 0.08)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(white: 0.36, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Componenti

/// Intestazione di sezione, come in Discosizer: maiuscolo, grigio, semplice. (Il numero non si mostra più.)
struct HUDLabel: View {
    var number: String = ""
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(Theme.mono(12, .bold)).tracking(1.5)
            .foregroundStyle(Theme.muted)
    }
}

/// Il disco: solchi concentrici ed etichetta verde al centro. Con `spinning` gira piano;
/// il riflesso resta fermo, come su un giradischi vero.
struct VinylMark: View {
    var size: CGFloat = 120
    var spinning = false

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 120, paused: !spinning)) { t in
                disc.rotationEffect(.degrees(spinning ? t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) / 5 * 360 : 0))
            }
            Circle()
                .trim(from: 0.06, to: 0.14)
                .stroke(Color.white.opacity(0.10), lineWidth: size * 0.22)
                .padding(size * 0.16)
                .blur(radius: size * 0.02)
        }
        .frame(width: size, height: size)
    }

    private var disc: some View {
        ZStack {
            Circle().fill(Color(hex: 0x111112))
            ForEach(1..<11, id: \.self) { i in
                Circle()
                    .stroke(Color.white.opacity(i % 3 == 0 ? 0.11 : 0.05), lineWidth: 0.7)
                    .padding(size * 0.027 * CGFloat(i))
            }
            Circle().fill(Theme.accent).frame(width: size * 0.34, height: size * 0.34)
            Text("VH")
                .font(.system(size: size * 0.07, weight: .black, design: .monospaced))
                .foregroundStyle(Color.black)
                .offset(y: -size * 0.09)
            Circle().fill(Theme.bg).frame(width: size * 0.035, height: size * 0.035)
        }
    }
}

/// Pulsante dell'app, come il tasto Staff di Discosizer: verde pieno con testo nero,
/// oppure grigio (secondario). I distruttivi diventano rossi.
struct SignalButtonStyle: ButtonStyle {
    var filled = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size        // .small = tasti bassi (nella fotocamera)

    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        return configuration.label
            .font(.system(size: size == .small ? 15 : 16, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.vertical, size == .small ? 8 : 13)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .foregroundStyle(filled ? Color.black : (destructive ? Theme.warn : Theme.text))
            .background(filled ? (destructive ? Theme.warn : Theme.accent) : Theme.panelHigh,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                guard pressed else { return }
                Task { @MainActor in
                    Suoni.tocco()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
    }
}

/// V93 · Tasto col bordo verde (dentro nero) che si riempie di verde solo mentre lo tieni premuto (come nel mock-up):
/// Ripristina e Mostra della finestra Filtri.
struct TastoBordoStyle: ButtonStyle {
    var grassetto = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let premuto = configuration.isPressed
        return configuration.label
            .font(.system(size: 15, weight: grassetto ? .bold : .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(premuto ? Color.black : Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(premuto ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.12), value: premuto)
    }
}

/// V94 · Le scritte della barra in alto (Pubblica, Seleziona) riquadrate come «Vendi»:
/// bordo verde sottile, angoli arrotondati; verde pieno solo mentre si tiene premuto (come nel mock-up).
struct TastoRiquadroStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let premuto = configuration.isPressed
        return configuration.label
            .font(.system(size: 13, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(premuto ? Color.black : Theme.accent)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(premuto ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.accent, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: premuto)
    }
}

/// Stato del disco come targhetta.
struct StatusTag: View {
    let status: DiscStatus

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(colors.fg)
            .background(colors.bg, in: Capsule())
    }

    private var label: String {
        switch status {
        case .inLavorazione: "Sto guardando…"
        case .daConfermare: "Riconosciuto"
        case .pronto: "Pronto"
        case .inVendita: "Online"
        case .bozza: "Bozza"
        case .daControllare: "Non riconosciuto"
        case .bloccato: "Bloccato"
        case .tolto: "Tolto"
        }
    }

    /// Le pastiglie di Discosizer: fondo scuro della stessa tinta del testo.
    private var colors: (fg: Color, bg: Color) {
        switch status {
        case .inVendita, .pronto: (Theme.money, Theme.military)
        case .daConfermare: (Theme.glow, Theme.glow.opacity(0.14))
        case .daControllare, .bloccato: (Theme.warn, Theme.warnSoft)
        default: (Theme.muted, Theme.panelHigh)
        }
    }
}

/// Campo di testo dell'app, come Email/Password di Discosizer.
struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 17))
            .padding(16)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    /// V81: la copertina quadrata con gli angoli appena arrotondati, come in Cerca (56 punti → raggio 6),
    /// senza contorno. Si usa in tutte le liste; resta tondo solo il disco che gira nel lettore.
    func copertina(_ lato: CGFloat) -> some View {
        self.frame(width: lato, height: lato)
            .clipShape(RoundedRectangle(cornerRadius: max(3, (lato * 6 / 56).rounded()), style: .continuous))
    }

    /// Scheda grigia arrotondata, come le liste di Discosizer.
    func panel(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    func fieldStyle() -> some View { modifier(FieldStyle()) }

    /// Liste e moduli sul fondo dell'app invece del grigio di sistema.
    func themedBackground() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.bg)
    }
}

/// Il marchio, con le lettere del logo Discosizer (ricavate dal logo stesso: D, I, S, C, O, Z, E, R;
/// V, N, Y, L, H, U, T costruite con gli stessi pezzi). Verde che si accende nel buio.
struct HustlerTag: View {
    var size: CGFloat = 76          // altezza di una riga
    var stacked = true              // VINYL sopra HUSTLER, oppure su una riga

    var body: some View {
        Image(stacked ? "Wordmark" : "WordmarkLine")
            .resizable()
            .scaledToFit()
            .frame(height: stacked ? size * 2.11 : size)
            .shadow(color: Theme.glow.opacity(0.55), radius: size * 0.22)
            .shadow(color: Theme.accent.opacity(0.35), radius: size * 0.6)
            .accessibilityLabel("Vinyl Hustler")
    }
}

extension View {
    /// Pagina principale senza il titolo grande (V55): il nome della sezione è già nella barra in basso.
    /// Il titolo resta per il tasto "indietro" e per VoiceOver, ma non si vede.
    func senzaTitolo(_ nome: String) -> some View {
        self.navigationTitle(nome)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
    }
}

/// Un valore che va e viene (0…1) col tempo, disegnato fotogramma per fotogramma.
/// Al posto di withAnimation(...repeatForever): quella trascina anche la posizione della vista,
/// che così sale e scende all'infinito (era il "su e giù" delle Bozze).
struct Pulsa<Content: View>: View {
    var periodo: Double = 1.8
    @ViewBuilder var content: (Double) -> Content

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 120)) { t in
            let x = t.date.timeIntervalSinceReferenceDate / periodo
            content((1 - cos(x * 2 * .pi)) / 2)
        }
    }
}
