# Vinyl Hustler · prove vere

Pagine di prova che funzionano davvero sul telefono, fuori dall'app.

- **BPM** (`index.html`): il microfono dell'iPhone ascolta il disco che suona e legge BPM e tonalità, tutto sul telefono. Il motore è disctale-key 0.1.0 di Formray (licenza MIT, vedi `LICENSE-DISCTALE`), tradotto in JavaScript in `analisi.js` con le stesse soglie. Sui sei segnali di prova dà gli stessi numeri del crate originale in Rust.
- **YouTube** (`youtube.html`): prova dei metodi permessi per i brani che hanno solo il video YouTube. Lettore ufficiale con le sole velocità che YouTube dà per quel video (`getAvailablePlaybackRates` / `setPlaybackRate`, tonalità ferma), BPM e tonalità dal microfono mentre il video suona (stesso motore di `index.html`), battito a mano e campo `bpm` di Deezer (solo i dati, niente audio). Il registro si copia e si incolla in chat.

Qui ci sono solo le pagine di prova: l'app sta sul ramo `claude/ciao-ttimyc`.
