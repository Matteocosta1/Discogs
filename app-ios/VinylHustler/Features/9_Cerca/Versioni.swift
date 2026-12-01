import SwiftUI
import UIKit

// V96 — VERSIONI: il + di Cerca (righe, Artista, Digging) non mette più nel carrello la prima stampa trovata.
// Si apre il foglio con tutte le stampe del disco (anno · paese · formato · etichetta · prezzo più basso) e si sceglie
// quale aggiungere: ognuna ha il suo + (✓ se è già nel carrello, toccando si toglie). Un disco con una sola stampa
// (senza «master» su Discogs) va nel carrello subito, come prima.

extension VoceCerca {
    /// Una stampa scelta in VERSIONI, con il nome del disco da cui si è partiti.
    init(versione v: MasterVersion, di base: VoceCerca) {
        id = v.id
        artista = base.artista
        album = base.album
        anno = v.released ?? ""
        formato = (v.majorFormats ?? []).first ?? base.formato
        etichetta = v.label ?? ""
        paese = v.country ?? ""
        copertina = v.thumb.flatMap(URL.init(string:)) ?? base.copertina
        miniatura = v.thumb.flatMap(URL.init(string:)) ?? base.miniatura
        want = 0
        have = 0
        masterID = base.masterID
        genere = base.genere
    }
}

struct VersioniSheet: View {
    let voce: VoceCerca
    @Environment(Seller.self) private var seller
    @Environment(\.dismiss) private var dismiss
    @State private var versioni: [MasterVersion] = []
    @State private var carico = true
    @State private var errore = false
    private let prezzi = PrezziCerca.shared
    private let carrello = Carrello.shared

    /// Le stampe dello stesso supporto del disco toccato (Vinile, CD o Cassetta).
    private var formato: String { ["Vinyl", "CD", "Cassette"].contains(voce.formato) ? voce.formato : "Vinyl" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        AsyncImage(url: voce.miniatura ?? voce.copertina) { $0.resizable().scaledToFill() } placeholder: { Theme.panelHigh }
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text(voce.nome).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    }
                    if carico {
                        ProgressView().tint(Theme.accent).frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if errore || versioni.isEmpty {
                        Text("Non riesco a leggere le versioni di questo disco.")
                            .font(.system(size: 14)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 30)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(versioni.enumerated()), id: \.element.id) { i, v in
                                riga(v, ultima: i == versioni.count - 1)
                            }
                        }
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Text("Dati di Discogs. This application uses Discogs’ API but is not affiliated with, sponsored or endorsed by Discogs.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .sfondoHUD()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(versioni.isEmpty ? "VERSIONI" : "VERSIONI · \(versioni.count)")
                        .font(Theme.mono(11, .bold)).tracking(2).foregroundStyle(Theme.glow)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Chiudi") { Suoni.testa(); dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .task { await carica() }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    /// «2013 · EU · Vinyl · Columbia      da 29,87 €  (+)»
    private func riga(_ v: MasterVersion, ultima: Bool) -> some View {
        let dentro = carrello.contiene(v.id)
        let testo = [v.released ?? "", v.country ?? "", v.format ?? "", v.label ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Text(testo).font(.system(size: 14)).foregroundStyle(Theme.text).lineLimit(2)
            Spacer(minLength: 6)
            Text(PrezziCerca.testo(prezzi.prezzo(v.id))).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.money)
                .lineLimit(1).fixedSize()
            Button { tocca(v) } label: {
                Image(systemName: dentro ? "checkmark" : "plus").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(dentro ? Color.black : Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(dentro ? Theme.accent : Color.clear, in: Circle())
                    .overlay(Circle().stroke(Theme.accent.opacity(dentro ? 0 : 0.4), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dentro ? "Nel carrello" : "Aggiungi al carrello")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .bottom) { if !ultima { Rectangle().fill(Theme.line).frame(height: 0.5) } }
        // V97: in corsia alta (il foglio l'hai aperto tu: i prezzi non aspettano quelli della lista)
        .task { await prezzi.carica(v.id, client: seller.client, valuta: seller.currency, bassa: false) }
    }

    private func tocca(_ v: MasterVersion) {
        if carrello.contiene(v.id) {
            carrello.togli(v.id)
            Suoni.svuota()
        } else {
            carrello.metti(VoceCerca(versione: v, di: voce), prezzo: prezzi.prezzo(v.id), valuta: seller.currency)
            Suoni.tocco()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func carica() async {
        defer { carico = false }
        guard let m = voce.masterID else { errore = true; return }
        do { versioni = try await seller.client.masterVersions(m, formato: formato) } catch { errore = true }
    }
}
