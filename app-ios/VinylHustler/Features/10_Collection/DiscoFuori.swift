import Observation
import QuartzCore
import SwiftUI
import UIKit

/// V107 · IL DISCO CHE ESCE, come nel mock-up approvato: la pagina del disco di Collection e Digging.
///   La copertina parte dal suo posto nella fila, viene in primo piano e il vinile esce dalla busta rotolando,
///   con i solchi, le pause tra le tracce e l'etichetta di quella stampa (il nome dell'etichetta, scritto).
///   Sotto: titolo, artista, valore, le schede Disco / Stampa e i tasti. «Chiudi», un tocco fuori o tirando giù:
///   il vinile rientra e la copertina torna al suo posto.
/// V113 · Il volo ha un orologio solo (`VoloDisco`, 120 al secondo) e il suo posto nella fila lo chiede a ogni fotogramma:
/// tornando atterra dove la ruota sta davvero, girandosi di taglio in prospettiva insieme al vinile, mentre i dischi accanto
/// si richiudono. Prima tornava dove era stata toccata (la ruota intanto si era spostata), aspettava ferma e spariva.

// MARK: - Il vinile

/// Il vinile: nero, con i solchi fitti e le pause tra le tracce; al centro l'etichetta con il nome scritto.
/// La luce resta ferma mentre il disco gira (`giro`), come su un disco vero.
struct VinileScaffale: View {
    let etichetta: String
    let titolo: String
    var giro: Angle = .zero

    /// Il colore dell'etichetta: sempre lo stesso per la stessa casa discografica.
    private var tinta: Color {
        var h: UInt32 = 2166136261
        for b in etichetta.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Color(hue: Double(h % 360) / 360, saturation: 0.46, brightness: 0.5)
    }

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            // V113: solchi ed etichetta si disegnano una volta e poi girano come una foto (prima tutti i cerchi si ridisegnavano
            // a ogni fotogramma del giro)
            ZStack {
                ZStack {
                    solchi
                    centro(d)
                }
                .frame(width: d, height: d)
                .drawingGroup()
                .rotationEffect(giro)
                ZStack {
                    luce(d)
                    Circle().fill(Color.black).frame(width: d * 0.024, height: d * 0.024)
                }
                .frame(width: d, height: d)
                .drawingGroup()
            }
            .frame(width: d, height: d)
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    /// I solchi: dal bordo fino all'etichetta, con cinque pause tra le tracce.
    private var solchi: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r: CGFloat = min(size.width, size.height) / 2
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(white: 0.035)))
            let da: CGFloat = r * 0.965, a: CGFloat = r * 0.40
            let pause: [CGFloat] = [0.18, 0.37, 0.55, 0.72, 0.9]
            let passo: CGFloat = max(1.1, r * 0.0075)
            var x: CGFloat = da
            var k = 0
            while x > a {
                let f: CGFloat = (da - x) / (da - a)
                let pausa = pause.contains { abs($0 - f) < 0.006 }
                let cerchio = Path(ellipseIn: CGRect(x: c.x - x, y: c.y - x, width: 2 * x, height: 2 * x))
                if pausa {
                    ctx.stroke(cerchio, with: .color(.black), lineWidth: 1.6)
                } else {
                    ctx.stroke(cerchio, with: .color(Color.white.opacity(k % 3 == 0 ? 0.085 : 0.045)), lineWidth: 0.6)
                }
                x -= passo
                k += 1
            }
            let bordo = Path(ellipseIn: CGRect(x: c.x - r + 0.6, y: c.y - r + 0.6, width: 2 * r - 1.2, height: 2 * r - 1.2))
            ctx.stroke(bordo, with: .color(Color.white.opacity(0.16)), lineWidth: 1)
        }
    }

    /// L'etichetta, con il nome della casa discografica scritto.
    private func centro(_ d: CGFloat) -> some View {
        ZStack {
            Circle().fill(tinta).frame(width: d * 0.332, height: d * 0.332)
            Circle().stroke(Color.black.opacity(0.3), lineWidth: 1).frame(width: d * 0.30, height: d * 0.30)
            Text(etichetta.uppercased())
                .font(.system(size: max(5, d * 0.03), weight: .heavy))
                .foregroundStyle(Color.white.opacity(0.94)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: d * 0.25).offset(y: -d * 0.078)
            Text(titolo)
                .font(.system(size: max(4, d * 0.021), weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.82)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: d * 0.24).offset(y: d * 0.07)
            Text("A · 33⅓").font(.system(size: max(4, d * 0.017), weight: .bold))
                .foregroundStyle(Color.white.opacity(0.7)).offset(y: d * 0.108)
        }
    }

    /// La luce sui solchi: due ventagli opposti che non girano con il disco.
    private func luce(_ d: CGFloat) -> some View {
        let stops: [Gradient.Stop] = [
            .init(color: .clear, location: 0), .init(color: .clear, location: 0.06),
            .init(color: Color.white.opacity(0.22), location: 0.115), .init(color: .clear, location: 0.17),
            .init(color: .clear, location: 0.56), .init(color: Color.white.opacity(0.15), location: 0.615),
            .init(color: .clear, location: 0.67), .init(color: .clear, location: 1)]
        return Circle()
            .fill(AngularGradient(stops: stops, center: .center))
            .mask(Circle().strokeBorder(Color.white, lineWidth: d * 0.285).padding(d * 0.018))
    }
}

// MARK: - Il volo

/// Il battito dello schermo: chiama `giro` a ogni fotogramma, fino a 120 al secondo dove il telefono ci arriva.
@MainActor private final class Battito: NSObject {
    private var link: CADisplayLink?
    private let giro: @MainActor (Double) -> Void

    init(_ giro: @escaping @MainActor (Double) -> Void) { self.giro = giro }

    var acceso: Bool { link != nil }

    func parti() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(batte(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func fermati() { link?.invalidate(); link = nil }

    @objc private func batte(_ l: CADisplayLink) { giro(min(0.034, max(0.004, l.targetTimestamp - l.timestamp))) }
}

/// Il viaggio della copertina tra la fila e il primo piano, e il dito che la tira giù.
@MainActor @Observable final class VoloDisco {
    /// 0 = al suo posto nella fila, 1 = in primo piano.
    private(set) var p = 0.0
    /// Quanto è tirata giù, in punti.
    private(set) var giu = 0.0
    var tirato: Double { min(1, giu / 260) }

    @ObservationIgnored private var vp = 0.0
    @ObservationIgnored private var meta = 0.0
    @ObservationIgnored private var forza = 13.0
    @ObservationIgnored private var vg = 0.0
    @ObservationIgnored private var dito = false
    @ObservationIgnored private var battito: Battito?
    @ObservationIgnored private var aOgniPasso: ((Double) -> Void)?
    @ObservationIgnored private var arrivato: (() -> Void)?

    func esci(aOgniPasso: @escaping (Double) -> Void) {
        self.aOgniPasso = aOgniPasso
        meta = 1; forza = 13
        parti()
    }

    /// Torna al suo posto; `arrivato` nel fotogramma in cui ci arriva.
    func torna(_ arrivato: @escaping () -> Void) {
        self.arrivato = arrivato
        meta = 0; forza = 16; dito = false
        parti()
    }

    func tira(_ y: Double) { dito = true; vg = 0; giu = max(0, y) }
    func lascia() { dito = false; parti() }

    func spegni() { battito?.fermati(); battito = nil; aOgniPasso = nil; arrivato = nil }

    private func parti() {
        if battito == nil { battito = Battito { [weak self] dt in self?.passo(dt) } }
        battito?.parti()
    }

    /// Una molla senza rimbalzo, a passi piccoli: il movimento è uguale a 60 e a 120 fotogrammi.
    private static func molla(_ x: inout Double, _ v: inout Double, _ T: Double, _ o: Double, _ dt: Double) {
        let n = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n { v += (o * o * (T - x) - 2 * o * v) * h; x += v * h }
    }

    private func passo(_ dt: Double) {
        var x = p, fermo = true
        Self.molla(&x, &vp, meta, forza, dt)
        if abs(meta - x) < 0.004, abs(vp) < 0.12 { x = meta; vp = 0 } else { fermo = false }
        if x != p { p = x; aOgniPasso?(x) }
        if !dito, meta == 1, giu != 0 {                          // lasciata a metà: torna su
            var g = giu
            Self.molla(&g, &vg, 0, 20, dt)
            if abs(g) < 0.3, abs(vg) < 4 { g = 0; vg = 0 } else { fermo = false }
            giu = max(0, g)
        }
        guard fermo else { return }
        battito?.fermati()
        if meta == 0, let fine = arrivato { arrivato = nil; fine() }
    }
}

/// La trasformazione che porta un quadrato di lato `lato` su quattro punti qualsiasi (alto a sinistra, alto a destra, basso a
/// destra, basso a sinistra). `nil` se i punti stanno su una riga: di taglio non si vede niente.
func trasformazione(_ lato: CGFloat, su q: [CGPoint]) -> ProjectionTransform? {
    let x0 = q[0].x, y0 = q[0].y, x1 = q[1].x, y1 = q[1].y, x2 = q[2].x, y2 = q[2].y, x3 = q[3].x, y3 = q[3].y
    let dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3
    let dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3
    let det = dx1 * dy2 - dx2 * dy1
    guard abs(det) > 1 else { return nil }
    let g = (dx3 * dy2 - dx2 * dy3) / det, h = (dx1 * dy3 - dx3 * dy1) / det
    var t = ProjectionTransform()
    t.m11 = (x1 - x0 + g * x1) / lato; t.m12 = (y1 - y0 + g * y1) / lato; t.m13 = g / lato
    t.m21 = (x3 - x0 + h * x3) / lato; t.m22 = (y3 - y0 + h * y3) / lato; t.m23 = h / lato
    t.m31 = x0; t.m32 = y0; t.m33 = 1
    return t
}

// MARK: - La pagina del disco

struct TastoFuori: Identifiable {
    let nome: String
    var acceso = false
    /// Dove sta il tasto sullo schermo (la finestra Ascolto si apre da lì).
    let azione: (CGPoint) -> Void
    var id: String { nome }
}

struct DiscoFuori: View {
    let copertina: URL?
    let titolo: String
    let artista: String
    let etichetta: String
    /// Il valore già scritto («420,00 €», «da 42,00 €», «…»).
    let prezzo: String
    var nota = ""
    var variazione: (percento: Double, giorni: Int)? = nil
    let disco: [(String, String)]
    let stampa: [(String, String)]
    let tasti: [TastoFuori]
    /// Elimina (rosso, due tocchi): solo in Collection.
    var elimina: (() async -> Void)? = nil
    /// Da dove parte la copertina, sullo schermo (una riga della Lista, una copertina della Page).
    let da: CGRect
    /// V113 · Lo sfoglio da cui esce, e quale disco è: il suo posto si chiede alla ruota a ogni fotogramma.
    var fila: FilaDisco? = nil
    let chiudi: () -> Void

    @State private var volo = VoloDisco()
    @State private var fuori = false
    @State private var dati = false
    @State private var scheda = 0
    @State private var conferma = false
    @State private var via = false
    @State private var chiuso = false

    var body: some View {
        GeometryReader { g in
            let area = g.frame(in: .global)
            let W = g.size.width, H = g.size.height
            let cz = min(W * 0.56, H * 0.30, 250).rounded()
            let alto = max(54, H * 0.07)
            let fine = CGPoint(x: (W - cz * 0.42) / 2, y: alto + cz / 2)
            ZStack(alignment: .topLeading) {
                VeloFuori(volo: volo, tocco: esci)
                BustaFuori(volo: volo, copertina: copertina, fila: fila, etichetta: etichetta, titolo: titolo, fuori: fuori,
                           lato: cz, fine: fine, origine: area.origin, posto: posto, tocco: esci)
                    .scaleEffect(via ? 0.82 : 1, anchor: UnitPoint(x: fine.x / max(1, W), y: fine.y / max(1, H)))
                    .opacity(via ? 0 : 1)
                informazioni
                    .frame(width: min(W - 32, 420))
                    .frame(maxWidth: .infinity)
                    .padding(.top, alto + cz + 18)
                    .offset(y: dati ? 0 : 10)
                    .opacity(dati ? 1 : 0)
                    .modifier(SegueIlDito(volo: volo))
                Button("Chiudi") { esci() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(minWidth: 60, minHeight: 44)
                    .contentShape(Rectangle())
                    .position(x: W - 48, y: max(26, alto - 30))
                    .opacity(dati ? 1 : 0)
            }
            .gesture(
                DragGesture(minimumDistance: 14)
                    .onChanged { v in if dati, !chiuso { volo.tira(v.translation.height) } }
                    .onEnded { v in
                        if v.translation.height > 90 { esci() } else { volo.lascia() }
                    }
            )
        }
        .allowsHitTesting(!chiuso)                                // mentre torna al suo posto la fila si può già sfogliare
        .onAppear {
            volo.esci { p in fila?.scena.guida(Float(p)) }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.9).delay(0.26)) { fuori = true }
            withAnimation(.easeOut(duration: 0.26).delay(0.42)) { dati = true }
        }
        .onDisappear { volo.spegni() }
    }

    /// Il posto del disco adesso.
    private func posto() -> PostoDisco {
        fila.flatMap { $0.scena.posto($0.id) } ?? PostoDisco(riquadro: da)
    }

    private var righe: [(String, String)] { Array((scheda == 0 ? disco : stampa).filter { !$0.1.isEmpty }.prefix(5)) }

    private var informazioni: some View {
        VStack(spacing: 4) {
            Text(titolo).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            if !artista.isEmpty { Text(artista).font(.system(size: 14)).foregroundStyle(Theme.muted).lineLimit(1) }
            HStack(spacing: 8) {
                Text(prezzo).font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.money).monospacedDigit()
                if !nota.isEmpty { Text(nota).font(.system(size: 13)).foregroundStyle(Theme.muted) }
                if let variazione { PastigliaVariazione(percento: variazione.percento, giorni: variazione.giorni) }
            }
            .padding(.top, 2)
            HStack(spacing: 0) {
                linguetta("Disco", 0)
                linguetta("Stampa", 1)
            }
            .padding(3)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.top, 10)
            VStack(spacing: 0) {
                ForEach(righe, id: \.0) { r in
                    HStack {
                        Text(r.0).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(r.1).fontWeight(.semibold).lineLimit(1)
                    }
                    .font(.system(size: 14))
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tasti) { t in
                    GeometryReader { b in
                        Button(t.nome) {
                            let f = b.frame(in: .global)
                            t.azione(CGPoint(x: f.midX, y: f.midY))
                        }
                        .buttonStyle(TastoBordoStyle(grassetto: t.acceso))
                    }
                    .frame(height: 44)
                }
                if elimina != nil {
                    Button(conferma ? "Conferma" : "Elimina") { toccaElimina() }.buttonStyle(TastoRossoStyle())
                }
            }
            .padding(.top, 12)
        }
    }

    private func linguetta(_ nome: String, _ k: Int) -> some View {
        Button { Suoni.tocco(); scheda = k } label: {
            Text(nome).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(scheda == k ? Color.white : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(scheda == k ? Color.white.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toccaElimina() {
        guard let elimina else { return }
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

    /// Il vinile rientra e la copertina torna al suo posto nella fila; quando ci arriva, il disco della fila prende il suo posto
    /// nello stesso fotogramma.
    private func esci() {
        guard !chiuso else { return }
        chiuso = true
        Suoni.tocco()
        withAnimation(.easeOut(duration: 0.14)) { dati = false }
        withAnimation(.easeOut(duration: 0.18)) { fuori = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            volo.torna {
                fila?.scena.atterra()
                chiudi()
            }
        }
    }
}

// V113 · Le parti che si muovono a ogni fotogramma sono viste loro: il resto della pagina (dati, schede, tasti) non si rifà.

/// Il buio dietro la pagina: arriva e se ne va con la copertina. Un tocco chiude.
private struct VeloFuori: View {
    let volo: VoloDisco
    let tocco: () -> Void

    var body: some View {
        Color.black.opacity(0.9 * volo.p * (1 - 0.55 * volo.tirato))
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { tocco() }
    }
}

/// I dati sotto la copertina scendono e sfumano con il dito.
private struct SegueIlDito: ViewModifier {
    let volo: VoloDisco

    func body(content: Content) -> some View {
        content
            .opacity(1 - volo.tirato)
            .offset(y: volo.giu * 0.6)
    }
}

/// La copertina con la sua costina e, dietro, il vinile: un oggetto solo, dal suo posto nella fila al primo piano e ritorno.
private struct BustaFuori: View {
    let volo: VoloDisco
    let copertina: URL?
    let fila: FilaDisco?
    let etichetta: String
    let titolo: String
    let fuori: Bool
    let lato: CGFloat
    let fine: CGPoint
    let origine: CGPoint
    let posto: () -> PostoDisco
    let tocco: () -> Void

    var body: some View {
        let p = CGFloat(volo.p), da = posto()
        let mezzo = lato / 2 * (1 - 0.1 * CGFloat(volo.tirato)), cy = fine.y + CGFloat(volo.giu)
        let arrivo = [CGPoint(x: fine.x - mezzo, y: cy - mezzo), CGPoint(x: fine.x + mezzo, y: cy - mezzo),
                      CGPoint(x: fine.x + mezzo, y: cy + mezzo), CGPoint(x: fine.x - mezzo, y: cy + mezzo)]
        let busta = tra(da.copertina, arrivo, p)
        // la costina resta attaccata al suo lato della copertina e si assottiglia mentre la copertina si gira verso chi guarda
        let spigolo = da.costaDestra ? [arrivo[1], arrivo[1], arrivo[2], arrivo[2]] : [arrivo[0], arrivo[0], arrivo[3], arrivo[3]]
        let costa = tra(da.costa, spigolo, p)
        let apre = min(1, p / 0.4)
        let da0 = da.visto.lowerBound * (1 - Double(apre)), a1 = 1 - (1 - da.visto.upperBound) * (1 - Double(apre))
        let ombra = (1 - da.luce) * Double(1 - p)
        ZStack(alignment: .topLeading) {
            if let t = trasformazione(lato, su: busta) {
                ZStack {
                    VinileScaffale(etichetta: etichetta, titolo: titolo, giro: .degrees(fuori ? 0 : -150))
                        .frame(width: lato * 0.955, height: lato * 0.955)
                        .offset(x: fuori ? lato * 0.44 : 0)
                        .opacity(p > 0.5 ? 1 : 0)                  // prima è tutto dentro la busta
                        .allowsHitTesting(false)
                    ZStack {
                        ImmagineRete(url: copertina, px: 750) {
                            if let i = fila?.copertina { Image(uiImage: i).resizable() } else { Theme.panel }
                        }
                        .frame(width: lato, height: lato)
                        .clipped()
                        // vicino alla fila è la stessa immagine che mostra la fila: all'arrivo non cambia niente
                        if let i = fila?.copertina, p < 0.5 { Image(uiImage: i).resizable().opacity(Double(1 - p * 2)) }
                        Color.black.opacity(ombra)
                    }
                    .frame(width: lato, height: lato)
                    .clipShape(Finestra(da: da0, a: a1, raggio: 2 * p))
                    .shadow(color: .black.opacity(0.6 * Double(p)), radius: 16, y: 10)
                    .onTapGesture { tocco() }
                }
                .frame(width: lato, height: lato)
                .projectionEffect(t)
            }
            if p < 0.995, let i = fila?.costina, let t = trasformazione(lato, su: costa) {
                Image(uiImage: i).resizable()
                    .overlay(Color.black.opacity((1 - da.luceCosta) * Double(1 - p)))
                    .frame(width: lato, height: lato)
                    .projectionEffect(t)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// I quattro angoli a metà strada, dalla fila (coordinate dello schermo) alla pagina.
    private func tra(_ a: [CGPoint], _ b: [CGPoint], _ p: CGFloat) -> [CGPoint] {
        zip(a, b).map { u, v in
            let x = u.x - origine.x, y = u.y - origine.y
            return CGPoint(x: x + (v.x - x) * p, y: y + (v.y - y) * p)
        }
    }
}

/// La parte di copertina che si vede, da sinistra a destra (0…1).
private struct Finestra: Shape {
    let da: Double, a: Double
    let raggio: CGFloat

    func path(in r: CGRect) -> Path {
        Path(roundedRect: CGRect(x: r.minX + r.width * CGFloat(da), y: r.minY, width: r.width * CGFloat(max(0, a - da)), height: r.height),
             cornerRadius: raggio, style: .continuous)
    }
}

// MARK: - Condividi un link (il foglio di Apple)

struct FoglioLink: UIViewControllerRepresentable {
    let testo: String
    let link: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [testo, link], applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
