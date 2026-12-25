import Foundation

// Risposte delle API Discogs che servono all'app (https://www.discogs.com/developers).
// Si decodificano con keyDecodingStrategy = .convertFromSnakeCase (cover_image -> coverImage).

struct Money: Codable, Hashable {
    var value: Double
    var currency: String?
}

struct Identity: Codable {
    var id: Int
    var username: String
}

struct UserProfile: Codable {
    var username: String
    var currAbbr: String?
    // V108 · Page: quello che l'utente ha scritto di sé su Discogs (può mancare)
    var profile: String?
    var homePage: String?
}

struct Pagination: Codable {
    var page: Int
    var pages: Int
    var items: Int?                 // V79 · Cerca: quanti risultati in tutto
}

// MARK: - V93 · Collezione (GET /users/{u}/collection/...)

/// Una pagina della collezione: ogni voce è una copia (instance) di una stampa, dentro una cartella.
struct CollectionPage: Codable {
    var pagination: Pagination
    var releases: [CollectionItem]
}

struct CollectionItem: Codable, Hashable {
    var id: Int                     // release id
    var instanceId: Int
    /// V108: nella collezione di un altro utente Discogs può non mandarla.
    var folderId: Int?
    var dateAdded: String?
    var basicInformation: CollectionBasic
    var notes: [CollectionNote]?
}

struct CollectionBasic: Codable, Hashable {
    var id: Int
    var title: String
    var year: Int?
    var thumb: String?
    var coverImage: String?
    var formats: [ReleaseFormat]?
    var labels: [NamedRef]?
    var artists: [NamedRef]?
    var genres: [String]?
    var styles: [String]?
}

/// V108 · Una pagina della wantlist (GET /users/{u}/wants): le stampe che l'utente cerca.
struct WantPage: Codable {
    var pagination: Pagination
    var wants: [WantItem]
}

struct WantItem: Codable, Hashable {
    var id: Int                     // release id
    var dateAdded: String?
    var basicInformation: CollectionBasic
}

/// I campi personali della collezione (Media Condition, Sleeve Condition, Notes…): field_id e valore.
struct CollectionNote: Codable, Hashable {
    var fieldId: Int
    var value: String?
}

struct CollectionFolder: Codable, Hashable {
    var id: Int
    var name: String
    var count: Int?
}

/// V95 · Le copie di una stampa nella collezione (per «In Collection ✓» nella scheda di Cerca).
struct CopiaCollezione: Codable, Hashable {
    var instanceId: Int
    var folderId: Int
}

struct NuovaCopiaCollezione: Codable {
    var instanceId: Int
}

struct CopieCollezioneResponse: Codable {
    var releases: [CopiaCollezione]
}

struct CollectionFoldersResponse: Codable {
    var folders: [CollectionFolder]
}

/// Il valore della collezione come lo calcola Discogs (stringhe già formattate, es. "€1,234.56").
struct CollectionValue: Codable {
    var minimum: String
    var median: String
    var maximum: String
}

struct CollectionField: Codable {
    var id: Int
    var name: String
}

struct CollectionFieldsResponse: Codable {
    var fields: [CollectionField]
}

/// V90 · Del master (GET /masters/{id}) serve solo la stampa principale.
struct MasterPrincipale: Codable {
    var mainRelease: Int?
}

/// Una stampa dello stesso album (GET /masters/{id}/versions).
struct MasterVersion: Codable, Hashable {
    var id: Int
    var title: String?
    var label: String?
    var catno: String?
    var country: String?
    var released: String?
    var format: String?
    var majorFormats: [String]?
    var thumb: String?
}

struct MasterVersionsPage: Codable {
    var versions: [MasterVersion]
}

struct SearchResponse: Codable {
    var results: [SearchResult]
}

struct SearchResult: Codable, Hashable {
    var id: Int
    var title: String               // "Artista - Titolo"
    var year: String?
    var country: String?
    var label: [String]?
    var catno: String?
    var format: [String]?
    var barcode: [String]?
    var coverImage: String?
    var thumb: String?
    // V79 · Cerca: generi, stili, quanti lo cercano / ce l'hanno, l'album «madre»
    var genre: [String]?
    var style: [String]?
    var community: SearchCommunity?
    var masterId: Int?
}

struct SearchCommunity: Codable, Hashable {
    var want: Int?
    var have: Int?
}

/// V79 · Cerca: la risposta della ricerca con le pagine.
struct SearchPage: Codable {
    var results: [SearchResult]
    var pagination: Pagination?
}

struct ReleaseImage: Codable, Hashable {
    var type: String?               // primary / secondary
    var uri: String?
    var uri150: String?
}

struct ReleaseFormat: Codable, Hashable {
    var name: String?
    var descriptions: [String]?
    var text: String?
    var qty: String?                // V93: quanti dischi ("2" per un doppio LP)
}

struct NamedRef: Codable, Hashable {
    var name: String
    var catno: String?
    var id: Int?                    // V91: il codice Discogs dell'artista o dell'etichetta (pagina Artista / Etichetta)
}

/// Un brano della tracklist ("type_" = track / heading / index: si tengono solo i track).
struct ReleaseTrack: Codable, Hashable {
    var position: String?
    var title: String?
    var duration: String?
    var type_: String?
}

/// Un video collegato alla scheda Discogs (quasi sempre YouTube).
struct ReleaseVideo: Codable, Hashable {
    var uri: String?
    var title: String?
    var duration: Int?
}

/// Barcode, matrice… (si usa il Barcode per trovare l'album giusto su Apple Music).
struct ReleaseIdentifier: Codable, Hashable {
    var type: String?
    var value: String?
}

struct Community: Codable, Hashable {
    var want: Int?
    var have: Int?
}

struct Release: Codable, Hashable {
    var id: Int
    var title: String
    var artistsSort: String?
    var artists: [NamedRef]?
    var labels: [NamedRef]?
    var formats: [ReleaseFormat]?
    var images: [ReleaseImage]?
    var community: Community?
    var country: String?
    var year: Int?
    var blockedFromSale: Bool?
    var masterId: Int?              // l'album "madre": da qui si trovano tutte le stampe
    var tracklist: [ReleaseTrack]?
    var videos: [ReleaseVideo]?
    var identifiers: [ReleaseIdentifier]?

    var artist: String { artistsSort ?? artists?.map(\.name).joined(separator: ", ") ?? "" }

    /// "Artista - Titolo (etichetta, paese, anno)", come describe_release dello script.
    var description: String {
        let label = labels?.first.map { "\($0.name)\($0.catno.map { " \($0)" } ?? "")" } ?? ""
        let extra = [label, country ?? "", year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return "\(artist) - \(title)" + (extra.isEmpty ? "" : " (\(extra))")
    }

    /// Testo dei formati ("Vinyl, LP, Limited Edition, Red") per le caratteristiche da collezione.
    var formatsText: String {
        (formats ?? []).map { f in
            ([f.name ?? ""] + (f.descriptions ?? []) + [f.text ?? ""]).filter { !$0.isEmpty }.joined(separator: ", ")
        }.joined(separator: "; ")
    }

    /// Il codice a barre (solo cifre), se Discogs ce l'ha.
    var barcode: String? {
        (identifiers ?? []).filter { ($0.type ?? "").lowercased() == "barcode" }
            .map { ($0.value ?? "").filter(\.isNumber) }
            .first { (12...13).contains($0.count) }
    }

    /// Il formato in breve per il riquadro in alto: "LP · ALBUM · MONO".
    var formatoBreve: String {
        guard let f = formats?.first else { return "" }
        let parti = (f.descriptions ?? []).prefix(3)
        return (parti.isEmpty ? [f.name ?? ""] : Array(parti)).filter { !$0.isEmpty }.joined(separator: " · ").uppercased()
    }

    /// Immagini con la principale per prima.
    var sortedImages: [ReleaseImage] {
        (images ?? []).sorted { ($0.type == "primary" ? 0 : 1) < ($1.type == "primary" ? 0 : 1) }
    }
}

struct MarketplaceStats: Codable {
    var numForSale: Int?
    var lowestPrice: Money?
    var blockedFromSale: Bool?
}

struct ListingRelease: Codable, Hashable {
    var id: Int
    var description: String?
    var thumbnail: String?
    var format: String?             // V82: "Vinyl, LP, Album", "Cassette, Album", "CD, Album"
}

struct Listing: Codable, Hashable, Identifiable {
    var id: Int
    var status: String              // For Sale / Draft / Sold / Expired
    var price: Money?
    var condition: String?
    var sleeveCondition: String?
    var comments: String?
    var externalId: String?
    var location: String?
    var posted: String?
    var allowOffers: Bool?
    var release: ListingRelease
}

struct InventoryPage: Codable {
    var listings: [Listing]
    var pagination: Pagination
}

struct OrderItem: Codable, Hashable {
    var id: Int
    var release: ListingRelease
    var price: Money?
}

struct Buyer: Codable, Hashable {
    var username: String
}

struct Order: Codable, Hashable, Identifiable {
    var id: String                  // es. "1234567-12"
    var status: String              // New Order / Payment Received / Shipped / ...
    var created: String
    var items: [OrderItem]
    var buyer: Buyer
    var total: Money?
    var shippingAddress: String?
    // V60: tutti opzionali, così un ordine senza questi campi si legge lo stesso
    var fee: Money?                 // la commissione di Discogs su questo ordine
    var shipping: OrderShipping?    // spese di spedizione pagate dall'acquirente
    var nextStatus: [String]?       // gli stati in cui si può portare l'ordine adesso
    var lastActivity: String?       // ultima novità (messaggio, cambio di stato): serve a rileggere i messaggi solo se serve
}

struct OrderShipping: Codable, Hashable {
    var value: Double?
    var currency: String?
    var method: String?
}

struct OrdersPage: Codable {
    var orders: [Order]
    var pagination: Pagination
}

/// Un messaggio della conversazione di un ordine (GET /marketplace/orders/{id}/messages).
/// type: "message" (scritto da qualcuno), "status", "shipping", "refund_sent", "refund_received" (righe di Discogs).
struct OrderMessage: Codable, Hashable {
    var timestamp: String?
    var message: String?
    var subject: String?
    var type: String?
    var from: MessageAuthor?
}

struct MessageAuthor: Codable, Hashable {
    var username: String?
}

struct OrderMessagesPage: Codable {
    var messages: [OrderMessage]
    var pagination: Pagination?
}

struct CreatedListing: Codable {
    var listingId: Int
}
