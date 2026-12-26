import ImageIO
import SwiftUI
import UIKit

// V110 · Le immagini dell'app. Prima ogni riga usava AsyncImage, che non tiene niente in memoria: scorrendo avanti e
// indietro la stessa copertina si riscaricava e si riapriva ogni volta. Qui una copertina già vista è subito al suo posto;
// si scarica e si rimpicciolisce fuori dal filo principale (la cache è la stessa della Page, FotoPagina). L'aspetto è uguale.

/// Una copertina da internet: riempie il suo spazio come prima; finché non arriva si vede `vuoto`.
struct ImmagineRete<Vuoto: View>: View {
    private let url: URL?
    private let px: Int
    private let vuoto: Vuoto
    @State private var immagine: UIImage?
    @State private var di: URL?

    /// `px`: il lato massimo in pixel da tenere (360 per le righe, 750 per le copertine grandi: Discogs arriva a 600).
    init(url: URL?, px: Int = 360, @ViewBuilder vuoto: () -> Vuoto) {
        self.url = url
        self.px = px
        self.vuoto = vuoto()
    }

    /// Quella di questo indirizzo: appena caricata, o già pronta in memoria. Mai quella del disco di prima.
    private var pronta: UIImage? {
        guard let url else { return nil }
        if di == url, let immagine { return immagine }
        return FotoPagina.pronta(url, px)
    }

    var body: some View {
        ZStack {
            if let pronta {
                Image(uiImage: pronta).resizable().scaledToFill()
            } else {
                vuoto
            }
        }
        .task(id: url) {
            guard let url else { return }
            if di == url, immagine != nil { return }
            let nuova = await FotoPagina.carica(url, px: px)
            guard !Task.isCancelled, let nuova else { return }
            immagine = nuova
            di = url
        }
    }
}

/// Le foto salvate sul telefono (scatti, copertine): aperte già piccole e tenute in memoria. Prima la foto intera
/// si riapriva dal disco a ogni ridisegno della riga.
enum FotoLocale {
    private static let pronte: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    /// Una foto appena scattata, che sul disco sta ancora arrivando.
    static func ricorda(_ file: URL, _ immagine: UIImage, px: Int = 360) {
        let lato = max(immagine.size.width, immagine.size.height) * immagine.scale
        pronte.setObject(immagine, forKey: "\(px)|\(file.path)" as NSString, cost: Int(lato * lato * 3))
    }

    static func piccola(_ file: URL, px: Int = 360) -> UIImage? {
        let chiave = "\(px)|\(file.path)" as NSString
        if let i = pronte.object(forKey: chiave) { return i }
        guard let fonte = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        let scelte: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(fonte, 0, scelte as CFDictionary) else { return nil }
        let immagine = UIImage(cgImage: cg)
        pronte.setObject(immagine, forKey: chiave, cost: cg.bytesPerRow * cg.height)
        return immagine
    }
}
