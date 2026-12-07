import Observation
import QuartzCore
import RealityKit
import simd
import SwiftUI
import UIKit

/// V104 · LO SCAFFALE 3D della Collection (al posto della Pila), come nel mock-up approvato:
///   le costine in fila su un arco leggero, con la riga verde dove poggiano;
///   due dita che si allargano: le costine girano e mostrano le copertine (stringendo tornano costine);
///   i dischi si sfogliano al centro dello schermo: al centro la costina di taglio, ai lati le copertine a 66° verso il centro;
///   un dito di lato: la fila segue il dito, lasciando continua con la spinta e si ferma su un disco;
///   tocco su una costina: si apre lì; tocco su una copertina: quel disco si sceglie.
/// La scena è RealityKit; il movimento si calcola a ogni fotogramma (fino a 120 al secondo) fuori da SwiftUI.
/// V105 · lo stesso scaffale serve anche al Digging di Cerca: la scena lavora su `DiscoScaffale` (non più solo sui dischi
/// della Collection), avvisa quando la fila si ferma e sa portare un disco al centro.

// MARK: - Un disco per lo scaffale

/// Quello che lo scaffale deve sapere di un disco: vale per la Collection e per il Digging.
struct DiscoScaffale: Identifiable, Hashable {
    let id: Int
    let artista: String
    let titolo: String
    let etichetta: String
    let formato: String
    let copertina: URL?
}

extension DiscoColl {
    var perScaffale: DiscoScaffale {
        DiscoScaffale(id: id, artista: artista, titolo: titolo, etichetta: etichetta, formato: formato, copertina: copertina ?? miniatura)
    }
}

// MARK: - Quello che la pagina vede

@MainActor @Observable final class ScaffaleStato {
    /// Il disco al centro (per la riga col nome sotto lo scaffale).
    var foco = 0
    /// true = copertine, false = costine.
    var copertine = false
    /// La fila è ferma (né dito, né spinta, né assestamento).
    var fermo = true
}

// MARK: - Un disco nella scena

@MainActor final class DiscoScena {
    let indice: Int
    let w: Float, h: Float, t: Float
    let radice = Entity()
    let copertina: ModelEntity
    let costaDestra: ModelEntity
    let costaSinistra: ModelEntity
    var texCop: TextureResource?
    var texCosta: TextureResource?
    var luceCop = -1
    var luceCosta = -1
    var ry: Float = 0

    init(indice: Int, w: Float, h: Float, t: Float) {
        self.indice = indice; self.w = w; self.h = h; self.t = t
        let scuro = UnlitMaterial(color: UIColor(white: 0.07, alpha: 1))
        let corpo = ModelEntity(mesh: .generateBox(width: w, height: h, depth: t), materials: [scuro])
        copertina = ModelEntity(mesh: .generatePlane(width: w, height: h), materials: [UnlitMaterial(color: UIColor(white: 0.13, alpha: 1))])
        copertina.position = SIMD3<Float>(0, 0, t / 2 + 0.0008)
        costaDestra = ModelEntity(mesh: .generatePlane(width: t, height: h), materials: [UnlitMaterial(color: UIColor(white: 0.16, alpha: 1))])
        costaDestra.position = SIMD3<Float>(w / 2 + 0.0008, 0, 0)
        costaDestra.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0))
        costaSinistra = ModelEntity(mesh: .generatePlane(width: t, height: h), materials: [UnlitMaterial(color: UIColor(white: 0.16, alpha: 1))])
        costaSinistra.position = SIMD3<Float>(-w / 2 - 0.0008, 0, 0)
        costaSinistra.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(0, 1, 0))
        radice.addChild(corpo); radice.addChild(copertina); radice.addChild(costaDestra); radice.addChild(costaSinistra)
    }

    /// La luce cambia con l'angolo: si ritocca il materiale solo quando cambia davvero (a scatti di 1/24).
    func illumina(copertina lc: Float, costa ls: Float) {
        let a = Int((lc * 24).rounded()), b = Int((ls * 24).rounded())
        if a != luceCop {
            luceCop = a
            copertina.model?.materials = [Self.materiale(texCop, luce: CGFloat(a) / 24, fondo: 0.13)]
        }
        if b != luceCosta {
            luceCosta = b
            let m = Self.materiale(texCosta, luce: CGFloat(b) / 24, fondo: 0.16)
            costaDestra.model?.materials = [m]; costaSinistra.model?.materials = [m]
        }
    }

    static func materiale(_ tex: TextureResource?, luce: CGFloat, fondo: CGFloat) -> UnlitMaterial {
        guard let tex else { return UnlitMaterial(color: UIColor(white: fondo * luce, alpha: 1)) }
        var m = UnlitMaterial()
        m.color = .init(tint: UIColor(white: luce, alpha: 1), texture: .init(tex))
        return m
    }
}

// MARK: - La scena e il suo movimento

@MainActor final class ScaffaleScena: NSObject {
    enum Fase { case fermo, dito, spinta, assesta, pizzico }

    let stato = ScaffaleStato()
    let radice = Entity()
    private let camera = PerspectiveCamera()
    private var riga: [ModelEntity] = []
    private var link: CADisplayLink?
    private var usi = 0                                    // in quante viste è a schermo (girando il telefono, per un attimo due)

    // i dischi
    private(set) var dischi: [DiscoScaffale] = []
    /// V105 · la fila si è fermata su questo disco (il Digging fa partire la sua traccia).
    var fermato: (@MainActor (Int) -> Void)?
    private var meta: Int?                                 // il disco chiesto con `porta` (vale fino alla prossima fermata)
    private var senzaAvviso = false                        // la fila si riassesta perché è girato il telefono: non è una fermata
    private var grandi: [Int: URL] = [:]                   // copertine migliori arrivate dopo (dalla scheda del disco)
    private var misure: [SIMD3<Float>] = []                 // larghezza, altezza, spessore
    private var posW: [Float] = []                         // le costine attaccate
    private var pos: [Float] = []                          // adesso
    private var vivi: [Int: DiscoScena] = [:]
    private var inCarico: Set<URL> = []
    private static var copertine: [URL: TextureResource] = [:]
    private static var ordine: [URL] = []
    private static var colori: [URL: UIColor] = [:]

    // il movimento
    private var fase = Fase.fermo
    private var ai: Float = 0, ax: Float = 0, axT: Float = 0, axV: Float = 0, vx: Float = 0
    private var c: Float = 0, cT: Float = 0, cV: Float = 0
    private var apri: Float = 0, apriT: Float = 0, apriV: Float = 0
    private var shRaw: Float = 0, lo: Float = 0, hi: Float = 0, centro: Float = 0
    private var sporco = true
    private var ax0: Float = 0, apri0: Float = 0
    private var ignoraDito = false
    private var fuoriBordo = false
    private var ultimoTic = CACurrentMediaTime()

    // l'inquadratura
    private var W: CGFloat = 0, H: CGFloat = 0
    private var largo = false
    private var D: Float = 4, R: Float = 4, pxU: Float = 100, halfW: Float = 1
    private let occhioY: Float = 0.04
    private var miraY: Float = -0.03
    private let pavimento: Float = -0.5
    private let tn = Float(tan(11.0 * Double.pi / 180))

    // la vibrazione
    private let tic = UISelectionFeedbackGenerator()
    private let morbido = UIImpactFeedbackGenerator(style: .soft)
    private let medio = UIImpactFeedbackGenerator(style: .medium)
    private let secco = UIImpactFeedbackGenerator(style: .rigid)

    override init() {
        super.init()
        camera.camera.fieldOfViewInDegrees = 22
        radice.addChild(camera)
    }

    // MARK: vita

    func avvia() {
        usi += 1
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(giro(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        tic.prepare()
        sporco = true
    }

    func ferma() {
        usi = max(0, usi - 1)
        guard usi == 0 else { return }
        link?.invalidate()
        link = nil
    }

    /// `copertine`: la prima volta parte con le copertine aperte sul primo disco (il Digging).
    func metti(_ nuovi: [DiscoScaffale], copertine: Bool = false) {
        let vecchi = dischi.map(\.id), ids = nuovi.map(\.id)
        guard ids != vecchi else { return }
        // V105 · dischi aggiunti in coda (le pagine dopo del Digging): la fila non si tocca, si allunga soltanto
        if !vecchi.isEmpty, ids.count > vecchi.count, Array(ids.prefix(vecchi.count)) == vecchi {
            for d in nuovi[vecchi.count...] {
                let m = Self.misura(d.formato)
                if let ultimo = misure.last, let x = posW.last { posW.append(x + (ultimo.z + m.z) / 2 + 0.012) } else { posW.append(0) }
                misure.append(m)
            }
            dischi = nuovi
            while pos.count < posW.count { pos.append((pos.last ?? 0) + 0.27) }     // il passo vero lo rifà `disponi`
            sporco = true
            return
        }
        let prima = dischi.isEmpty
        dischi = nuovi
        misure = nuovi.map { Self.misura($0.formato) }
        posW = []
        var x: Float = 0
        for i in misure.indices {
            if i > 0 { x += (misure[i - 1].z + misure[i].z) / 2 + 0.012 }
            posW.append(x)
        }
        pos = posW
        for d in vivi.values { d.radice.removeFromParent() }
        vivi = [:]
        meta = nil
        let n = Float(max(0, nuovi.count - 1))
        if prima, copertine {
            apri = 1; apriT = 1; stato.copertine = true
            ai = 0; ax = 0; axT = 0; c = 0; cT = 0
            fase = .fermo
        } else if prima {
            apri = 0; apriT = 0; stato.copertine = false
            fase = .fermo
            partenza()
        } else {
            c = min(max(0, c), n); cT = c
            ai = (apriT >= 0.5 ? c.rounded() : c); ax = 0; axT = 0
            if apriT >= 0.5 { c = ai; cT = ai }
            fase = .fermo
        }
        sporco = true
    }

    /// La prima volta: le costine, dal disco più recente a sinistra (o tutte in mezzo, se ci stanno).
    private func partenza() {
        guard !posW.isEmpty, W > 0 else { ai = 0; ax = 0; axT = 0; c = 0; cT = 0; return }
        let l = limiti(posW, 0)
        ai = 0; ax = posW[0] + l.1; axT = ax
        c = min(max(0, indice(posW, -l.1)), Float(posW.count - 1)); cT = c
    }

    func misuraSchermo(_ size: CGSize) {
        guard size.width > 2, size.height > 2, size.width != W || size.height != H else { return }
        let primaVolta = W == 0
        W = size.width; H = size.height
        largo = W > H * 1.25
        let asp = Float(W / H)
        let fH: Float = largo ? 0.73 : 0.55, fW: Float = largo ? 0.44 : 0.62     // V106: dischi più alti (+10%)
        D = max(1 / (fH * 2 * tn), 1 / (fW * 2 * tn * asp))
        miraY = largo ? 0.03 : -0.04
        halfW = D * tn * asp
        R = max(3.4, halfW * 3)
        pxU = Float(H) / (2 * D * tn)
        camera.look(at: SIMD3<Float>(0, miraY, 0), from: SIMD3<Float>(0, occhioY, D), relativeTo: nil)
        disegnaRiga()
        if primaVolta, apriT < 0.5, fase == .fermo { partenza() }
        else if apriT < 0.5, fase == .fermo { assesta(0); senzaAvviso = true }
        sporco = true
    }

    /// 12" alto 1; 10" e 7" più bassi; lo spessore dal formato (un doppio è più spesso).
    static func misura(_ formato: String) -> SIMD3<Float> {
        let f = formato.lowercased()
        let h: Float = f.contains("7\"") ? 0.59 : (f.contains("10\"") ? 0.82 : 1)
        var n: Float = 1
        if let x = f.firstIndex(where: { $0 == "×" || $0 == "x" }), x > f.startIndex,
           let q = Float(String(f[f.index(before: x)])) { n = min(4, max(1, q)) }
        let t: Float = min(0.08, 0.022 + 0.016 * (f.contains("7\"") ? 0.6 : (0.85 * n + 0.15)))   // V106: costine più strette
        return SIMD3<Float>(h, h, t)
    }

    // MARK: conti di base

    private func posA(_ P: [Float], _ f: Float) -> Float {
        let n = P.count
        guard n > 1 else { return 0 }
        let i = min(max(0, Int(f.rounded(.down))), n - 2)
        return P[i] + (P[i + 1] - P[i]) * (f - Float(i))
    }

    /// L'indice (con la virgola) del disco che sta nel punto x della fila.
    private func indice(_ P: [Float], _ x: Float) -> Float {
        let n = P.count
        guard n > 1 else { return 0 }
        if x <= P[0] { let p = P[1] - P[0]; return (x - P[0]) / (p == 0 ? 1 : p) }
        if x >= P[n - 1] { let p = P[n - 1] - P[n - 2]; return Float(n - 1) + (x - P[n - 1]) / (p == 0 ? 1 : p) }
        var a = 0, b = n - 1
        while b - a > 1 { let m = (a + b) / 2; if P[m] <= x { a = m } else { b = m } }
        let p = P[b] - P[a]
        return Float(a) + (x - P[a]) / (p == 0 ? 1 : p)
    }

    private func elastico(_ d: Float) -> Float { 0.5 * d / (1 + d) }

    /// Copertine: dal primo all'ultimo al centro. Costine: dentro lo schermo (o in mezzo, se ci stanno tutte).
    private func limiti(_ P: [Float], _ a: Float) -> (Float, Float) {
        guard let primo = P.first, let ultimo = P.last else { return (0, 0) }
        if a >= 0.5 { return (-ultimo, -primo) }
        let E = halfW * 0.94
        let l = primo - misure[0].z / 2, r = ultimo + misure[misure.count - 1].z / 2
        if r - l <= 2 * E { let m = -(l + r) / 2; return (m, m) }
        return (E - r, -E - l)
    }

    // MARK: il fotogramma

    @objc private func giro(_ l: CADisplayLink) {
        let dt = Float(min(0.034, max(0.004, l.targetTimestamp - l.timestamp)))
        let mosso = passo(dt)
        if mosso || sporco { disponi(); sporco = false }
        let f = fase == .fermo
        if stato.fermo != f { stato.fermo = f }
    }

    private func molla(_ x: inout Float, _ v: inout Float, _ T: Float, _ k: Float, _ dt: Float) -> Bool {
        if abs(T - x) < 0.0006, abs(v) < 0.003 { x = T; v = 0; return false }
        v += (k * (T - x) - 2 * k.squareRoot() * v) * dt
        x += v * dt
        return true
    }

    private func passo(_ dt: Float) -> Bool {
        guard !dischi.isEmpty else { return false }
        var m = fase == .dito || fase == .pizzico
        if fase == .spinta {
            ax += vx * dt; vx *= exp(-dt * 3.4); m = true
            let fuori = shRaw > hi + 0.02 || shRaw < lo - 0.02
            if abs(vx) < 0.45 || fuori {
                if fuori, !fuoriBordo { fuoriBordo = true; secco.impactOccurred() }
                assesta(fuori ? 0 : vx)
            }
        }
        if fase == .dito || fase == .spinta { cT = min(max(0, centro), Float(dischi.count - 1)) }   // si sfogliano al centro
        if fase == .assesta {
            if molla(&ax, &axV, axT, 170, dt) { m = true } else {
                fase = .fermo; fuoriBordo = false
                let k = min(max(0, meta ?? Int(cT.rounded())), dischi.count - 1)
                meta = nil
                if !senzaAvviso { fermato?(k) }
                senzaAvviso = false
            }
        }
        if molla(&c, &cV, cT, 420, dt) { m = true }
        if fase != .pizzico, molla(&apri, &apriV, apriT, 115, dt) { m = true }
        return m
    }

    /// Si ferma: con le copertine su un disco al centro, con le costine dentro lo schermo.
    private func assesta(_ v: Float) {
        let n = dischi.count
        guard n > 0, pos.count == n else { return }
        senzaAvviso = false
        let cR = indice(pos, -shRaw)
        if apriT >= 0.5 {
            let k = min(max(0, Int((cR + v * 0.05).rounded())), n - 1)
            ai = Float(k); ax = pos[k] + shRaw; axT = 0; cT = Float(k)
        } else {
            let l = limiti(posW, 0)
            let a = min(max(-0.5, cR), Float(n) - 0.5)
            let sW = min(max(l.0, -posA(posW, a)), l.1)
            ai = a; ax = posA(pos, a) + shRaw; axT = posA(posW, a) + sW
            cT = min(max(0, indice(posW, -sW)), Float(n - 1))
        }
        axV = 0; vx = 0; fase = .assesta
    }

    private func vaiA(_ i: Int) {
        guard pos.indices.contains(i) else { return }
        ai = Float(i); ax = pos[i] + shRaw; axV = 0; axT = 0; cT = Float(i); fase = .assesta
        senzaAvviso = false
    }

    /// V105 · Porta il disco `i` al centro (i tasti ✕ e carrello del Digging). Con le costine la fila resta dentro lo schermo.
    func porta(_ i: Int) {
        let n = dischi.count
        guard n > 0, pos.count == n else { return }
        let k = min(max(0, i), n - 1)
        if apriT >= 0.5 { vaiA(k); return }
        let l = limiti(posW, 0)
        let sW = min(max(l.0, -posW[k]), l.1)
        ai = Float(k); ax = pos[k] + shRaw; axT = posW[k] + sW
        cT = min(max(0, indice(posW, -sW)), Float(n - 1))
        axV = 0; vx = 0; fase = .assesta
        meta = k; senzaAvviso = false
    }

    /// V105 · Una copertina migliore per un disco (dalla sua scheda): prende il posto di quella piccola.
    func migliora(_ id: Int, _ url: URL) {
        guard let k = dischi.firstIndex(where: { $0.id == id }), dischi[k].copertina != url, grandi[id] != url else { return }
        grandi[id] = url
        let disco = dischi[k]
        if let t = Self.copertine[url] {
            if let d = vivi[k] { d.texCop = t; d.luceCop = -1; sporco = true }
        } else if !inCarico.contains(url) {
            inCarico.insert(url)
            Task { await self.carica(disco, url) }
        }
    }

    /// Costine ↔ copertine (dal tasto, dal pizzico o da un tocco su una costina).
    func mostraCopertine(_ si: Bool, su i: Int? = nil) {
        guard !dischi.isEmpty else { return }
        apriT = si ? 1 : 0
        if stato.copertine != si { stato.copertine = si; morbido.impactOccurred() }
        if si { vaiA(min(max(0, i ?? Int(centro.rounded())), dischi.count - 1)) } else { assesta(0) }
    }

    /// Dove sta ogni disco: angolo, passo, arco, luce.
    private func disponi() {
        let n = dischi.count
        guard n > 0, W > 0 else { return }
        let a = min(max(0, apri), 1)
        // il passo tra un disco e il prossimo: costine attaccate; copertine larghe vicino al centro e fitte ai lati
        if pos.count != n { pos = posW }
        pos[0] = 0
        for i in 1..<max(1, n) {
            let muro = (misure[i - 1].z + misure[i].z) / 2 + 0.012
            let um = Float(i) - 0.5 - c
            let vent: Float = abs(um) > 9 ? 0.27 : 0.27 + 0.15 * exp(-(um * um) / 3)
            pos[i] = pos[i - 1] + muro + (vent - muro) * a
        }
        let sh = ax - posA(pos, ai)
        let l = limiti(pos, fase == .pizzico ? a : apriT)
        var sd = sh
        if sd > l.1 { sd = l.1 + elastico(sd - l.1) } else if sd < l.0 { sd = l.0 - elastico(l.0 - sd) }
        shRaw = sh; lo = l.0; hi = l.1
        centro = indice(pos, -sd)
        // solo i dischi che si vedono stanno nella scena (una collezione può averne migliaia)
        let bordo = halfW * 1.25
        let primo = max(0, Int(indice(pos, -bordo - sd).rounded(.down)) - 1)
        let ultimo = min(n - 1, Int(indice(pos, bordo - sd).rounded(.up)) + 1)
        for (i, d) in vivi where i < primo - 4 || i > ultimo + 4 {
            d.radice.removeFromParent(); vivi[i] = nil
        }
        if primo <= ultimo {
            for i in primo...ultimo {
                let d = vivo(i)
                let u = Float(i) - c
                let o = abs(u) > 4 ? 0 : exp(-(u * u) / 0.3)
                let base = 66 - 3 * exp(-(u * u) / 7)
                let angF = (base + (90 - base) * o) * .pi / 180
                let ang = .pi / 2 + (angF - .pi / 2) * a
                d.ry = (u >= 0 ? -1 : 1) * ang              // le copertine guardano il centro, la costina sta sul bordo esterno
                let xl = pos[i] + sd, th = xl / R
                d.radice.position = SIMD3<Float>(R * sin(th), pavimento + d.h / 2, -R * (1 - cos(th)))
                d.radice.orientation = simd_quatf(angle: d.ry + th * (1 - a), axis: SIMD3<Float>(0, 1, 0))
                let bordi = 1 - 0.42 * min(1, max(0, (abs(xl) / halfW - 0.55) / 0.5))
                d.illumina(copertina: (0.62 + 0.38 * pow(max(0, cos(d.ry)), 0.75)) * bordi,
                           costa: (0.5 + 0.5 * abs(sin(d.ry))) * bordi)
            }
        }
        let k = min(max(0, Int((a >= 0.5 ? c : centro).rounded())), n - 1)
        if k != stato.foco {
            stato.foco = k
            let ora = CACurrentMediaTime()
            if ora - ultimoTic > 0.03, fase != .fermo {
                tic.selectionChanged(); tic.prepare()          // V106: niente suono mentre scorrono, solo la vibrazione
                ultimoTic = ora
            }
        }
    }

    // MARK: i dischi nella scena, le copertine e le costine

    private func vivo(_ i: Int) -> DiscoScena {
        if let d = vivi[i] { return d }
        let m = misure[i]
        let d = DiscoScena(indice: i, w: m.x, h: m.y, t: m.z)
        vivi[i] = d
        radice.addChild(d.radice)
        let disco = dischi[i]
        let url = grandi[disco.id] ?? disco.copertina
        if let url, let t = Self.copertine[url] {
            d.texCop = t
        } else if let url, !inCarico.contains(url) {
            inCarico.insert(url)
            Task { await self.carica(disco, url) }
        }
        Task { await self.vestiCosta(disco, colore: url.flatMap { Self.colori[$0] }) }
        return d
    }

    private func carica(_ disco: DiscoScaffale, _ url: URL) async {
        defer { inCarico.remove(url) }
        guard let risposta = try? await URLSession.shared.data(from: url) else { return }
        let dati = risposta.0
        // la foto si apre e si rimpicciolisce fuori dal filo principale: lo scaffale non deve mai fermarsi
        let pronta = await Task.detached(priority: .utility) { () -> CGImage? in
            guard let im = UIImage(data: dati) else { return nil }
            let lato: CGFloat = 420
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
            return UIGraphicsImageRenderer(size: CGSize(width: lato, height: lato), format: fmt).image { _ in
                im.draw(in: CGRect(x: 0, y: 0, width: lato, height: lato))
                UIColor(white: 0, alpha: 0.3).setStroke()
                UIBezierPath(rect: CGRect(x: 1, y: 1, width: lato - 2, height: lato - 2)).stroke()      // il bordo della busta
            }.cgImage
        }.value
        guard let cg = pronta,
              let tex = try? await TextureResource(image: cg, options: .init(semantic: .color)) else { return }
        Self.copertine[url] = tex
        Self.ordine.append(url)
        if Self.ordine.count > 220 { let via = Self.ordine.removeFirst(); Self.copertine[via] = nil }
        let colore = Self.coloreBordo(cg)
        Self.colori[url] = colore
        // se nel frattempo è arrivata una copertina migliore, questa (più piccola) non la sostituisce
        guard (grandi[disco.id] ?? disco.copertina) == url else { return }
        if let k = dischi.firstIndex(where: { $0.id == disco.id }), let d = vivi[k] {
            d.texCop = tex; d.luceCop = -1; sporco = true
        }
        await vestiCosta(disco, colore: colore)
    }

    /// Il colore della costina: la media del bordo sinistro della copertina.
    private static func coloreBordo(_ cg: CGImage) -> UIColor {
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let striscia = cg.cropping(to: CGRect(x: 0, y: 0, width: max(1, cg.width / 20), height: cg.height)) else { return UIColor(white: 0.16, alpha: 1) }
        ctx.interpolationQuality = .medium
        ctx.draw(striscia, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }

    /// La costina: «Artista • Titolo» dall'alto in basso, l'etichetta in fondo, sul colore del bordo della copertina.
    private func vestiCosta(_ disco: DiscoScaffale, colore: UIColor?) async {
        let fondo = colore ?? UIColor(white: 0.16, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        fondo.getRed(&r, green: &g, blue: &b, alpha: &al)
        let chiaro = 0.299 * r + 0.587 * g + 0.114 * b > 0.59
        let ink = chiaro ? UIColor(white: 0.07, alpha: 1) : UIColor.white
        let punto = chiaro ? UIColor(red: 0.04, green: 0.62, blue: 0.05, alpha: 1) : UIColor(red: 0.22, green: 1, blue: 0.08, alpha: 1)
        let lw: CGFloat = 64, lh: CGFloat = 512
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let im = UIGraphicsImageRenderer(size: CGSize(width: lw, height: lh), format: fmt).image { ctx in
            let cg = ctx.cgContext
            fondo.setFill(); cg.fill(CGRect(x: 0, y: 0, width: lw, height: lh))
            // il cartone: più scuro sui due spigoli
            UIColor(white: 0, alpha: 0.22).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: 6, height: lh)); cg.fill(CGRect(x: lw - 6, y: 0, width: 6, height: lh))
            cg.translateBy(x: lw / 2, y: 0); cg.rotate(by: .pi / 2)                       // si legge dall'alto in basso
            let grassetto = UIFont.systemFont(ofSize: 24, weight: .bold), normale = UIFont.systemFont(ofSize: 24, weight: .regular)
            let piccolo = UIFont.systemFont(ofSize: 14, weight: .bold)
            let eti = NSAttributedString(string: disco.etichetta.uppercased(),
                                         attributes: [.font: piccolo, .foregroundColor: ink.withAlphaComponent(0.7)])
            let wEti = min(110, eti.size().width)
            let fine = lh - 26 - wEti - 18
            let testo = NSMutableAttributedString(string: disco.artista.isEmpty ? disco.titolo : disco.artista,
                                                  attributes: [.font: grassetto, .foregroundColor: ink])
            if !disco.artista.isEmpty {
                testo.append(NSAttributedString(string: "  •  ", attributes: [.font: grassetto, .foregroundColor: punto]))
                testo.append(NSAttributedString(string: disco.titolo, attributes: [.font: normale, .foregroundColor: ink]))
            }
            let stile = NSMutableParagraphStyle(); stile.lineBreakMode = .byTruncatingTail
            testo.addAttribute(.paragraphStyle, value: stile, range: NSRange(location: 0, length: testo.length))
            testo.draw(with: CGRect(x: 22, y: -grassetto.lineHeight / 2, width: max(10, fine - 22), height: grassetto.lineHeight),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            eti.draw(with: CGRect(x: lh - 26 - wEti, y: -piccolo.lineHeight / 2, width: wEti, height: piccolo.lineHeight),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
        guard let cg = im.cgImage, let tex = try? await TextureResource(image: cg, options: .init(semantic: .color)) else { return }
        if let k = dischi.firstIndex(where: { $0.id == disco.id }), let d = vivi[k] {
            d.texCosta = tex; d.luceCosta = -1; sporco = true
        }
    }

    /// La riga verde dove poggiano i dischi, sull'arco; si spegne verso i bordi.
    private func disegnaRiga() {
        for e in riga { e.removeFromParent() }
        riga = []
        let th = min(1.3, halfW * 1.2 / R), n = 48
        let passoT = 2 * th / Float(n)
        for j in 0..<n {
            let t = -th + passoT * (Float(j) + 0.5)
            let f = pow(cos(t / th * .pi / 2), 1.4)
            let e = ModelEntity(mesh: .generateBox(width: R * passoT * 1.04, height: 0.009, depth: 0.004),
                                materials: [UnlitMaterial(color: UIColor(red: 0.224 * CGFloat(f), green: CGFloat(f), blue: 0.078 * CGFloat(f), alpha: 1))])
            e.position = SIMD3<Float>(R * sin(t), pavimento, -R * (1 - cos(t)))
            e.orientation = simd_quatf(angle: t, axis: SIMD3<Float>(0, 1, 0))
            radice.addChild(e); riga.append(e)
        }
    }

    // MARK: dallo schermo alla scena

    /// Dal punto dello schermo al punto della fila (sull'arco).
    private func aFila(_ x: CGFloat) -> Float {
        let xw = Float(x - W / 2) / pxU
        return R * asin(min(max(-1, xw / R), 1))
    }

    private func proietta(_ p: SIMD3<Float>) -> (CGPoint, Float) {
        let occhio = SIMD3<Float>(0, occhioY, D)
        let f = simd_normalize(SIMD3<Float>(0, miraY, 0) - occhio)
        let r = simd_normalize(simd_cross(f, SIMD3<Float>(0, 1, 0)))
        let u = simd_cross(r, f)
        let v = p - occhio
        let z = max(0.01, simd_dot(v, f))
        let fpx = Float(H) / 2 / tn
        return (CGPoint(x: W / 2 + CGFloat(simd_dot(v, r) / z * fpx), y: H / 2 - CGFloat(simd_dot(v, u) / z * fpx)), z)
    }

    /// Il rettangolo sullo schermo che contiene la copertina di un disco (o la sua costina, se è di taglio).
    private func riquadro(_ d: DiscoScena) -> (CGRect, Float) {
        var x0 = CGFloat.greatestFiniteMagnitude, x1 = -CGFloat.greatestFiniteMagnitude
        var y0 = CGFloat.greatestFiniteMagnitude, y1 = -CGFloat.greatestFiniteMagnitude
        var z: Float = 0
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                for sz in [Float(-1), 1] {
                    let q = d.radice.convert(position: SIMD3<Float>(sx * d.w / 2, sy * d.h / 2, sz * d.t / 2), to: nil)
                    let pr = proietta(q), p = pr.0
                    x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y); z += pr.1 / 8
                }
            }
        }
        return (CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), z)
    }

    /// Il disco sotto il dito: tra quelli che contengono il punto, il più vicino a noi.
    private func pesca(_ punto: CGPoint) -> (Int, CGRect)? {
        var meglio: (Int, CGRect, Float)?
        for (i, d) in vivi {
            let q = riquadro(d)
            guard q.0.insetBy(dx: -3, dy: 0).contains(punto) else { continue }
            if let m = meglio, m.2 <= q.1 { continue }
            meglio = (i, q.0, q.1)
        }
        return meglio.map { ($0.0, $0.1) }
    }

    // MARK: i gesti

    private func afferra(_ x: CGFloat) {
        guard !pos.isEmpty else { return }
        let f = indice(pos, aFila(x) - shRaw)
        ai = f; ax = posA(pos, f) + shRaw; vx = 0; axV = 0; fase = .dito
        meta = nil
    }

    /// Un dito: il disco sotto il dito resta sotto il dito.
    func ditoMuove(da x0: CGFloat, a x: CGFloat) {
        guard !dischi.isEmpty, !ignoraDito, fase != .pizzico else { return }
        guard abs(x - x0) > 7 || fase == .dito else { return }
        if fase != .dito { afferra(x0); ax0 = ax }
        ax = ax0 + Float(x - x0) / pxU
    }

    /// Fine del dito: se non si è mosso è un tocco (ritorna l'id del disco scelto e dove sta), altrimenti parte la spinta.
    func ditoSu(punto: CGPoint, spostato: CGFloat, velocita: CGFloat) -> (id: Int, riquadro: CGRect)? {
        if ignoraDito { ignoraDito = false; return nil }
        guard !dischi.isEmpty, fase != .pizzico else { return nil }
        if fase == .dito {
            vx = min(max(-14, Float(velocita) / pxU), 14)
            fase = .spinta
            return nil
        }
        guard spostato < 8, let preso = pesca(punto) else { return nil }
        if apriT < 0.5 { Suoni.tocco(); mostraCopertine(true, su: preso.0); return nil }
        medio.impactOccurred()
        return (dischi[preso.0].id, preso.1)
    }

    /// Due dita: allargando si aprono le copertine, stringendo tornano costine; segue le dita in ogni momento.
    func pizzico(_ scala: CGFloat, in x: CGFloat) {
        guard !dischi.isEmpty else { return }
        if fase != .pizzico {
            ignoraDito = true
            afferra(x); apri0 = apri; fase = .pizzico
        }
        let a = apri0 + Float(scala - 1) * 1.3
        apri = a < 0 ? -elastico(-a) * 0.2 : (a > 1 ? 1 + elastico(a - 1) * 0.2 : a)
    }

    func finePizzico() {
        guard fase == .pizzico else { return }
        let si = apri > (apri0 > 0.5 ? 0.78 : 0.22)
        apriV = 0; fase = .fermo
        apriT = si ? 1 : 0
        if stato.copertine != si { stato.copertine = si; morbido.impactOccurred(); Suoni.tocco() }
        assesta(0)
    }
}

// MARK: - La vista

/// V105 · La tela dello scaffale con i suoi gesti e il tasto costine ↔ copertine: la usano la Collection e il Digging.
struct TelaScaffale: View {
    let scena: ScaffaleScena
    var margineTasto: CGFloat = 0
    /// Il disco scelto (il suo id) e dove sta sullo schermo.
    let scegli: (Int, CGRect) -> Void

    var body: some View {
        GeometryReader { g in
            let area = g.frame(in: .global)
            RealityView { content in
                content.camera = .virtual
                content.add(scena.radice)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in scena.ditoMuove(da: v.startLocation.x, a: v.location.x) }
                    .onEnded { v in
                        let s = hypot(v.translation.width, v.translation.height)
                        if let scelto = scena.ditoSu(punto: v.location, spostato: s, velocita: v.velocity.width) {
                            scegli(scelto.id, scelto.riquadro.offsetBy(dx: area.minX, dy: area.minY))
                        }
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in scena.pizzico(v.magnification, in: v.startLocation.x) }
                    .onEnded { _ in scena.finePizzico() }
            )
            .onChange(of: g.size, initial: true) { _, s in scena.misuraSchermo(s) }
            .overlay(alignment: .topTrailing) {
                Button {
                    Suoni.tocco()
                    scena.mostraCopertine(!scena.stato.copertine)
                } label: {
                    Image(systemName: scena.stato.copertine ? "books.vertical" : "rectangle.stack")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(scena.stato.copertine ? "Costine" : "Copertine")
                .padding(.trailing, margineTasto)
            }
        }
    }
}

/// Lo scaffale dentro la Collection. In verticale ha sotto la riga col nome del disco al centro; in orizzontale
/// prende tutto lo schermo, con il solo tasto costine ↔ copertine in alto a destra.
struct ScaffaleColl: View {
    let dischi: [DiscoColl]
    let valore: (DiscoColl) -> Double?
    let largo: Bool
    /// Il disco scelto e dove sta sullo schermo.
    let scegli: (DiscoColl, CGRect) -> Void
    let scena: ScaffaleScena

    var body: some View {
        VStack(spacing: 2) {
            TelaScaffale(scena: scena, margineTasto: largo ? 12 : 0) { id, da in
                if let d = dischi.first(where: { $0.id == id }) { scegli(d, da) }
            }
            if !largo { lente }
        }
        .onAppear { scena.metti(dischi.map(\.perScaffale)); scena.avvia() }
        .onDisappear { scena.ferma() }
        .onChange(of: dischi.map(\.id)) { _, _ in scena.metti(dischi.map(\.perScaffale)) }
    }

    /// Il nome, «n/tot · anno · formato» e il valore del disco al centro.
    private var lente: some View {
        let k = min(max(0, scena.stato.foco), max(0, dischi.count - 1))
        let d = dischi.isEmpty ? nil : dischi[k]
        return VStack(spacing: 2) {
            Text(d?.nome ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1)
            if let d {
                let meta = ["\(k + 1)/\(dischi.count)", d.annoTesto, d.formato].filter { !$0.isEmpty }.joined(separator: " · ")
                (Text(meta) + Text(valore(d).map { " · " + soldiIT($0, "EUR") } ?? "").foregroundStyle(Theme.money).bold())
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .frame(minHeight: 38)
        .padding(.horizontal, 6)
    }
}

// MARK: - La pagina del disco in orizzontale

/// Sale dal basso sopra lo scaffale: a sinistra la copertina con il vinile che esce e sotto titolo, artista, anno e
/// genere; a destra le schede Disco / Stampa, il valore e i quattro tasti. Chiudi, o tirandola giù, torna lo scaffale.
struct PaginaDiscoLarga: View {
    let disco: DiscoColl
    let paese: String
    let valore: Double?
    let variazione: (percento: Double, giorni: Int)?
    let ascolta: () -> Void
    let forSale: () -> Void
    let condividi: () -> Void
    let elimina: () async -> Void
    let chiudi: () -> Void

    @State private var su = false
    @State private var fuori = false
    @State private var scheda = 0
    @State private var conferma = false
    @State private var giu: CGFloat = 0
    @State private var chiuso = false

    var body: some View {
        GeometryReader { g in
            let cz = min(g.size.height * 0.6, 250).rounded()
            HStack(alignment: .top, spacing: 26) {
                sinistra(cz).frame(width: cz * 1.5, alignment: .leading)
                destra
            }
            .padding(.top, 14).padding(.bottom, 8).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.black.ignoresSafeArea())
            .offset(y: su ? giu : g.size.height + 60)
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in giu = max(0, v.translation.height) }
                    .onEnded { v in
                        if v.translation.height > 70 { esci() } else { withAnimation(.easeOut(duration: 0.2)) { giu = 0 } }
                    }
            )
        }
        .onAppear {
            withAnimation(.timingCurve(0.3, 0.8, 0.2, 1, duration: 0.34)) { su = true }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.52).delay(0.3)) { fuori = true }
        }
    }

    private func sinistra(_ cz: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .leading) {
                VinileScaffale(etichetta: disco.copertina ?? disco.miniatura)
                    .frame(width: cz * 0.96, height: cz * 0.96)
                    .rotationEffect(.degrees(fuori ? 150 : 0))
                    .offset(x: cz * 0.02 + (fuori ? cz * 0.42 : 0))
                AsyncImage(url: disco.copertina ?? disco.miniatura) { im in im.resizable().scaledToFill() } placeholder: { Theme.panel }
                    .frame(width: cz, height: cz)
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            }
            .frame(width: cz * 1.44, height: cz, alignment: .leading)
            .padding(.bottom, 6)
            Text(disco.titolo).font(.system(size: 16, weight: .bold)).lineLimit(1)
            if !disco.artista.isEmpty { Text(disco.artista).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1) }
            HStack(spacing: 6) {
                ForEach([disco.annoTesto, disco.genere].filter { !$0.isEmpty }, id: \.self) { t in
                    Text(t.uppercased()).font(Theme.mono(9, .bold)).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
                }
            }
            .padding(.top, 3)
        }
    }

    private var righe: [(String, String)] {
        let tutte: [(String, String)] = scheda == 0
            ? [("Etichetta", disco.etichetta), ("Uscita", disco.annoTesto), ("Formato", disco.formato), ("Genere", disco.genere), ("Cartella", disco.cartella)]
            : [("Etichetta", disco.etichetta), ("Paese", paese), ("Uscita", disco.annoTesto), ("Formato", disco.formato), ("Stile", disco.stile), ("Condizione", disco.condizione)]
        return tutte.filter { !$0.1.isEmpty }
    }

    private var destra: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    linguetta("Disco", 0)
                    linguetta("Stampa", 1)
                    Spacer()
                    Button("Chiudi") { esci() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                VStack(spacing: 0) {
                    ForEach(righe, id: \.0) { r in
                        HStack {
                            Text(r.0).foregroundStyle(Theme.muted)
                            Spacer()
                            Text(r.1).fontWeight(.semibold).lineLimit(1)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
                    }
                }
                HStack(spacing: 8) {
                    Text(valore.map { soldiIT($0, "EUR") } ?? "…").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.money)
                        .monospacedDigit()
                    if let variazione { PastigliaVariazione(percento: variazione.percento, giorni: variazione.giorni) }
                }
                HStack(spacing: 8) {
                    Button("Ascolta") { ascolta() }.buttonStyle(TastoBordoStyle())
                    Button("For Sale") { Suoni.tocco(); forSale() }.buttonStyle(TastoBordoStyle())
                    Button("Condividi") { Suoni.tocco(); condividi() }.buttonStyle(TastoBordoStyle())
                    Button(conferma ? "Conferma" : "Elimina") { toccaElimina() }.buttonStyle(TastoRossoStyle())
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func linguetta(_ nome: String, _ k: Int) -> some View {
        Button(nome) { Suoni.tocco(); scheda = k }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(scheda == k ? Theme.accent : Theme.muted)
            .padding(.horizontal, 16).frame(height: 30)
            .overlay(Capsule().stroke(scheda == k ? Theme.accent : Theme.accent.opacity(0.3), lineWidth: 1))
            .contentShape(Capsule())
            .buttonStyle(.plain)
    }

    private func toccaElimina() {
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
        withAnimation(.easeIn(duration: 0.3)) { su = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            await elimina()
            chiudi()
        }
    }

    private func esci() {
        guard !chiuso else { return }
        chiuso = true
        Suoni.tocco()
        withAnimation(.easeIn(duration: 0.3)) { su = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            chiudi()
        }
    }
}

/// Il vinile che esce dalla busta: nero, con i solchi e al centro l'etichetta presa dalla copertina.
struct VinileScaffale: View {
    let etichetta: URL?

    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(Color(white: 0.05))
                ForEach(0..<7, id: \.self) { i in
                    Circle().stroke(Color.white.opacity(i % 2 == 0 ? 0.07 : 0.03), lineWidth: 1)
                        .padding(d * (0.04 + 0.045 * CGFloat(i)))
                }
                Circle().fill(AngularGradient(colors: [.clear, Color.white.opacity(0.1), .clear, .clear, Color.white.opacity(0.08), .clear, .clear],
                                              center: .center))
                AsyncImage(url: etichetta) { im in im.resizable().scaledToFill() } placeholder: { Theme.panelHigh }
                    .frame(width: d * 0.34, height: d * 0.34)
                    .clipShape(Circle())
                Circle().fill(Color.black).frame(width: d * 0.03, height: d * 0.03)
            }
        }
    }
}
