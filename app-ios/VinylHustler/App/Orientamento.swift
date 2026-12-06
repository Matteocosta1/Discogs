import Observation
import SwiftUI
import UIKit

/// V104 · L'ORIZZONTALE SOLO PER LO SCAFFALE. Tutta l'app resta in verticale; quando lo scaffale della Collection è a
/// schermo (e niente gli sta sopra) il telefono può girare. Appena lo scaffale se ne va, l'app torna dritta da sola.
@MainActor @Observable final class Orientamento {
    static let shared = Orientamento()
    /// Lo scaffale è a schermo: il telefono può girare.
    private(set) var libero = false

    var maschera: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }          // su iPad come prima
        return libero ? .allButUpsideDown : .portrait
    }

    func libera(_ si: Bool) {
        guard si != libero else { return }
        libero = si
        for scena in UIApplication.shared.connectedScenes {
            guard let s = scena as? UIWindowScene else { continue }
            for w in s.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            if !si, UIDevice.current.userInterfaceIdiom != .pad {
                s.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}

/// Serve solo a dire a iOS, momento per momento, in che versi può stare l'app.
final class DelegatoApp: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Orientamento.shared.maschera
    }
}
