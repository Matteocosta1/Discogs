import Observation
import SwiftUI
import UIKit

/// V104 · L'ORIZZONTALE SOLO PER LO SCAFFALE. Tutta l'app resta in verticale; quando lo scaffale della Collection è a
/// schermo (e niente gli sta sopra) il telefono può girare. Appena lo scaffale se ne va, l'app torna dritta da sola.
/// V105 · Lo scaffale ora c'è anche nel Digging di Cerca: ognuno dei due chiede e toglie il permesso per conto suo.
@MainActor @Observable final class Orientamento {
    static let shared = Orientamento()
    /// Uno scaffale è a schermo: il telefono può girare.
    private(set) var libero = false
    /// Chi ha chiesto di poter girare adesso («collection», «digging»).
    private var chi: Set<String> = []

    /// Questo scaffale ha il permesso di girare (la Collection non deve girare perché lo ha chiesto il Digging).
    func eLibero(per nome: String) -> Bool { chi.contains(nome) }

    var maschera: UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }          // su iPad come prima
        return libero ? .allButUpsideDown : .portrait
    }

    func libera(_ si: Bool, per nome: String = "collection") {
        if si { chi.insert(nome) } else { chi.remove(nome) }
        let ora = !chi.isEmpty
        guard ora != libero else { return }
        libero = ora
        for scena in UIApplication.shared.connectedScenes {
            guard let s = scena as? UIWindowScene else { continue }
            for w in s.windows {
                // V105: anche le schermate aperte sopra (il Digging è a tutto schermo sopra Cerca)
                var vc = w.rootViewController
                while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
            }
            if !ora, UIDevice.current.userInterfaceIdiom != .pad {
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
