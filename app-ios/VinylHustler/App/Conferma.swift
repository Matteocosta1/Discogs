import SwiftUI

/// V102 · Il riquadro di conferma uguale in tutta l'app e su ogni iOS, al posto del menu di Apple (che da iOS 26
/// è un fumetto attaccato al tasto e su iOS 18 sale dal basso): nero col bordo verde, la domanda al centro,
/// poi «Annulla» (bordo verde) e l'azione (bordo rosso se toglie qualcosa). Tasti vuoti, come nel mock-up.
struct TastoConferma: Identifiable {
    let id = UUID()
    let titolo: String
    var rosso = false
    let azione: () -> Void
}

extension View {
    /// Mostra il riquadro quando `isPresented` diventa vero. Con un solo tasto: «Annulla» e il tasto affiancati;
    /// con più tasti: uno sotto l'altro, «Annulla» in fondo. L'azione parte dopo che il riquadro si è chiuso.
    func conferma(_ domanda: String, messaggio: String? = nil, isPresented: Binding<Bool>,
                  tasti: [TastoConferma]) -> some View {
        modifier(ConfermaModifier(domanda: domanda, messaggio: messaggio, isPresented: isPresented, tasti: tasti))
    }
}

private struct ConfermaModifier: ViewModifier {
    let domanda: String
    let messaggio: String?
    @Binding var isPresented: Bool
    let tasti: [TastoConferma]
    /// Il velo a tutto schermo (sopra anche fotocamera e schede aperte); si apre senza la salita di Apple.
    @State private var velo = false
    @State private var scelto: TastoConferma?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, v in
                guard v != velo else { return }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { velo = v }
            }
            .fullScreenCover(isPresented: $velo, onDismiss: {
                // prima l'azione (può leggere lo stato che apre il riquadro, es. la bozza da eliminare), poi si chiude
                let t = scelto
                scelto = nil
                t?.azione()
                isPresented = false
            }) {
                RiquadroConferma(domanda: domanda, messaggio: messaggio, tasti: tasti) { t in
                    scelto = t
                    var tr = Transaction()
                    tr.disablesAnimations = true
                    withTransaction(tr) { velo = false }
                }
                .presentationBackground(.clear)
            }
    }
}

private struct RiquadroConferma: View {
    let domanda: String
    let messaggio: String?
    let tasti: [TastoConferma]
    let fine: (TastoConferma?) -> Void
    @State private var dentro = false
    @State private var chiudendo = false

    var body: some View {
        ZStack {
            Color.black.opacity(dentro ? 0.55 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { chiudi(nil) }
                .accessibilityHidden(true)
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text(domanda)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if let messaggio, !messaggio.isEmpty {
                        Text(messaggio)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                if tasti.count == 1, let t = tasti.first {
                    HStack(spacing: 10) {
                        annulla
                        tasto(t)
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(tasti) { tasto($0) }
                        annulla
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 340)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .stroke(Theme.glow.opacity(0.45), lineWidth: 1))
            .padding(.horizontal, 24)
            .scaleEffect(dentro ? 1 : 0.92)
            .opacity(dentro ? 1 : 0)
            .accessibilityAddTraits(.isModal)
        }
        .onAppear { withAnimation(.spring(duration: 0.28, bounce: 0.2)) { dentro = true } }
    }

    private var annulla: some View {
        Button("Annulla") { chiudi(nil) }
            .buttonStyle(TastoBordoStyle())
    }

    @ViewBuilder private func tasto(_ t: TastoConferma) -> some View {
        if t.rosso {
            Button(t.titolo) { chiudi(t) }.buttonStyle(TastoRossoStyle())
        } else {
            Button(t.titolo) { chiudi(t) }.buttonStyle(TastoBordoStyle())
        }
    }

    /// Il riquadro rimpicciolisce e sfuma, poi si chiude il velo e parte l'azione scelta.
    private func chiudi(_ t: TastoConferma?) {
        guard !chiudendo else { return }
        chiudendo = true
        withAnimation(.easeOut(duration: 0.16)) {
            dentro = false
        } completion: {
            fine(t)
        }
    }
}
