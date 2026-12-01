import Foundation
import UIKit

// SOLO PER IL CONTROLLO DEGLI SCHERMI (ramo claude/controllo-schermi, mai nel ramo di Xcode).
// Con l'argomento di avvio «-vetrina» l'app non va in rete: un finto account Discogs e risposte di prova
// (dischi, annunci, ordini, collezione) servite da VetrinaRete, così ogni schermata si può fotografare
// sul simulatore con dati realistici. Senza «-vetrina» non cambia nulla.

enum Vetrina {
    static let attiva = ProcessInfo.processInfo.arguments.contains("-vetrina")

    private static func valore(_ chiave: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: chiave), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static var sezione: Int? { valore("-vetrinaSezione").flatMap(Int.init) }
    static var foglio: String? { valore("-vetrinaFoglio") }
    @MainActor static var foglioAperto = false

    static let utente = "vh_vetrina"
    static let credenziali = DiscogsCredentials.personalToken("vetrina")

    static func avvia() {
        guard attiva else { return }
        URLProtocol.registerClass(VetrinaRete.self)
    }

    /// Quello che l'app ha chiesto e la vetrina non conosce (per sapere se manca qualche risposta).
    static func annota(_ riga: String) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let file = dir.appendingPathComponent("vetrina-log.txt")
        let dati = Data((riga + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(dati); try? h.close()
        } else {
            try? dati.write(to: file)
        }
    }
}

// MARK: - I dischi di prova

private struct DiscoV {
    let id: Int
    let master: Int
    let artista: String
    let titolo: String
    let etichetta: String
    let catno: String
    let paese: String
    let anno: Int
    let descrizioni: [String]
    let qty: String
    let genere: String
    let stile: String
    let prezzo: Double
    let have: Int
    let want: Int
    let inVendita: Int
    let posto: String
}

private let dischi: [DiscoV] = [
    DiscoV(id: 2_100_101, master: 5_101, artista: "Miles Davis", titolo: "Kind Of Blue", etichetta: "Columbia", catno: "CL 1355", paese: "US", anno: 1959, descrizioni: ["LP", "Album", "Mono"], qty: "1", genere: "Jazz", stile: "Modal", prezzo: 85, have: 41_210, want: 18_904, inVendita: 214, posto: "Scatola 3"),
    DiscoV(id: 2_100_102, master: 5_102, artista: "Godspeed You! Black Emperor", titolo: "Lift Your Skinny Fists Like Antennas To Heaven", etichetta: "Kranky", catno: "KRANK 043", paese: "US", anno: 2000, descrizioni: ["LP", "Album"], qty: "2", genere: "Rock", stile: "Post Rock", prezzo: 54.5, have: 22_140, want: 9_870, inVendita: 96, posto: "Scatola 3"),
    DiscoV(id: 2_100_103, master: 5_103, artista: "Daft Punk", titolo: "Discovery", etichetta: "Virgin", catno: "7243 8 49606 1 6", paese: "Europe", anno: 2001, descrizioni: ["LP", "Album"], qty: "2", genere: "Electronic", stile: "French House", prezzo: 120, have: 35_620, want: 21_330, inVendita: 158, posto: "Scatola 12"),
    DiscoV(id: 2_100_104, master: 5_104, artista: "Pino Daniele", titolo: "Nero A Metà", etichetta: "EMI", catno: "3C 064-18492", paese: "Italy", anno: 1980, descrizioni: ["LP", "Album"], qty: "1", genere: "Pop", stile: "Canzone Napoletana", prezzo: 38, have: 6_210, want: 2_140, inVendita: 77, posto: "Casa 2"),
    DiscoV(id: 2_100_105, master: 5_105, artista: "Massive Attack", titolo: "Mezzanine", etichetta: "Circa", catno: "WBRLP 4", paese: "UK", anno: 1998, descrizioni: ["LP", "Album"], qty: "2", genere: "Electronic", stile: "Trip Hop", prezzo: 95, have: 28_450, want: 17_020, inVendita: 132, posto: "Scatola 12"),
    DiscoV(id: 2_100_106, master: 5_106, artista: "Fela Kuti & Africa 70", titolo: "Expensive Shit", etichetta: "Soundworkshop Records", catno: "SWS 1001", paese: "Nigeria", anno: 1975, descrizioni: ["LP", "Album"], qty: "1", genere: "Funk / Soul", stile: "Afrobeat", prezzo: 210, have: 3_120, want: 6_480, inVendita: 18, posto: "Vetrina"),
    DiscoV(id: 2_100_107, master: 5_107, artista: "Lucio Battisti", titolo: "Anima Latina", etichetta: "Numero Uno", catno: "DZSLN 55677", paese: "Italy", anno: 1974, descrizioni: ["LP", "Album", "Gatefold"], qty: "1", genere: "Pop", stile: "Prog Rock", prezzo: 72, have: 7_830, want: 4_910, inVendita: 64, posto: "Casa 2"),
    DiscoV(id: 2_100_108, master: 5_108, artista: "The Prodigy", titolo: "The Fat Of The Land", etichetta: "XL Recordings", catno: "XLLP 121", paese: "UK", anno: 1997, descrizioni: ["LP", "Album"], qty: "2", genere: "Electronic", stile: "Big Beat", prezzo: 64, have: 19_870, want: 8_120, inVendita: 141, posto: "Scatola 7"),
    DiscoV(id: 2_100_109, master: 5_109, artista: "Aphex Twin", titolo: "Selected Ambient Works 85-92", etichetta: "Apollo", catno: "AMB 3922 LP", paese: "Belgium", anno: 1992, descrizioni: ["LP", "Compilation"], qty: "2", genere: "Electronic", stile: "Ambient", prezzo: 140, have: 14_320, want: 15_760, inVendita: 39, posto: "Vetrina"),
    DiscoV(id: 2_100_110, master: 5_110, artista: "Mina", titolo: "Mina Canta Lucio", etichetta: "PDU", catno: "PLD. A 6024", paese: "Italy", anno: 1975, descrizioni: ["LP", "Album"], qty: "1", genere: "Pop", stile: "Ballad", prezzo: 25, have: 2_940, want: 1_030, inVendita: 52, posto: "Scatola 7"),
    DiscoV(id: 2_100_111, master: 5_111, artista: "Kraftwerk", titolo: "Trans-Europe Express", etichetta: "Kling Klang", catno: "1C 064-82 306", paese: "Germany", anno: 1977, descrizioni: ["LP", "Album"], qty: "1", genere: "Electronic", stile: "Krautrock", prezzo: 45, have: 16_540, want: 9_210, inVendita: 118, posto: "Scatola 3"),
    DiscoV(id: 2_100_112, master: 5_112, artista: "Nirvana", titolo: "Nevermind", etichetta: "DGC", catno: "DGC-24425", paese: "US", anno: 1991, descrizioni: ["LP", "Album"], qty: "1", genere: "Rock", stile: "Grunge", prezzo: 160, have: 30_110, want: 19_650, inVendita: 87, posto: "Vetrina"),
    DiscoV(id: 2_100_113, master: 5_113, artista: "Frankie Knuckles Presents Satoshi Tomiie", titolo: "Tears", etichetta: "ffrr", catno: "FX 108", paese: "UK", anno: 1989, descrizioni: ["12\"", "45 RPM", "Single"], qty: "1", genere: "Electronic", stile: "Deep House", prezzo: 18, have: 4_870, want: 3_660, inVendita: 45, posto: "Scatola 9"),
    DiscoV(id: 2_100_114, master: 5_114, artista: "Brian Eno", titolo: "Ambient 1 (Music For Airports)", etichetta: "Polydor", catno: "AMB 001", paese: "UK", anno: 1978, descrizioni: ["LP", "Album"], qty: "1", genere: "Electronic", stile: "Ambient", prezzo: 33, have: 11_230, want: 7_340, inVendita: 93, posto: "Scatola 9"),
]

private typealias J = [String: Any]

private let gradi = ["Near Mint (NM or M-)", "Very Good Plus (VG+)", "Mint (M)", "Very Good (VG)", "Very Good Plus (VG+)", "Near Mint (NM or M-)"]

private func copertina(_ id: Int, piccola: Bool = false) -> String {
    "https://i.discogs.com/vetrina/\(id)\(piccola ? "-150" : "").jpg"
}

private func euro(_ v: Double) -> J { ["value": v, "currency": "EUR"] }

private func formati(_ d: DiscoV) -> [J] {
    [["name": "Vinyl", "qty": d.qty, "descriptions": d.descrizioni]]
}

private func formatoTesto(_ d: DiscoV) -> String {
    (["Vinyl"] + d.descrizioni).joined(separator: ", ")
}

private func rilascio(_ d: DiscoV) -> J {
    let tracce: [J] = (1...8).map { n in
        ["position": n <= 4 ? "A\(n)" : "B\(n - 4)", "title": "Traccia \(n)", "duration": "\(3 + n % 4):\(String(format: "%02d", (n * 17) % 60))", "type_": "track"]
    }
    return [
        "id": d.id, "title": d.titolo, "artists_sort": d.artista,
        "artists": [["name": d.artista, "id": d.id + 7_000_000] as J],
        "labels": [["name": d.etichetta, "catno": d.catno, "id": d.id + 8_000_000] as J],
        "formats": formati(d),
        "images": [["type": "primary", "uri": copertina(d.id), "uri150": copertina(d.id, piccola: true)],
                   ["type": "secondary", "uri": copertina(d.id + 1), "uri150": copertina(d.id + 1, piccola: true)]],
        "community": ["have": d.have, "want": d.want] as J,
        "country": d.paese, "year": d.anno, "blocked_from_sale": false, "master_id": d.master,
        "tracklist": tracce, "videos": [] as [J], "identifiers": [["type": "Barcode", "value": "0 7464-40579-1 6"]],
    ]
}

private func annuncio(_ d: DiscoV, _ i: Int, stato: String) -> J {
    [
        "id": 3_000_000_000 + d.id, "status": stato, "price": euro(d.prezzo),
        "condition": gradi[i % gradi.count], "sleeve_condition": gradi[(i + 1) % gradi.count],
        "comments": "", "location": d.posto, "posted": "2026-11-\(10 + i % 18)T10:2\(i % 10):00-08:00", "allow_offers": i % 3 != 0,
        "release": ["id": d.id, "description": "\(d.artista) - \(d.titolo)", "thumbnail": copertina(d.id, piccola: true), "format": formatoTesto(d)] as J,
    ]
}

private func ricerca(_ d: DiscoV) -> J {
    [
        "id": d.id, "title": "\(d.artista) - \(d.titolo)", "year": String(d.anno), "country": d.paese,
        "label": [d.etichetta], "catno": d.catno, "format": ["Vinyl"] + d.descrizioni,
        "cover_image": copertina(d.id), "thumb": copertina(d.id, piccola: true),
        "genre": [d.genere], "style": [d.stile], "community": ["want": d.want, "have": d.have] as J, "master_id": d.master,
    ]
}

private func ordini() -> J {
    let stati = ["New Order", "Payment Received", "Payment Received", "Shipped", "Shipped", "Merged"]
    let compratori = ["jazzcollector_ny", "vinylfreak85", "stefano.dischi", "kraut_digger", "marie-lou_records", "tokyo_crate"]
    var lista: [J] = []
    for (n, stato) in stati.enumerated() {
        let pezzi = n == 1 ? [dischi[1], dischi[4]] : [dischi[(n * 3 + 2) % dischi.count]]
        let merce = pezzi.reduce(0) { $0 + $1.prezzo }
        let sped = n == 1 ? 14.0 : 9.5
        lista.append([
            "id": "4182736-\(58 - n)", "status": stato, "created": "2026-11-\(30 - n * 2)T1\(n):22:10-08:00",
            "items": pezzi.enumerated().map { j, d -> J in
                ["id": 3_000_000_000 + d.id + j, "price": euro(d.prezzo),
                 "release": ["id": d.id, "description": "\(d.artista) - \(d.titolo)", "thumbnail": copertina(d.id, piccola: true), "format": formatoTesto(d)] as J]
            },
            "buyer": ["username": compratori[n]],
            "total": euro(merce + sped), "fee": euro(((merce + sped) * 0.09 * 100).rounded() / 100),
            "shipping": ["value": sped, "currency": "EUR", "method": n == 1 ? "Corriere tracciato" : "Piego di libri"] as J,
            "shipping_address": "\(compratori[n].capitalized)\nVia Example 12\n20121 Milano MI\nItaly",
            "next_status": stato == "Shipped" ? [String]() : ["Shipped", "Cancelled (Non-Paying Buyer)"],
            "last_activity": "2026-11-\(30 - n * 2)T1\(n):40:00-08:00",
        ])
    }
    return ["orders": lista, "pagination": ["page": 1, "pages": 1, "items": lista.count] as J]
}

private func collezione() -> J {
    let voci: [J] = dischi.enumerated().map { i, d in
        [
            "id": d.id, "instance_id": 900_000 + i, "folder_id": 1, "date_added": "2026-10-\(10 + i)T12:00:00-07:00",
            "basic_information": [
                "id": d.id, "title": d.titolo, "year": d.anno, "thumb": copertina(d.id, piccola: true), "cover_image": copertina(d.id),
                "formats": formati(d), "labels": [["name": d.etichetta, "catno": d.catno]] as [J], "artists": [["name": d.artista]],
                "genres": [d.genere], "styles": [d.stile],
            ] as J,
            "notes": [["field_id": 1, "value": gradi[i % gradi.count]] as J, ["field_id": 2, "value": gradi[(i + 2) % gradi.count]] as J],
        ]
    }
    return ["releases": voci, "pagination": ["page": 1, "pages": 1, "items": voci.count] as J]
}

private func versioni(_ d: DiscoV) -> J {
    let paesi = ["US", "UK", "Europe", "Italy", "Japan", "Germany", "France"]
    let v: [J] = (0..<7).map { i in
        [
            "id": i == 0 ? d.id : d.id + 10_000 * i, "title": d.titolo, "label": i == 0 ? d.etichetta : "\(d.etichetta) Records",
            "catno": d.catno, "country": paesi[i], "released": String(d.anno + i * 4),
            "format": i % 2 == 0 ? "LP, Album" : "LP, Album, Reissue, 180 Gram", "major_formats": ["Vinyl"],
            "thumb": copertina(d.id + i, piccola: true),
        ]
    }
    return ["versions": v]
}

// MARK: - La rete finta

final class VetrinaRete: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard let s = request.url?.scheme else { return false }
        return s == "https" || s == "http"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (stato, dati, tipo) = Self.risposta(url, metodo: request.httpMethod ?? "GET")
        let r = HTTPURLResponse(url: url, statusCode: stato, httpVersion: "HTTP/1.1",
                                headerFields: ["Content-Type": tipo, "X-Discogs-Ratelimit-Remaining": "59"])!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: dati)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func json(_ o: J) -> (Int, Data, String) {
        (200, (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), "application/json")
    }

    private static func disco(_ id: Int) -> DiscoV? {
        dischi.first { $0.id == id } ?? dischi.first { id > $0.id && (id - $0.id) % 10_000 == 0 && (id - $0.id) / 10_000 < 8 }
    }

    static func risposta(_ url: URL, metodo: String) -> (Int, Data, String) {
        // anche le richieste partite prima di sapere il nome dell'account (/users//…)
        let p = url.path.replacingOccurrences(of: "/users//", with: "/users/\(Vetrina.utente)/")
        let parti = p.split(separator: "/").map(String.init)
        let numero = parti.last.flatMap(Int.init)

        if url.host != "api.discogs.com" {
            if p.hasSuffix(".jpg") || p.hasSuffix(".jpeg") || p.hasSuffix(".png") || url.host?.contains("discogs") == true {
                return (200, immagine(p), "image/jpeg")
            }
            Vetrina.annota("ALTRO \(metodo) \(url.absoluteString)")
            return (404, Data("{}".utf8), "application/json")
        }
        if metodo != "GET" { return json([:]) }

        let u = "/users/\(Vetrina.utente)"
        if p == "/oauth/identity" { return json(["id": 1, "username": Vetrina.utente]) }
        if p == u { return json(["username": Vetrina.utente, "curr_abbr": "EUR"]) }
        if p == "\(u)/inventory" {
            let stato = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "status" }?.value ?? "For Sale"
            let scelti: [DiscoV] = stato == "Draft" ? [dischi[12], dischi[13], dischi[3], dischi[9], dischi[6], dischi[1]] : Array(dischi.prefix(12))
            let l = scelti.enumerated().map { annuncio($1, $0, stato: stato) }
            return json(["listings": l, "pagination": ["page": 1, "pages": 1, "items": l.count] as J])
        }
        if p == "/marketplace/orders" { return json(ordini()) }
        if p.hasPrefix("/marketplace/orders/") && p.hasSuffix("/messages") {
            return json(["messages": [
                ["timestamp": "2026-11-28T10:02:00-08:00", "type": "status", "subject": "Order status changed", "message": "Seller changed status from New Order to Payment Received"] as J,
                ["timestamp": "2026-11-28T11:15:00-08:00", "type": "message", "message": "Ciao! Puoi spedire con il corriere tracciato? Grazie mille.", "from": ["username": "vinylfreak85"]] as J,
            ] as [J], "pagination": ["page": 1, "pages": 1]])
        }
        if p == "\(u)/collection/folders/0/releases" { return json(collezione()) }
        if p == "\(u)/collection/folders" {
            return json(["folders": [["id": 0, "name": "All", "count": dischi.count] as J, ["id": 1, "name": "Uncategorized", "count": dischi.count] as J]])
        }
        if p == "\(u)/collection/value" { return json(["minimum": "€812.40", "median": "€1,284.10", "maximum": "€2,310.00"]) }
        if p == "\(u)/collection/fields" {
            return json(["fields": [["id": 1, "name": "Media Condition"] as J, ["id": 2, "name": "Sleeve Condition"] as J, ["id": 3, "name": "Notes"] as J]])
        }
        if p.hasPrefix("\(u)/collection/releases/") {
            let c: [J] = dischi.contains { $0.id == numero } ? [["instance_id": 900_001, "folder_id": 1]] : []
            return json(["releases": c])
        }
        if p == "/database/search" {
            return json(["results": dischi.map(ricerca), "pagination": ["page": 1, "pages": 1, "items": 1_284] as J])
        }
        if parti.first == "releases", let n = numero, let d = disco(n) {
            var r = rilascio(d)
            if n != d.id { r["id"] = n }
            return json(r)
        }
        if parti.first == "masters" && p.hasSuffix("/versions") {
            let m = parti.count > 1 ? Int(parti[1]) : nil
            return json(versioni(dischi.first { $0.master == m } ?? dischi[0]))
        }
        if parti.first == "masters", let m = numero {
            return json(["main_release": dischi.first { $0.master == m }?.id ?? dischi[0].id])
        }
        if p.hasPrefix("/marketplace/stats/"), let n = numero {
            let d = disco(n) ?? dischi[0]
            let scarto = n == d.id ? 0.0 : Double((n - d.id) / 10_000) * 6
            return json(["num_for_sale": d.inVendita as Int, "lowest_price": euro(((d.prezzo * 0.62 + scarto) * 100).rounded() / 100), "blocked_from_sale": false])
        }
        if p.hasPrefix("/marketplace/price_suggestions/"), let n = numero {
            let b = (disco(n) ?? dischi[0]).prezzo
            return json(["Mint (M)": euro(b * 1.3), "Near Mint (NM or M-)": euro(b * 1.1), "Very Good Plus (VG+)": euro(b),
                         "Very Good (VG)": euro(b * 0.7), "Good Plus (G+)": euro(b * 0.45), "Good (G)": euro(b * 0.3)])
        }
        if p.hasPrefix("/marketplace/listings/"), let n = numero, let d = disco(n - 3_000_000_000) {
            return json(annuncio(d, 0, stato: "For Sale"))
        }
        Vetrina.annota("DISCOGS \(metodo) \(url.absoluteString)")
        return (404, Data(#"{"message":"vetrina"}"#.utf8), "application/json")
    }

    /// Una copertina finta: un quadrato colorato (sempre lo stesso colore per lo stesso disco) con un cerchio.
    private static func immagine(_ chiave: String) -> Data {
        let h = chiave.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        let c1 = UIColor(hue: CGFloat(h % 360) / 360, saturation: 0.55, brightness: 0.75, alpha: 1)
        let c2 = UIColor(hue: CGFloat((h / 7) % 360) / 360, saturation: 0.6, brightness: 0.35, alpha: 1)
        let formato = UIGraphicsImageRendererFormat()
        formato.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: formato).image { ctx in
            c2.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
            c1.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 40, y: 40, width: 220, height: 220))
            c2.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 130, y: 130, width: 40, height: 40))
        }
        return img.jpegData(compressionQuality: 0.8) ?? Data()
    }
}
