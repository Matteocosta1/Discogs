import AuthenticationServices
import Foundation
import Supabase
import SwiftUI
import UserNotifications

/// V93 · La prova degli artisti (TestFlight, link pubblico): l'app si usa per 2 giorni dalla prima apertura
/// (accesso con Discogs e con Apple), poi si ferma su «Prova scaduta» con il riquadro Feedback.
/// Il conto lo tiene Supabase (funzioni prova_*): non si aggira cambiando la data del telefono o reinstallando.
/// Alessandro e Matteo (e l'account Discogs di prova per Apple) non scadono mai; loro due in Settings vedono
/// Prove (con «+2 giorni») e Feedback, e ricevono una notifica quando arriva un feedback.
@MainActor
@Observable
final class ProvaStore {
    static let shared = ProvaStore()

    enum Stato: Equatable {
        case controllo                          // non ancora chiesto al server (o senza rete la prima volta)
        case esente
        case attiva(inizio: Date, fine: Date)
        case scaduta(inizio: Date, fine: Date)
    }

    struct Artista: Identifiable, Hashable {
        let id: UUID
        let discogs: String
        let inizio: Date
        let fine: Date
    }

    struct Feedback: Identifiable, Hashable {
        let id: Int
        let discogs: String
        let testo: String
        let creato: Date
    }

    private(set) var stato: Stato = .controllo
    private(set) var admin = false
    /// nil = non ancora controllato; false = manca l'accesso con Apple (si chiede alla prima apertura).
    private(set) var accessoApple: Bool?
    private(set) var artisti: [Artista] = []
    private(set) var feedback: [Feedback] = []
    var errore: String?

    private struct RispostaStato: Decodable {
        let esente: Bool
        let admin: Bool
        let inizio: Date
        let fine: Date
    }

    private static let chiaveFine = "provaFine"
    private static let chiaveInizio = "provaInizio"
    private static let chiaveEsente = "provaEsente"

    private init() {}

    /// Chiede al server lo stato della prova (la prima volta la fa partire). Senza rete vale l'ultimo stato saputo.
    func controlla(discogs: String) async {
        guard let client = Backend.shared.client else {           // build senza Supabase (prove sul Mac): niente prova
            accessoApple = true
            stato = .esente
            return
        }
        // V110: senza rete l'accesso salvato resta buono. Prima, aprendo l'app offline dopo un'ora, compariva «Ultimo passo:
        // accedi con Apple» e le sezioni aperte si chiudevano.
        let token = await Backend.shared.accessToken()
        accessoApple = token != nil || Backend.shared.haAccesso
        guard token != nil else {
            if accessoApple == true { ultimoStato() }
            return
        }
        guard !discogs.isEmpty else { return }
        do {
            let r: [RispostaStato] = try await client.rpc("prova_stato", params: ["p_discogs": discogs]).execute().value
            guard let s = r.first else { return }
            admin = s.admin
            UserDefaults.standard.set(s.esente, forKey: Self.chiaveEsente)
            UserDefaults.standard.set(s.inizio.timeIntervalSince1970, forKey: Self.chiaveInizio)
            UserDefaults.standard.set(s.fine.timeIntervalSince1970, forKey: Self.chiaveFine)
            aggiorna(esente: s.esente, inizio: s.inizio, fine: s.fine)
            if admin { await leggiAdmin() }
        } catch {
            ultimoStato()
        }
    }

    /// Senza rete vale l'ultimo stato detto dal server.
    private func ultimoStato() {
        let d = UserDefaults.standard
        guard d.object(forKey: Self.chiaveFine) != nil else { return }
        aggiorna(esente: d.bool(forKey: Self.chiaveEsente),
                 inizio: Date(timeIntervalSince1970: d.double(forKey: Self.chiaveInizio)),
                 fine: Date(timeIntervalSince1970: d.double(forKey: Self.chiaveFine)))
    }

    private func aggiorna(esente: Bool, inizio: Date, fine: Date) {
        if esente { stato = .esente } else if Date() < fine { stato = .attiva(inizio: inizio, fine: fine) } else { stato = .scaduta(inizio: inizio, fine: fine) }
    }

    /// Ogni minuto: se la prova è appena finita, si richiede al server (magari è stata allungata).
    func ricontrolla(discogs: String) async {
        if case .attiva(_, let fine) = stato, Date() >= fine { await controlla(discogs: discogs) }
    }

    /// Dopo l'accesso con Apple della prima apertura.
    func accedi(idToken: String, nonce: String, discogs: String) async {
        do {
            try await Backend.shared.signInWithApple(idToken: idToken, nonce: nonce)
        } catch {
            errore = "Accesso con Apple non riuscito: \(error.localizedDescription)"
            return
        }
        await controlla(discogs: discogs)
    }

    // MARK: Feedback

    /// Il feedback dalla pagina «Prova scaduta».
    func invia(_ testo: String) async -> Bool {
        guard let client = Backend.shared.client else { return false }
        do {
            _ = try await client.rpc("prova_feedback", params: ["p_testo": testo]).execute()
            return true
        } catch {
            errore = "Non inviato: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Solo per Alessandro e Matteo

    /// Una riga di prova_elenco: «user_id» si legge sia così sia come «userId» (dipende dal decoder di Supabase).
    private struct RigaArtista: Decodable {
        let userId: UUID
        let discogs: String
        let inizio: Date
        let fine: Date
        private enum Chiavi: String, CodingKey { case snake = "user_id", camel = "userId", discogs, inizio, fine }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Chiavi.self)
            guard let id = try c.decodeIfPresent(UUID.self, forKey: .snake) ?? c.decodeIfPresent(UUID.self, forKey: .camel) else {
                throw DecodingError.keyNotFound(Chiavi.snake, .init(codingPath: c.codingPath, debugDescription: "user_id"))
            }
            userId = id
            discogs = try c.decode(String.self, forKey: .discogs)
            inizio = try c.decode(Date.self, forKey: .inizio)
            fine = try c.decode(Date.self, forKey: .fine)
        }
    }

    private struct RigaFeedback: Decodable {
        let id: Int
        let discogs: String
        let testo: String
        let creato: Date
    }

    func leggiAdmin() async {
        guard admin, let client = Backend.shared.client else { return }
        if let a: [RigaArtista] = try? await client.rpc("prova_elenco", params: [String: String]()).execute().value {
            artisti = a.map { Artista(id: $0.userId, discogs: $0.discogs, inizio: $0.inizio, fine: $0.fine) }
        }
        if let f: [RigaFeedback] = try? await client.rpc("prova_feedback_elenco", params: [String: String]()).execute().value {
            feedback = f.map { Feedback(id: $0.id, discogs: $0.discogs, testo: $0.testo, creato: $0.creato) }
            ProvaFeedback.segnaVisti(feedback.map(\.id).max() ?? 0)
        }
    }

    /// «+2 giorni» a un artista: dalla fine della sua prova, o da adesso se è già finita.
    func allunga(_ a: Artista) async {
        guard let client = Backend.shared.client else { return }
        do {
            _ = try await client.rpc("prova_allunga", params: ["p_user": a.id.uuidString]).execute()
            await leggiAdmin()
        } catch {
            errore = "Non allungata: \(error.localizedDescription)"
        }
    }
}

/// Il controllo dei feedback nuovi (in sottofondo, con il controllo degli ordini): notifica «Nuovo feedback»
/// solo a Alessandro e Matteo (agli altri il server non manda niente).
enum ProvaFeedback {
    private static let chiaveVisti = "feedbackVistoFinoA"

    private struct Riga: Decodable {
        let id: Int
        let discogs: String
        let testo: String
    }

    static func segnaVisti(_ id: Int) {
        if id > UserDefaults.standard.integer(forKey: chiaveVisti) { UserDefaults.standard.set(id, forKey: chiaveVisti) }
    }

    static func controlla() async {
        guard let client = Backend.shared.client, await Backend.shared.accessToken() != nil else { return }
        guard let righe: [Riga] = try? await client.rpc("prova_feedback_elenco", params: [String: String]()).execute().value, !righe.isEmpty else { return }
        let gia = UserDefaults.standard.object(forKey: chiaveVisti) != nil
        let visto = UserDefaults.standard.integer(forKey: chiaveVisti)
        if gia {
            for r in righe where r.id > visto {
                let c = UNMutableNotificationContent()
                c.title = "Nuovo feedback"
                c.body = "\(r.discogs.isEmpty ? "Un artista" : r.discogs): \(r.testo)"
                c.sound = .default
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "feedback-\(r.id)", content: c, trigger: nil))
            }
        }
        segnaVisti(righe.map(\.id).max() ?? 0)
    }
}

// MARK: - Prima apertura: dopo Discogs, l'accesso con Apple

/// «Ultimo passo»: l'accesso con Apple (serve per i 2 giorni di prova e per il riconoscimento AI). Come nel mock-up.
struct AccessoAppleView: View {
    @Environment(Seller.self) private var seller
    @AppStorage("userName") private var userName = ""
    @State private var nonce = ""
    private let prova = ProvaStore.shared

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .init(x: 0.5, y: 0.36),
                           startRadius: 10, endRadius: 280)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    HustlerTag(size: 70)
                        .padding(.top, 150)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Discogs").font(.system(size: 15))
                            Spacer()
                            Text("\(seller.username) ✓").font(Theme.mono(13)).foregroundStyle(Theme.glow).lineLimit(1)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Text("Ultimo passo: accedi con Apple. Serve per i 2 giorni di prova e per il riconoscimento AI.")
                            .font(.system(size: 15)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 2)
                        SignInWithAppleButton(.signIn) { request in
                            nonce = UUID().uuidString
                            request.requestedScopes = [.fullName, .email]
                            request.nonce = Backend.sha256(nonce)
                        } onCompletion: { result in
                            guard case .success(let auth) = result,
                                  let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else { return }
                            if userName.isEmpty, let given = cred.fullName?.givenName, !given.isEmpty { userName = given }
                            let n = nonce
                            Task { await prova.accedi(idToken: token, nonce: n, discogs: seller.username) }
                        }
                        .signInWithAppleButtonStyle(.white)
                        .frame(height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        if let e = prova.errore {
                            Text(e).font(Theme.mono(12)).foregroundStyle(Theme.warn)
                        }
                    }
                    .padding(.top, 40)
                }
                .padding(20)
            }
        }
    }
}

// MARK: - La pagina «Prova scaduta»

/// L'app si ferma qui: grazie, l'account con le date e il riquadro Feedback. Annunci, bozze e ordini restano su Discogs.
struct ProvaScadutaView: View {
    let inizio: Date
    let fine: Date
    @Environment(Seller.self) private var seller
    @State private var info: InfoTopic?
    @State private var testo = ""
    @State private var invio = false
    @State private var inviato = false
    private let prova = ProvaStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Prova scaduta").font(.system(size: 28, weight: .bold))
                        .padding(.top, 18)
                    Text("Grazie per il tuo test! I 2 giorni di prova di Vinyl Hustler sono finiti.")
                        .font(.system(size: 15)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 0) {
                        riga("Account", seller.username)
                        riga("Iniziata", Self.data(inizio))
                        riga("Finita", Self.data(fine), ultima: true)
                    }
                    .padding(.horizontal, 16)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    riquadroFeedback
                    Text("I tuoi annunci e le bozze restano su Discogs: non perdi niente.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20).padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .sfondoHUD()
            .senzaTitolo("Prova")
            .titoloSezione("Prova") { info = .prova }
            .sheet(item: $info) { InfoSheet(topic: $0) }
        }
        .preferredColorScheme(.dark)
    }

    private var riquadroFeedback: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FEEDBACK").font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
            if inviato {
                Text("Grazie! Il tuo feedback è arrivato.").font(.system(size: 15)).foregroundStyle(Theme.accent)
            } else {
                Text("Mandaci il tuo parere: cosa ti è piaciuto, cosa no, cosa manca.")
                    .font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .topLeading) {
                    if testo.isEmpty {
                        Text("Mi è piaciuto… Non mi è piaciuto… Mi servirebbe…")
                            .font(.system(size: 15)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $testo)
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                }
                .frame(minHeight: 96)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
                Button(invio ? "Invio…" : "Invia") {
                    Task {
                        invio = true
                        let ok = await prova.invia(testo.trimmingCharacters(in: .whitespacesAndNewlines))
                        invio = false
                        if ok { Suoni.tocco(); withAnimation(.easeOut(duration: 0.25)) { inviato = true } }
                    }
                }
                .buttonStyle(TastoBordoStyle())
                .disabled(invio || testo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let e = prova.errore { Text(e).font(.system(size: 12)).foregroundStyle(Theme.warn) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func riga(_ t: String, _ v: String, ultima: Bool = false) -> some View {
        HStack {
            Text(t).font(.system(size: 15))
            Spacer()
            Text(v).font(Theme.mono(13)).foregroundStyle(Theme.glow).lineLimit(1)
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { if !ultima { Rectangle().fill(Theme.glow.opacity(0.14)).frame(height: 1) } }
    }

    /// «28 nov, 14:37»
    static func data(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMM, HH:mm"
        return f.string(from: d)
    }
}

// MARK: - V96 · Scrivi un feedback (Settings, per tutti)

struct ScriviFeedback: View {
    @State private var testo = ""
    @State private var invio = false
    @State private var inviato = false
    private let prova = ProvaStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if inviato {
                Text("Grazie! Il tuo feedback è arrivato.").font(.system(size: 15)).foregroundStyle(Theme.accent)
                Button("Scrivine un altro") { Suoni.tocco(); testo = ""; withAnimation(.easeOut(duration: 0.25)) { inviato = false } }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
            } else {
                ZStack(alignment: .topLeading) {
                    if testo.isEmpty {
                        Text("Cosa ti piace, cosa no, cosa manca…")
                            .font(.system(size: 15)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $testo)
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                }
                .frame(minHeight: 96)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
                Button(invio ? "Invio…" : "Invia") {
                    Task {
                        invio = true
                        let ok = await prova.invia(testo.trimmingCharacters(in: .whitespacesAndNewlines))
                        invio = false
                        if ok { Suoni.tocco(); withAnimation(.easeOut(duration: 0.25)) { inviato = true } }
                    }
                }
                .buttonStyle(TastoBordoStyle())
                .disabled(invio || testo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let e = prova.errore { Text(e).font(.system(size: 12)).foregroundStyle(Theme.warn) }
            }
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Settings: Prova (artisti) · Prove e Feedback (solo Alessandro e Matteo)

struct ProvaSettings: View {
    private let prova = ProvaStore.shared
    @State private var allungo: UUID?

    var body: some View {
        switch prova.stato {
        case .attiva(let inizio, let fine):
            GruppoJarvis("Prova") {
                RigaJarvis { Text("Iniziata"); Spacer(); valore(ProvaScadutaView.data(inizio)) }
                RigaJarvis { Text("Finisce"); Spacer(); valore(ProvaScadutaView.data(fine)) }
                RigaJarvis(ultima: true) { Text("Giorni rimasti"); Spacer(); valore("\(Self.giorni(fine)) di \(Self.totale(inizio, fine))") }
            } piede: {
                Text("Vinyl Hustler si prova gratis per 2 giorni. Il conto parte dalla prima volta che sei entrato con il tuo account Discogs.")
            }
            feedbackPerTutti
        default:
            if prova.admin {
                prove
                elencoFeedback
            } else {
                feedbackPerTutti
            }
        }
    }

    /// V96 · Feedback per chi usa l'app, in qualsiasi momento (non solo a prova scaduta): arriva a voi due.
    private var feedbackPerTutti: some View {
        GruppoJarvis("Feedback") { ScriviFeedback() } piede: { EmptyView() }
    }

    private var prove: some View {
        GruppoJarvis("Prove") {
            if prova.artisti.isEmpty {
                RigaJarvis(ultima: true) { Text("Nessun artista ancora").foregroundStyle(Theme.muted) }
            }
            ForEach(Array(prova.artisti.enumerated()), id: \.element.id) { i, a in
                RigaJarvis(ultima: i == prova.artisti.count - 1) {
                    Text(a.discogs).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 6)
                    let resta = Self.giorni(a.fine)
                    Text(resta > 0 ? (resta == 1 ? "1 giorno" : "\(resta) giorni") : "Finita")
                        .font(Theme.mono(12)).foregroundStyle(resta > 0 ? Theme.glow : Theme.warn).lineLimit(1).fixedSize()
                    Button(allungo == a.id ? "…" : "+2 giorni") {
                        Suoni.tocco()
                        allungo = a.id
                        Task { await prova.allunga(a); allungo = nil }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .buttonStyle(TastoPiccoloStyle())
                    .disabled(allungo != nil)
                }
            }
        } piede: {
            Text("Gli artisti entrati dal link di TestFlight. La prova dura 2 giorni dalla prima volta che entrano con Discogs. Lo vedete solo voi due.")
        }
    }

    private var elencoFeedback: some View {
        GruppoJarvis("Feedback") {
            if prova.feedback.isEmpty {
                RigaJarvis(ultima: true) { Text("Nessun feedback ancora").foregroundStyle(Theme.muted) }
            }
            ForEach(Array(prova.feedback.enumerated()), id: \.element.id) { i, f in
                RigaJarvis(ultima: i == prova.feedback.count - 1) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(f.discogs.isEmpty ? "artista" : f.discogs) · \(ProvaScadutaView.data(f.creato))")
                            .font(Theme.mono(11)).foregroundStyle(Theme.glow)
                        Text(f.testo).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }
            }
        } piede: { EmptyView() }
    }

    private func valore(_ t: String) -> some View {
        Text(t).font(Theme.mono(13)).foregroundStyle(Color(hex: 0xCFE9D3)).lineLimit(1).minimumScaleFactor(0.7)
    }

    /// Giorni che restano, arrotondati in su (0 se è finita).
    static func giorni(_ fine: Date) -> Int { max(0, Int(ceil(fine.timeIntervalSinceNow / 86400))) }
    static func totale(_ inizio: Date, _ fine: Date) -> Int { max(1, Int((fine.timeIntervalSince(inizio) / 86400).rounded())) }
}

/// Il tasto piccolo col bordo (+2 giorni): pieno di verde solo mentre lo premi.
struct TastoPiccoloStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let premuto = configuration.isPressed
        return configuration.label
            .foregroundStyle(premuto ? Color.black : Theme.accent)
            .padding(.horizontal, 10).frame(height: 28)
            .background(premuto ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.accent.opacity(0.4), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize()
    }
}
