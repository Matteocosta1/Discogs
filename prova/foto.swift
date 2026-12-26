import ImageIO
import SwiftUI
import UIKit
enum FotoPagina {
    private static let pronte: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()

    /// La misura in punti dello schermo → i pixel da tenere (tre misure sole, così la stessa foto si riusa).
    static func pixel(_ lato: CGFloat) -> Int { lato <= 140 ? 360 : (lato <= 200 ? 540 : 750) }

    private static func chiave(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.absoluteString)" as NSString }

    static func pronta(_ url: URL, _ px: Int) -> UIImage? { pronte.object(forKey: chiave(url, px)) }

    static func carica(_ url: URL, px: Int) async -> UIImage? {
        let k = chiave(url, px)
        if let i = pronte.object(forKey: k) { return i }
        guard let risposta = try? await URLSession.shared.data(from: url) else { return nil }
        guard let fonte = CGImageSourceCreateWithData(risposta.0 as CFData, nil) else { return nil }
        let scelte: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        guard let piccola = CGImageSourceCreateThumbnailAtIndex(fonte, 0, scelte as CFDictionary) else { return nil }
        let immagine = UIImage(cgImage: piccola)
        pronte.setObject(immagine, forKey: k, cost: piccola.bytesPerRow * piccola.height)
        return immagine
    }
}

