import SwiftUI

// V98 — Le righe di Inventario e Collection come i risultati di Cerca: anno · formato · etichetta e Have · Want.
// Si leggono dalla scheda della stampa su Discogs (/releases/ID), in corsia bassa, una volta sola per stampa
// (la risposta resta anche nella memoria delle richieste dell'app).

@MainActor
@Observable
final class InfoDischi {
    static let shared = InfoDischi()

    struct Info: Hashable {
        var anno: String
        var formato: String
        var etichetta: String
        var have: Int
        var want: Int

        /// «1959 · Vinyl · Columbia», come in Cerca.
        var meta: String { [anno, formato, etichetta].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    private var dati: [Int: Info] = [:]
    @ObservationIgnored private var inCorso: Set<Int> = []

    func info(di id: Int) -> Info? { dati[id] }

    func carica(_ id: Int, client: DiscogsClient) async {
        guard dati[id] == nil, !inCorso.contains(id) else { return }
        inCorso.insert(id)
        defer { inCorso.remove(id) }
        guard let r = try? await client.release(id, bassa: true) else { return }
        dati[id] = Info(anno: r.year.map(String.init) ?? "",
                        formato: r.formats?.first?.name ?? "",
                        etichetta: ArtistaTrovato.pulito(r.labels?.first?.name ?? ""),
                        have: r.community?.have ?? 0,
                        want: r.community?.want ?? 0)
    }
}

/// V98 · Le due righe di Cerca sotto il titolo: «da X € · N in vendita» e «Have N · Want N».
struct RigheMercato: View {
    let prezzo: PrezzoCerca?
    let have: Int?
    let want: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text(PrezziCerca.testo(prezzo)).foregroundColor(Theme.money).fontWeight(.bold)
                + Text(prezzo.map { $0.da == nil ? "" : " · \($0.inVendita) in vendita" } ?? ""))
                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            (Text("Have ") + Text(have.map(RigaCerca.numero) ?? "…").foregroundColor(Theme.text).fontWeight(.semibold)
                + Text(" · Want ") + Text(want.map(RigaCerca.numero) ?? "…").foregroundColor(Theme.text).fontWeight(.semibold))
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}
