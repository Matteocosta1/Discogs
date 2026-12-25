import SwiftUI
import UIKit

/// V107 · IL DISCO CHE ESCE, come nel mock-up approvato: la pagina del disco di Collection e Digging.
///   La copertina parte dal suo posto nella fila, viene in primo piano e il vinile esce dalla busta rotolando,
///   con i solchi, le pause tra le tracce e l'etichetta di quella stampa (il nome dell'etichetta, scritto).
///   Sotto: titolo, artista, valore, le schede Disco / Stampa e i tasti. «Chiudi», un tocco fuori o tirando giù:
///   il vinile rientra e la copertina torna al suo posto.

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
            ZStack {
                ZStack {
                    solchi
                    centro(d)
                }
                .rotationEffect(giro)
                luce(d)
                Circle().fill(Color.black).frame(width: d * 0.024, height: d * 0.024)
            }
            .frame(width: d, height: d)
            .drawingGroup()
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
            .blendMode(.plusLighter)
    }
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
    /// Da dove parte la copertina, sullo schermo.
    let da: CGRect
    let chiudi: () -> Void

    @State private var su = false
    @State private var fuori = false
    @State private var dati = false
    @State private var scheda = 0
    @State private var conferma = false
    @State private var via = false
    @State private var chiuso = false
    @State private var giu: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let area = g.frame(in: .global)
            let W = g.size.width, H = g.size.height
            let cz = min(W * 0.56, H * 0.30, 250).rounded()
            let alto = max(54, H * 0.07)
            let fine = CGPoint(x: (W - cz * 0.42) / 2, y: alto + cz / 2)
            let inizio = CGPoint(x: da.midX - area.minX, y: da.midY - area.minY)
            let tirato = min(1, giu / 260)
            ZStack(alignment: .topLeading) {
                velo(tirato)
                vinile(cz, fine)
                busta(cz, fine, inizio, tirato)
                informazioni
                    .frame(width: min(W - 32, 420))
                    .frame(maxWidth: .infinity)
                    .padding(.top, alto + cz + 18)
                    .opacity(dati ? 1 - Double(tirato) : 0)
                    .offset(y: dati ? giu * 0.6 : 10)
                Button("Chiudi") { esci() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(minWidth: 60, minHeight: 44)
                    .contentShape(Rectangle())
                    .position(x: W - 48, y: max(26, alto - 30))
                    .opacity(dati ? 1 : 0)
            }
            .gesture(
                DragGesture(minimumDistance: 14)
                    .onChanged { v in if dati { giu = max(0, v.translation.height) } }
                    .onEnded { v in
                        if v.translation.height > 90 { esci() } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { giu = 0 } }
                    }
            )
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) { su = true }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.9).delay(0.26)) { fuori = true }
            withAnimation(.easeOut(duration: 0.26).delay(0.42)) { dati = true }
        }
    }

    private func velo(_ tirato: CGFloat) -> some View {
        let buio: Double = su ? 0.9 * (1 - 0.55 * Double(tirato)) : 0
        return Color.black.opacity(buio)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { esci() }
    }

    /// Il vinile: sta dietro la busta ed esce verso destra rotolando.
    private func vinile(_ cz: CGFloat, _ fine: CGPoint) -> some View {
        let x: CGFloat = fine.x + (fuori ? cz * 0.44 : 0)
        return VinileScaffale(etichetta: etichetta, titolo: titolo, giro: .degrees(fuori ? 0 : -150))
            .frame(width: cz * 0.955, height: cz * 0.955)
            .position(x: x, y: fine.y)
            .opacity(su && !via ? 1 : 0)
            .offset(y: giu)
            .allowsHitTesting(false)
    }

    private func busta(_ cz: CGFloat, _ fine: CGPoint, _ inizio: CGPoint, _ tirato: CGFloat) -> some View {
        let lato = CGSize(width: su ? cz : max(4, da.width), height: su ? cz : da.height)
        let scala: CGFloat = (via ? 0.82 : 1) * (1 - 0.1 * tirato)
        return AsyncImage(url: copertina) { im in im.resizable().scaledToFill() } placeholder: { Theme.panel }
            .frame(width: lato.width, height: lato.height)
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .shadow(color: .black.opacity(su ? 0.6 : 0), radius: 16, y: 10)
            .scaleEffect(scala)
            .opacity(via ? 0 : 1)
            .position(su ? fine : inizio)
            .offset(y: su ? giu : 0)
            .onTapGesture { esci() }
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

    /// Il vinile rientra, poi la copertina torna al suo posto nella fila.
    private func esci() {
        guard !chiuso else { return }
        chiuso = true
        Suoni.tocco()
        withAnimation(.easeOut(duration: 0.16)) { dati = false }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.95)) { fuori = false }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.92).delay(0.16)) { su = false; giu = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            chiudi()
        }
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
