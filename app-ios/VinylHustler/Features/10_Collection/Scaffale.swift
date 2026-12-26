import Observation
import QuartzCore
import RealityKit
import simd
import SwiftUI
import UIKit

/// V107 · LO SFOGLIO della Collection e del Digging, come nel mock-up approvato: la ruota di Plastic.
///   I dischi stanno in piedi su una ruota, con la costina verso chi guarda, come le pagine di un libro aperto.
///   Il dito gira la ruota: ogni disco passa da un lato all'altro di taglio; nessuna copertina gira su sé stessa.
///   La fila è un giro: dopo l'ultimo torna il primo. Due dita, o l'icona, chiudono le copertine in costine;
///   tocco su una costina: si apre lì; tocco su una copertina (o sul nome sotto): quel disco esce.
/// La scena è RealityKit; il movimento si calcola a ogni fotogramma (120 al secondo) fuori da SwiftUI.
/// Le misure della ruota vengono dal video di Plastic: raggio 2,407 dischi, un disco ogni 0,27, camera a 2,31.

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

/// Un disco in piedi: la costina davanti (z = 0), la copertina su tutte e due le facce che vanno in dentro, e sotto il suo riflesso.
@MainActor final class DiscoScena {
    let indice: Int
    let w: Float, h: Float, t: Float
    let radice = Entity()
    private let facce: [ModelEntity]
    private let coste: [ModelEntity]
    private let riflessi: [ModelEntity]
    private let riflessiCosta: [ModelEntity]
    var texCop: TextureResource?
    var texCosta: TextureResource?
    var luceCop = -1
    var luceCosta = -1
    var th: Float = 0

    init(indice: Int, w: Float, h: Float, t: Float) {
        self.indice = indice; self.w = w; self.h = h; self.t = t
        let forme = Self.forme(w, h, t)
        let corpo = ModelEntity(mesh: forme.corpo, materials: [UnlitMaterial(color: UIColor(white: 0.05, alpha: 1))])
        corpo.position = SIMD3<Float>(0, h / 2, -w / 2)
        func faccia(_ lato: Float, _ y: Float, _ giu: Bool = false) -> ModelEntity {
            let e = ModelEntity(mesh: giu ? forme.facciaGiu : forme.faccia, materials: [UnlitMaterial(color: UIColor(white: 0.13, alpha: 1))])
            e.position = SIMD3<Float>(lato * (t / 2 + 0.0006), y, -w / 2)
            e.orientation = simd_quatf(angle: lato * .pi / 2, axis: SIMD3<Float>(0, 1, 0))
            return e
        }
        func costa(_ y: Float, _ giu: Bool = false) -> ModelEntity {
            let e = ModelEntity(mesh: giu ? forme.costaGiu : forme.costa, materials: [UnlitMaterial(color: UIColor(white: 0.16, alpha: 1))])
            e.position = SIMD3<Float>(0, y, 0.0006)
            return e
        }
        facce = [faccia(1, h / 2), faccia(-1, h / 2)]
        coste = [costa(h / 2)]
        // il riflesso: gli stessi piani sotto il pavimento, con l'immagine capovolta (la sfumatura verso il nero la mette la pagina)
        riflessi = [faccia(1, -h / 2 - 0.004, true), faccia(-1, -h / 2 - 0.004, true)]
        riflessiCosta = [costa(-h / 2 - 0.004, true)]
        radice.addChild(corpo)
        for e in facce + coste + riflessi + riflessiCosta { radice.addChild(e) }
    }

    /// V110 · Le forme di un disco: sono uguali per tutti quelli della stessa misura (12", 10", 7"), quindi si fanno una volta
    /// sola. Prima ogni disco che entrava nella ruota se ne costruiva nove nuove, proprio mentre scorreva.
    private struct Forme { let corpo, faccia, facciaGiu, costa, costaGiu: MeshResource }
    private static var pronte: [SIMD3<Float>: Forme] = [:]

    private static func forme(_ w: Float, _ h: Float, _ t: Float) -> Forme {
        let misura = SIMD3<Float>(w, h, t)
        if let f = pronte[misura] { return f }
        let f = Forme(corpo: .generateBox(width: t, height: h, depth: w),
                      faccia: .generatePlane(width: w, height: h), facciaGiu: capovolto(w, h),
                      costa: .generatePlane(width: t, height: h), costaGiu: capovolto(t, h))
        pronte[misura] = f
        return f
    }

    /// Un piano verticale come `generatePlane`, ma con l'immagine capovolta dall'alto in basso.
    private static func capovolto(_ w: Float, _ h: Float) -> MeshResource {
        var d = MeshDescriptor(name: "capovolto")
        d.positions = MeshBuffers.Positions([SIMD3<Float>(-w / 2, -h / 2, 0), SIMD3<Float>(w / 2, -h / 2, 0), SIMD3<Float>(w / 2, h / 2, 0), SIMD3<Float>(-w / 2, h / 2, 0)])
        d.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 1), count: 4))
        d.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2<Float>(0, 1), SIMD2<Float>(1, 1), SIMD2<Float>(1, 0), SIMD2<Float>(0, 0)])
        d.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return (try? MeshResource.generate(from: [d])) ?? .generatePlane(width: w, height: h)
    }

    /// La luce cambia con il posto sulla ruota: si ritocca il materiale solo quando cambia davvero (a scatti di 1/24).
    func illumina(copertina lc: Float, costa ls: Float) {
        let a = Int((lc * 24).rounded()), b = Int((ls * 24).rounded())
        if a != luceCop {
            luceCop = a
            let m = Self.materiale(texCop, luce: CGFloat(a) / 24, fondo: 0.13)
            for e in facce { e.model?.materials = [m] }
            let r = Self.materiale(texCop, luce: CGFloat(a) / 24 * 0.34, fondo: 0.13)
            for e in riflessi { e.model?.materials = [r] }
        }
        if b != luceCosta {
            luceCosta = b
            let m = Self.materiale(texCosta, luce: CGFloat(b) / 24, fondo: 0.16)
            for e in coste { e.model?.materials = [m] }
            let r = Self.materiale(texCosta, luce: CGFloat(b) / 24 * 0.34, fondo: 0.16)
            for e in riflessiCosta { e.model?.materials = [r] }
        }
    }

    static func materiale(_ tex: TextureResource?, luce: CGFloat, fondo: CGFloat) -> UnlitMaterial {
        var m = UnlitMaterial()
        if let tex {
            m.color = .init(tint: UIColor(white: luce, alpha: 1), texture: .init(tex))
        } else {
            m.color = .init(tint: UIColor(white: fondo * luce, alpha: 1))
        }
        return m
    }
}

// MARK: - La scena e il suo movimento

@MainActor final class ScaffaleScena: NSObject {
    enum Fase { case fermo, dito, scivola, libera, pizzico }

    let stato = ScaffaleStato()
    let radice = Entity()
    private let camera = PerspectiveCamera()
    private var link: CADisplayLink?
    private var usi = 0                                    // in quante viste è a schermo (girando il telefono, per un attimo due)

    // i dischi
    private(set) var dischi: [DiscoScaffale] = []
    /// V105 · la fila si è fermata su questo disco.
    var fermato: (@MainActor (Int) -> Void)?
    private var grandi: [Int: URL] = [:]                   // copertine migliori arrivate dopo (dalla scheda del disco)
    private var vivi: [Int: DiscoScena] = [:]
    private var inCarico: Set<URL> = []
    private static var copertine: [URL: TextureResource] = [:]
    private static var ordine: [URL] = []
    private static var colori: [URL: UIColor] = [:]

    // V107 · la ruota di Plastic, misurata dal loro video: raggio 2,407 dischi, un disco ogni 0,27, camera a 2,31
    private let R: Float = 2.407
    private let D: Float = 2.31
    private let passoA: Float = 0.27                       // tra due dischi, con le copertine aperte
    private let spesso: Float = 0.044                      // tutte le costine uguali e sottili
    private var passoC: Float { spesso + 0.004 }           // tra due costine, chiuse
    private let occhioY: Float = 0.52
    private let tt: Float = .pi / 2 - asin(2.407 / (2.407 + 2.31))      // fin dove la ruota si vede
    private let onda: Float = 9

    // il movimento: c = il disco al centro (con la virgola), v = dischi al secondo, a = 0 costine · 1 copertine
    // V110: con la ruota ferma l'orologio dei fotogrammi si addormenta (prima girava 120 volte al secondo anche a dischi
    // fermi, e anche con un'altra sezione davanti: batteria e calore). Lo sveglia qualunque cosa la muova.
    private var fase = Fase.fermo { didSet { if fase != .fermo { sveglia() } } }
    private var c: Float = 0, v: Float = 0, meta: Float = 0, om: Float = 10.5
    private var a: Float = 0, aS: Float = 0, aV: Float = 0, sV: Float = 0
    private var aT: Float = 0 { didSet { sveglia() } }
    private var off: Float = 0                             // dove stava la costina toccata, finché si apre
    private var sporco = true { didSet { if sporco { sveglia() } } }
    private var senzaAvviso = false
    // il dito
    private var ditoGiu = false, mosso = false, corre = false
    private var x0: CGFloat = 0, c0: Float = 0, cPrima: Float = 0, tPrima = CACurrentMediaTime()
    private var a0: Float = 0
    private var ignoraDito = false
    // il varco: i dischi si scostano attorno a quello uscito
    private var vr: Float = 0, vv: Float = 0, vi = 0
    private var vT: Float = 0 { didSet { sveglia() } }
    private(set) var uscito: Int?

    // l'inquadratura
    private var W: CGFloat = 0, H: CGFloat = 0
    private var S: Float = 100                             // l'altezza in punti del disco al centro
    private var ultimoTic = CACurrentMediaTime()
    /// Dove sta la tela sullo schermo (la scrive la vista).
    var origine = CGPoint.zero

    // la vibrazione
    private let tic = UISelectionFeedbackGenerator()
    private let morbido = UIImpactFeedbackGenerator(style: .soft)
    private let medio = UIImpactFeedbackGenerator(style: .medium)

    override init() {
        super.init()
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = 40
        camera.camera.near = 0.05
        radice.addChild(camera)
    }

    // MARK: vita

    func avvia() {
        usi += 1
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(giro(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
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

    /// `copertine`: la prima volta parte con le copertine aperte sul primo disco.
    func metti(_ nuovi: [DiscoScaffale], copertine: Bool = false) {
        let vecchi = dischi.map(\.id), ids = nuovi.map(\.id)
        guard ids != vecchi else { return }
        // dischi aggiunti in coda (le pagine dopo del Digging): la fila non si tocca, si allunga soltanto
        if !vecchi.isEmpty, ids.count > vecchi.count, Array(ids.prefix(vecchi.count)) == vecchi {
            dischi = nuovi
            sporco = true
            return
        }
        let prima = dischi.isEmpty
        dischi = nuovi
        for d in vivi.values { d.radice.removeFromParent() }
        vivi = [:]
        uscito = nil; vr = 0; vT = 0; vv = 0
        let n = Float(max(1, nuovi.count))
        if prima {
            let su: Float = copertine ? 1 : 0
            a = su; aT = su; aS = su; aV = 0; sV = 0; stato.copertine = copertine
            c = 0
        } else {
            c = Self.modulo(c.rounded(), n)
        }
        v = 0; meta = c; off = 0; fase = .fermo
        sporco = true
    }

    /// Quanto è alto il disco al centro e dove poggia, in una tela grande così (serve anche alla pagina, per la riga verde).
    static func misure(_ size: CGSize) -> (lato: CGFloat, base: CGFloat) {
        let largo = size.width > size.height * 1.25
        let lato = max(40, min(size.height * 0.84, size.width / (largo ? 2.66 : 2.4)))
        return (lato, size.height / 2 + lato * 0.52)
    }

    func misuraSchermo(_ size: CGSize) {
        guard size.width > 2, size.height > 2, size.width != W || size.height != H else { return }
        W = size.width; H = size.height
        S = Float(Self.misure(size).lato)
        camera.camera.fieldOfViewInDegrees = 2 * atan(Float(H) / (2 * S * D)) * 180 / .pi
        camera.position = SIMD3<Float>(0, occhioY, D)
        sporco = true
    }

    // MARK: conti di base

    private static func modulo(_ x: Float, _ n: Float) -> Float { let r = x.truncatingRemainder(dividingBy: n); return r < 0 ? r + n : r }
    private func mod(_ i: Int) -> Int { let n = dischi.count; return ((i % n) + n) % n }
    private func liscio(_ x: Float) -> Float { let t = min(max(0, x), 1); return t * t * (3 - 2 * t) }
    private func mx(_ p: Float, _ q: Float, _ k: Float) -> Float { p + (q - p) * k }
    /// Il disco più vicino al centro.
    private var alCentro: Int { dischi.isEmpty ? 0 : mod(Int(c.rounded())) }
    /// Quanti punti di dito per passare un disco.
    private var puntiDisco: Float { S * (a > 0.5 ? passoA : passoC) }

    // MARK: il fotogramma

    @objc private func giro(_ l: CADisplayLink) {
        let dt = Float(min(0.034, max(0.004, l.targetTimestamp - l.timestamp)))
        let mosso = passo(dt)
        if mosso || sporco { disponi(); sporco = false }
        let f = fase == .fermo
        if stato.fermo != f { stato.fermo = f }
        if !mosso, f, !sporco { l.isPaused = true }
    }

    private func sveglia() {
        if let link, link.isPaused { link.isPaused = false }
    }

    /// Una molla senza rimbalzo, a passi piccoli (resta uguale a 60 e a 120 fotogrammi).
    private func molla(_ x: inout Float, _ vel: inout Float, _ T: Float, _ o: Float, _ dt: Float) {
        let n = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Float(n)
        for _ in 0..<n { vel += (o * o * (T - x) - 2 * o * vel) * h; x += vel * h }
    }

    private func passo(_ dt: Float) -> Bool {
        guard !dischi.isEmpty else { return false }
        var m = false
        switch fase {
        case .scivola:
            // rallenta fino al disco scelto senza strappi: la molla si stringe solo negli ultimi dischi
            let n = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Float(n)
            for _ in 0..<n {
                let d = meta - c, o = mx(om, 10.5, liscio(1 - abs(d) / 1.7))
                v += (o * o * d - 2 * o * v) * h; c += v * h
            }
            m = true
            if abs(meta - c) < 0.0009, abs(v) < 0.012 { c = meta; v = 0; fermati() }
        case .libera:                                       // le costine: corrono e si fermano dove capita
            v *= exp(-dt * 2.5); c += v * dt; m = true
            if abs(v) < 0.35 { v = 0; fermati() }
        case .dito, .pizzico: m = true
        case .fermo: break
        }
        if fase != .pizzico {
            if abs(aT - a) > 0.0006 || abs(aV) > 0.004 {      // due molle in fila: parte morbida e arriva morbida
                molla(&aS, &sV, aT, 16, dt)
                molla(&a, &aV, aS, 16, dt)
                m = true
            } else if a != aT {
                a = aT; aS = aT; aV = 0; sV = 0; m = true
                if a > 0.5 { off = 0 }
            }
        }
        if abs(vT - vr) > 0.0008 || abs(vv) > 0.004 { molla(&vr, &vv, vT, 11, dt); m = true }
        return m
    }

    private func fermati() {
        let n = Float(dischi.count)
        fase = .fermo
        c = Self.modulo(c, n)
        if aT > 0.5 { c = Self.modulo(c.rounded(), n) }
        meta = c
        if !senzaAvviso { fermato?(alCentro) }
        senzaAvviso = false
    }

    private func versoDisco(_ m: Float) {
        let d = m - c
        meta = m
        om = abs(d) < 1e-4 ? 10.5 : min(max(3.4, abs(v) / abs(d)), 10.5)
        if (v < 0) != (d < 0) || v == 0 { om = max(om, 8) }
        fase = .scivola
    }

    /// Porta al centro il disco i, per la strada più corta del giro.
    private func vaiA(_ i: Int) {
        let n = Float(dischi.count)
        guard n > 0 else { return }
        var d = Self.modulo(Float(i) - c, n)
        if d > n / 2 { d -= n }
        versoDisco((c + d).rounded())
    }

    /// V105 · Porta il disco `i` al centro (i tasti ✕ e carrello del Digging).
    func porta(_ i: Int) {
        guard !dischi.isEmpty else { return }
        senzaAvviso = false
        vaiA(min(max(0, i), dischi.count - 1))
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

    /// Dove sta adesso la costina i nella fila chiusa, rispetto al centro.
    private func xCosta(_ i: Int) -> Float {
        let n = Float(dischi.count)
        var d = Self.modulo(Float(i) - c, n)
        if d > n / 2 { d -= n }
        return d * passoC
    }

    /// Costine ↔ copertine (dal tasto, dal pizzico o da un tocco su una costina): si apre dal disco scelto.
    func mostraCopertine(_ si: Bool, su i: Int? = nil) {
        guard !dischi.isEmpty else { return }
        if si {
            let j = i ?? alCentro
            off = a < 0.5 ? xCosta(j) : 0
            c = Float(j); v = 0; meta = c; fase = .fermo; aT = 1
            fermato?(j)
        } else {
            aT = 0; off = 0
        }
        if stato.copertine != si { stato.copertine = si; morbido.impactOccurred() }
        sporco = true
    }

    /// V107 · Il disco è uscito dalla fila (la sua pagina è aperta): non si disegna, quelli accanto si scostano e la ruota
    /// porta al centro il suo posto. `nil` = è tornato.
    func esce(_ id: Int?) {
        if let id, let k = dischi.firstIndex(where: { $0.id == id }) {
            uscito = k; vi = k; vT = 1
            if alCentro != k || fase != .fermo { senzaAvviso = true; vaiA(k) }
        } else {
            uscito = nil; vT = 0
        }
        sporco = true
    }

    /// Dove sta ogni disco: n è la strada fatta sul bordo della ruota dal centro in fuori, n / R il suo angolo. La ruota gira
    /// intera, i dischi tra loro stanno fermi: nessuna copertina gira su sé stessa. Chiusa, le costine si toccano.
    private func disponi() {
        let N = dischi.count
        guard N > 0, W > 0 else { return }
        let ag = min(max(0, a), 1)
        let f = Int(c.rounded(.down)), fr = c - Float(f)
        let apertura = liscio(ag * 1.6)
        let offOra = off * (1 - apertura)
        let TM = tt * 1.04, LIM = R * TM + passoA * 2
        var visti = Set<Int>()
        var vd: Float = 0, viOra = 0
        if vr > 0.0005 {
            vd = liscio(vr) * min(0.62, 0.34 / R + 0.10)
            var d = Self.modulo(Float(vi) - c, Float(N))
            if d > Float(N) / 2 { d -= Float(N) }
            viOra = Int((d + c).rounded())
        }
        func ondaA(_ q: Float) -> Float { liscio(ag * 1.6 - 0.6 * min(1, q / onda)) }      // si aprono a partire dal disco scelto
        func posa(_ i: Int, _ n: Float, _ q: Float, _ idx: Int) {
            var th = n / R
            if vd > 0, idx != viOra { th += (idx > viOra ? 1 : -1) * vd }
            guard abs(th) <= TM else { return }
            let d = vivo(i)
            visti.insert(i)
            d.th = th
            d.radice.position = SIMD3<Float>(R * sin(th), 0, R * cos(th) - R)
            d.radice.orientation = simd_quatf(angle: th, axis: SIMD3<Float>(0, 1, 0))
            d.radice.isEnabled = uscito != i
            let bordi = 1 - 0.74 * liscio((abs(th) / tt - mx(0.60, 0.66, ag)) / 0.40)       // si spengono verso i bordi
            let giro: Float = N > 2 ? liscio((Float(N) / 2 - q) / 0.9) : 1
            let luce = bordi * giro
            d.illumina(copertina: luce * (0.80 + 0.20 * liscio(abs(th) / 0.5)), costa: luce)
        }
        let nD = N / 2, nS = N - 1 - nD
        var n: Float = 0, ap: Float = 0
        if nD > 0 {
            for j in 1...nD {                                 // a destra
                let q = Float(f + j) - c, aj = ondaA(q)
                if j == 1 { n = mx(passoC * (1 - fr) + offOra, passoA * q, aj) } else { n += mx(passoC, passoA, (aj + ap) / 2) }
                if n > LIM { break }
                posa(mod(f + j), n, q, f + j); ap = aj
            }
        }
        n = 0; ap = 0
        for j in 0...max(0, nS) {                             // al centro e a sinistra
            let q = c - Float(f - j), aj = ondaA(q)
            if j == 0 { n = mx(-passoC * fr + offOra, -passoA * q, aj) } else { n -= mx(passoC, passoA, (aj + ap) / 2) }
            if n < -LIM { break }
            posa(mod(f - j), n, q, f - j); ap = aj
        }
        for (i, d) in vivi where !visti.contains(i) {
            d.radice.removeFromParent(); vivi[i] = nil
        }
        let k = alCentro
        if k != stato.foco {
            stato.foco = k
            let ora = CACurrentMediaTime()
            if ora - ultimoTic > 0.03, fase != .fermo {
                tic.selectionChanged(); tic.prepare()          // niente suono mentre scorrono, solo la vibrazione
                ultimoTic = ora
            }
        }
    }

    // MARK: i dischi nella scena, le copertine e le costine

    private func vivo(_ i: Int) -> DiscoScena {
        if let d = vivi[i] { return d }
        let h = Self.altezza(dischi[i].formato)
        let d = DiscoScena(indice: i, w: h, h: h, t: spesso)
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
        let colore = url.flatMap { Self.colori[$0] }
        if let t = Self.costine[ChiaveCosta(disco, colore)] {
            d.texCosta = t                                       // già scritta: la costina c'è subito
        } else {
            Task { await self.vestiCosta(disco, colore: colore) }
        }
        return d
    }

    /// 12" alto 1; 10" e 7" più bassi.
    static func altezza(_ formato: String) -> Float {
        let f = formato.lowercased()
        return f.contains("7\"") ? 0.59 : (f.contains("10\"") ? 0.82 : 1)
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
        // a tutti i dischi in vista con questa copertina (V110: prima solo a quello che l'aveva chiesta, e la seconda copia dello
        // stesso disco restava grigia); se nel frattempo è arrivata una copertina migliore, questa non la sostituisce
        for (k, d) in vivi where dischi.indices.contains(k) {
            let suo = dischi[k]
            guard (grandi[suo.id] ?? suo.copertina) == url else { continue }
            d.texCop = tex; d.luceCop = -1; sporco = true
            Task { await self.vestiCosta(suo, colore: colore) }
        }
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

    /// V110 · Le costine già scritte: tornando su un disco non si riscrivono (al massimo 260 in memoria).
    private struct ChiaveCosta: Hashable {
        let artista: String, titolo: String, etichetta: String, colore: UIColor?
        init(_ d: DiscoScaffale, _ c: UIColor?) { artista = d.artista; titolo = d.titolo; etichetta = d.etichetta; colore = c }
    }
    private static var costine: [ChiaveCosta: TextureResource] = [:]
    private static var ordineCostine: [ChiaveCosta] = []

    /// La costina si scrive fuori dal filo principale (prima ogni disco che entrava nella ruota fermava il movimento per scriverla).
    private func vestiCosta(_ disco: DiscoScaffale, colore: UIColor?) async {
        let chiave = ChiaveCosta(disco, colore)
        var pronta = Self.costine[chiave]
        if pronta == nil {
            let disegno = await Task.detached(priority: .userInitiated) { Self.disegnaCosta(disco, colore: colore) }.value
            guard let disegno, let tex = try? await TextureResource(image: disegno, options: .init(semantic: .color)) else { return }
            pronta = tex
            if Self.costine[chiave] == nil {
                Self.costine[chiave] = tex
                Self.ordineCostine.append(chiave)
                if Self.ordineCostine.count > 260 { Self.costine[Self.ordineCostine.removeFirst()] = nil }
            }
        }
        // se intanto è arrivata la copertina, vale la costina con il suo colore, non questa grigia
        if colore == nil, let url = grandi[disco.id] ?? disco.copertina, Self.colori[url] != nil { return }
        if let k = dischi.firstIndex(where: { $0.id == disco.id }), let d = vivi[k] {
            d.texCosta = pronta; d.luceCosta = -1; sporco = true
        }
    }

    /// La costina: «Artista • Titolo» dall'alto in basso, l'etichetta in fondo, sul colore del bordo della copertina.
    nonisolated private static func disegnaCosta(_ disco: DiscoScaffale, colore: UIColor?) -> CGImage? {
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
        return im.cgImage
    }

    // MARK: dallo schermo alla scena

    /// Dove cade sullo schermo un punto della ruota che sta all'angolo th, a `dentro` dischi dal bordo.
    private func xSchermo(_ th: Float, dentro: Float = 0) -> CGFloat {
        let r = R - dentro
        return W / 2 + CGFloat(S * D * r * sin(th) / (D + R - r * cos(th)))
    }
    private var base: CGFloat { H / 2 + CGFloat(S * occhioY) }

    /// Il riquadro sullo schermo della copertina di un disco (da dove parte la sua pagina).
    private func riquadro(_ d: DiscoScena) -> CGRect {
        let xa = xSchermo(d.th), xb = xSchermo(d.th, dentro: d.w)
        let alto = CGFloat(S * d.h)
        return CGRect(x: min(xa, xb), y: base - alto, width: max(6, abs(xa - xb)), height: alto)
    }

    /// Il disco sotto il dito. Ogni copertina si vede tra la sua costina e quella del disco prima, verso il centro:
    /// a destra del centro è il primo disco con la costina a destra del dito, a sinistra il contrario.
    private func pesca(_ p: CGPoint) -> Int? {
        guard !vivi.isEmpty, p.y > base - CGFloat(S) - 12, p.y < base + 8 else { return nil }
        let centro = alCentro
        if a < 0.5 {                                           // costine: la più vicina al dito
            var meglio: (Int, CGFloat)?
            for (i, d) in vivi where uscito != i {
                let dx = abs(xSchermo(d.th) - p.x)
                if dx < (meglio?.1 ?? 14) { meglio = (i, dx) }
            }
            return meglio?.0
        }
        if abs(p.x - W / 2) < max(17, CGFloat(S * spesso) / 2 + 4), uscito != centro { return centro }
        let destra = p.x > W / 2
        var meglio: (Int, CGFloat)?
        for (i, d) in vivi where uscito != i && i != centro && (d.th > 0) == destra {
            let dx = destra ? xSchermo(d.th) - p.x : p.x - xSchermo(d.th)
            guard dx >= -3 else { continue }
            if dx < (meglio?.1 ?? .greatestFiniteMagnitude) { meglio = (i, dx) }
        }
        return meglio?.0
    }

    // MARK: i gesti

    /// Un dito sfoglia: la ruota segue il dito.
    func ditoMuove(da inizio: CGFloat, a x: CGFloat) {
        guard !dischi.isEmpty, !ignoraDito, fase != .pizzico else { return }
        if !ditoGiu {                                          // il dito è appena sceso: se la ruota correva, la ferma al volo
            ditoGiu = true; mosso = false
            corre = fase != .fermo && abs(v) > 0.6
            if corre { fase = .dito; v = 0 }
        }
        if !mosso {
            guard abs(x - inizio) > 6 else { return }
            mosso = true; x0 = x; c0 = c; cPrima = c; tPrima = CACurrentMediaTime(); fase = .dito
        }
        c = c0 - Float(x - x0) / puntiDisco
        let ora = CACurrentMediaTime()
        if ora - tPrima > 0.03 { v = (c - cPrima) / Float(ora - tPrima); cPrima = c; tPrima = ora }
    }

    /// Fine del dito: se non si è mosso è un tocco (ritorna l'id del disco scelto e dove sta), altrimenti la ruota
    /// continua con la spinta e si ferma su un disco.
    func ditoSu(punto: CGPoint, spostato: CGFloat, velocita: CGFloat) -> (id: Int, riquadro: CGRect)? {
        let eraGiu = ditoGiu, eraMosso = mosso, correva = corre
        ditoGiu = false; mosso = false; corre = false
        if ignoraDito { ignoraDito = false; return nil }
        guard !dischi.isEmpty, fase != .pizzico else { return nil }
        if eraMosso {
            v = min(max(-46, -Float(velocita) / puntiDisco), 46)
            senzaAvviso = false
            if aT < 0.5 { fase = .libera; return nil }
            var k = (c + v * 0.30).rounded()
            if k == c0.rounded(), abs(v) > 1.3 { k += v > 0 ? 1 : -1 }      // un colpetto basta per passare al disco dopo
            versoDisco(k)
            return nil
        }
        if eraGiu, correva {
            v = 0
            if aT > 0.5 { versoDisco(c.rounded()) } else { fermati() }
            return nil
        }
        guard spostato < 8, let i = pesca(punto), let d = vivi[i] else { return nil }
        if aT < 0.5 { Suoni.tocco(); mostraCopertine(true, su: i); return nil }
        medio.impactOccurred()
        return (dischi[i].id, riquadro(d))
    }

    /// Il disco al centro e dove sta (per aprirlo dal suo nome).
    func centrale() -> (id: Int, riquadro: CGRect)? {
        guard !dischi.isEmpty, aT > 0.5, uscito == nil else { return nil }
        let i = alCentro
        let q = vivi[i].map { riquadro($0) } ?? CGRect(x: W / 2 - 3, y: base - CGFloat(S), width: 6, height: CGFloat(S))
        return (dischi[i].id, q.offsetBy(dx: origine.x, dy: origine.y))
    }

    /// Due dita: allargando si aprono le copertine, stringendo tornano costine; segue le dita in ogni momento.
    func pizzico(_ scala: CGFloat, in x: CGFloat) {
        guard !dischi.isEmpty else { return }
        if fase != .pizzico {
            ignoraDito = true
            var j = alCentro
            if a < 0.5 {
                if let h = pesca(CGPoint(x: x, y: base - 20)) { j = h }
                off = xCosta(j)
            }
            c = Float(j); v = 0; meta = c
            a0 = a; fase = .pizzico
        }
        let n = a0 + Float(scala - 1) * 1.15
        a = n < 0 ? -0.06 * (1 - exp(n * 3)) : min(1, n)
    }

    func finePizzico() {
        guard fase == .pizzico else { return }
        let si = a > (a0 > 0.5 ? 0.8 : 0.2)
        aT = si ? 1 : 0; aS = a; aV = 0; sV = 0
        fase = .fermo
        if stato.copertine != si { stato.copertine = si; morbido.impactOccurred(); Suoni.tocco() }
        if si { fermato?(alCentro) }
        sporco = true
    }
}

// MARK: - La vista

/// La tela dello sfoglio con i suoi gesti e il tasto costine ↔ copertine: la usano la Collection e il Digging.
struct TelaScaffale: View {
    let scena: ScaffaleScena
    var margineTasto: CGFloat = 0
    /// Il disco scelto (il suo id) e dove sta sullo schermo.
    let scegli: (Int, CGRect) -> Void

    var body: some View {
        GeometryReader { g in
            let area = g.frame(in: .global)
            let m = ScaffaleScena.misure(g.size)
            let _ = (scena.origine = area.origin)
            RealityView { content in
                content.camera = .virtual
                content.add(scena.radice)
            }
            .overlay(alignment: .top) {
                // il pavimento: la riga verde dove poggiano i dischi e, sotto, il riflesso che sfuma nel nero
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, Theme.accent, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(height: 1.5)
                        .shadow(color: Theme.accent.opacity(0.8), radius: 5)
                    LinearGradient(colors: [Color.black.opacity(0.25), Color.black.opacity(0.92), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: min(m.lato * 0.42, max(0, g.size.height - m.base)))
                    Color.black
                }
                .padding(.top, m.base)
                .allowsHitTesting(false)
            }
            .clipped()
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
                    Image(systemName: scena.stato.copertine ? "books.vertical" : "book")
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

/// Lo sfoglio dentro la Collection, con sotto il nome del disco al centro (un tocco sul nome lo fa uscire).
/// In orizzontale prende tutto lo schermo.
struct ScaffaleColl: View {
    let dischi: [DiscoColl]
    let valore: (DiscoColl) -> Double?
    let largo: Bool
    var valuta = "EUR"
    /// Il disco scelto e dove sta sullo schermo.
    let scegli: (DiscoColl, CGRect) -> Void
    let scena: ScaffaleScena

    var body: some View {
        VStack(spacing: 2) {
            TelaScaffale(scena: scena, margineTasto: largo ? 12 : 0) { id, da in
                if let d = dischi.first(where: { $0.id == id }) { scegli(d, da) }
            }
            LenteScaffale(dischi: dischi, valore: valore, valuta: valuta, scegli: scegli, scena: scena)
        }
        .onAppear { scena.metti(dischi.map(\.perScaffale), copertine: true); scena.avvia() }
        .onDisappear { scena.ferma() }
        .onChange(of: dischi.map(\.id)) { _, _ in scena.metti(dischi.map(\.perScaffale), copertine: true) }
    }
}

/// Il nome, «n/tot · anno · formato» e il valore del disco al centro. V110: è una vista sua, così mentre la ruota corre si
/// riscrive solo questa riga (prima, a ogni disco che passava, tutta la pagina con lo scaffale).
struct LenteScaffale: View {
    let dischi: [DiscoColl]
    let valore: (DiscoColl) -> Double?
    let valuta: String
    let scegli: (DiscoColl, CGRect) -> Void
    let scena: ScaffaleScena

    var body: some View {
        let k = min(max(0, scena.stato.foco), max(0, dischi.count - 1))
        let d = dischi.isEmpty ? nil : dischi[k]
        return VStack(spacing: 2) {
            Text(d?.nome ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1)
            if let d {
                let meta = ["\(k + 1)/\(dischi.count)", d.annoTesto, d.formato].filter { !$0.isEmpty }.joined(separator: " · ")
                (Text(meta) + Text(valore(d).map { " · " + soldiIT($0, valuta) } ?? "").foregroundStyle(Theme.money).bold())
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .frame(minHeight: 38)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture {                                          // il disco al centro si vede di costina: si apre dal nome
            if let s = scena.centrale(), let d = dischi.first(where: { $0.id == s.id }) { scegli(d, s.riquadro) }
        }
    }
}

// MARK: - La pagina del disco in orizzontale

/// Sale dal basso sopra lo scaffale: a sinistra la copertina con il vinile che esce e sotto titolo, artista, anno e
/// genere; a destra le schede Disco / Stampa, il valore e i quattro tasti. Chiudi, o tirandola giù, torna lo scaffale.
struct PaginaDiscoLarga: View {
    let disco: DiscoColl
    let paese: String
    let valore: Double?
    let valuta: String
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
                VinileScaffale(etichetta: disco.etichetta, titolo: disco.titolo, giro: .degrees(fuori ? 0 : -150))
                    .frame(width: cz * 0.96, height: cz * 0.96)
                    .offset(x: cz * 0.02 + (fuori ? cz * 0.42 : 0))
                ImmagineRete(url: disco.copertina ?? disco.miniatura, px: 750) { Theme.panel }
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
                    Text(valore.map { soldiIT($0, valuta) } ?? "…").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.money)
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
