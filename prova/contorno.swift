import SwiftUI
import UIKit
enum Theme {
    static let accent = Color.green, money = Color.mint, muted = Color.gray, panel = Color(white: 0.12), line = Color.white.opacity(0.1), text = Color.white, glow = Color.green
}
@MainActor enum Suoni { static func tocco() {}; static func svuota() {} }
func soldiIT(_ v: Double, _ s: String) -> String { "\(v)" }
struct PastigliaVariazione: View { let percento: Double; let giorni: Int; var body: some View { Text("\(percento)") } }
struct TastoBordoStyle: ButtonStyle { var grassetto = false; func makeBody(configuration: Configuration) -> some View { configuration.label.frame(maxWidth: .infinity, minHeight: 44).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.green)) } }
struct TastoRossoStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.frame(maxWidth: .infinity, minHeight: 44).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red)) } }
struct DiscoColl: Identifiable, Hashable {
    let id: Int; let artista: String; let titolo: String; let etichetta: String; let formato: String
    let copertina: URL?; let miniatura: URL?; let annoTesto: String
    var nome: String { artista + " – " + titolo }
}
func scrivi(_ s: String) {
    let r = (s + "\n").data(using: .utf8)!, u = URL(fileURLWithPath: "/tmp/prova.log")
    if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(r); try? h.close() } else { try? r.write(to: u) }
}
@main struct Banco: App { var body: some SwiftUI.Scene { WindowGroup { Coll().preferredColorScheme(.dark) } } }
struct Alzato: Identifiable {
    let id = UUID(); let disco: DiscoColl; let da: CGRect
#if NUOVA
    let fila: FilaDisco?
#endif
}
struct Coll: View {
    @State private var scena = ScaffaleScena()
    @State private var dischi: [DiscoColl] = []
    @State private var posto = CGRect.zero
    @State private var alzato: Alzato?
    @State private var chiudiOra = false
    @Environment(\.verticalSizeClass) private var altezza
    private var largo: Bool { altezza == .compact }
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Text("tasti").frame(height: 34); Text("riquadri").frame(height: 124)
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { posto = $0 }
                    .padding(.horizontal, 16)
                if !largo { Text("barra").frame(height: 50) }
            }
            if let a = alzato {
                let d = a.disco
#if NUOVA
                DiscoFuori(copertina: d.copertina, titolo: d.titolo, artista: d.artista, etichetta: d.etichetta, prezzo: "10 €", disco: [("Etichetta", d.etichetta)], stampa: [], tasti: [TastoFuori(nome: "Ascolta") { _ in }], da: a.da, fila: a.fila, chiudi: { alzato = nil; scena.esce(nil); scrivi("ATTERRATO") }).id(a.id).zIndex(2)
#else
                DiscoFuori(copertina: d.copertina, titolo: d.titolo, artista: d.artista, etichetta: d.etichetta, prezzo: "10 €", disco: [("Etichetta", d.etichetta)], stampa: [], tasti: [TastoFuori(nome: "Ascolta") { _ in }], da: a.da, chiudi: { alzato = nil; scena.esce(nil); scrivi("ATTERRATO") }).id(a.id).zIndex(2)
#endif
            }
            if !dischi.isEmpty {
                GeometryReader { g in
                    let tutto = g.frame(in: .global), r = largo ? tutto : posto
                    ScaffaleColl(dischi: dischi, valore: { _ in 1 }, largo: largo, scegli: { d, da in alza(d, da) }, scena: scena)
                        .frame(width: max(0, r.width), height: max(0, r.height))
                        .offset(x: r.minX - tutto.minX, y: r.minY - tutto.minY)
                }
                .ignoresSafeArea(edges: largo ? .bottom : []).zIndex(largo ? 5 : 1)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .persistentSystemOverlays(.hidden)
        .task { await copione() }
    }
    func alza(_ d: DiscoColl, _ da: CGRect) {
#if NUOVA
        alzato = Alzato(disco: d, da: da, fila: FilaDisco(scena, d.id))
#else
        alzato = Alzato(disco: d, da: da)
#endif
        scena.esce(d.id)
    }
    func attendi(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func gira(_ m: UIInterfaceOrientationMask) { for s in UIApplication.shared.connectedScenes { (s as? UIWindowScene)?.requestGeometryUpdate(.iOS(interfaceOrientations: m)) } }
    func segna(_ s: String) async {
        scrivi(s)
        while !FileManager.default.fileExists(atPath: "/tmp/prova.ok") { await attendi(0.05) }
        try? FileManager.default.removeItem(atPath: "/tmp/prova.ok")
    }
    func foto(_ s: String) async { await attendi(0.8); await segna("FOTO " + s) }
    /// Un tocco vero, passando dalla stessa strada del dito.
    func tocca(_ i: Int) {
        let r = scena.vivi[i].map { _ in 0 }; _ = r
        for k in stride(from: 20.0, to: 340.0, by: 3) {
            if let s = scena.ditoSu(punto: CGPoint(x: k, y: Double(posto.height) / 2 + 20), spostato: 0, velocita: 0), s.id == i {
                alza(dischi[i], s.riquadro.offsetBy(dx: posto.minX, dy: posto.minY)); scrivi("toccato \(i) a x=\(k)"); return
            }
        }
        scrivi("NON TOCCATO \(i)")
    }
    /// Preme «Chiudi» come farebbe VoiceOver.
    func chiudi() {
        func cerca(_ o: NSObject) -> Bool {
            if o.accessibilityLabel == "Chiudi", o.accessibilityActivate() { return true }
            for e in (o.accessibilityElements ?? []) { if let e = e as? NSObject, cerca(e) { return true } }
            if let v = o as? UIView { for s in v.subviews where cerca(s) { return true } }
            return false
        }
        for s in UIApplication.shared.connectedScenes { for w in (s as? UIWindowScene)?.windows ?? [] where cerca(w) { return } }
        scrivi("CHIUDI NON TROVATO")
    }
    func copione() async {
        await attendi(1)
        dischi = (0..<13).map { i in DiscoColl(id: i, artista: "Artista \(i + 1)", titolo: "Titolo \(i + 1)", etichetta: "Etichetta", formato: i == 5 ? "7\"" : "LP",
                                              copertina: Bundle.main.url(forResource: "c\(i)", withExtension: "png"), miniatura: nil, annoTesto: "2020") }
        await attendi(3)
        await foto("01fermo"); scena.c = 0.37; scena.disponi(); await foto("02mezzo"); scena.c = 0; scena.disponi()
        scena.mostraCopertine(false); await attendi(1.2); await foto("03costine"); scena.mostraCopertine(true); await attendi(1.2)
        gira(.landscapeRight); await attendi(2); await foto("04orizz"); gira(.portrait); await attendi(2)
        let t0 = CACurrentMediaTime(); for k in 0..<2000 { scena.c = Float(k) * 0.0137; scena.disponi() }
        scrivi("tempo per fotogramma ms: \((CACurrentMediaTime() - t0) / 2)"); scena.c = 0; scena.disponi(); await attendi(0.5)
        // il video: tocco di lato, si apre, si chiude; poi un altro
        await segna("VIDEO")
        await attendi(0.7); tocca(3); await attendi(1.6); chiudi(); await attendi(1.6); tocca(1); await attendi(1.6); chiudi(); await attendi(1.6)
        await segna("STOP")
#if NUOVA
        scena.porta(0); await attendi(2)
        await foto("05prima"); congela = 0; tocca(3); await foto("06p000")
        for (k, n) in [(0.08, "07p008"), (0.25, "08p025"), (0.5, "09p050"), (0.8, "10p080"), (1.0, "11p100")] { congela = k; await foto(n) }
        congela = nil; await attendi(1); chiudi(); await attendi(0.05)
        for (k, n) in [(0.8, "12c080"), (0.5, "13c050"), (0.25, "14c025"), (0.08, "15c008"), (0.0, "16c000")] { congela = k; await foto(n) }
        congela = nil; await attendi(0.6); await foto("17atterrato")
#endif
        scrivi("FINITO")
    }
}
