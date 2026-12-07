# Funzioni da aggiungere a Vinyl Hustler (4 dic 2026)

Dettate a voce da Alessandro con JARVIS, da leggere insieme a docs/strategia-vs-disctale.md.

## 1. Registrazione
- Oltre alle foto che ci sono già, registrazione video/audio.
- Due modi: tenendo premuto REC, e a tocco singolo come su Instagram: un tocco avvia, un tocco ferma, senza dover tenere premuto.

## 2. Negozi di dischi (stile Google)
- Mappa dei negozi di dischi vicino a dove si trova l'utente, nel raggio scelto (es. 30 km a Milano; stessa dinamica a Berlino o ovunque).
- Scheda del negozio come su Google: recensioni, anteprima delle foto, link al sito se c'è, orari di apertura.
- Dati di partenza: OpenStreetMap e Discogs, con segnalazioni e correzioni degli utenti.

## 3. Shazam
- Sezione di riconoscimento musicale fatta bene, in stile Discosizer.

## 4. BPM
- Strumento semplice per misurare i BPM, pensato per il digging (capire cosa si ha tra le mani).
- Deve funzionare anche senza Internet: il calcolo avviene sul telefono, senza server (nei negozi e nei mercatini spesso non c'è rete).
- Il BPM si può misurare anche battendo il tempo col dito (tap tempo): l'utente tocca a ritmo e l'app ne ricava la media.
- Mini mix: da valutare. Verificato il 4 dic 2026: Disctale non ha il mini mix (né sul sito né nel codice pubblico), quindi non rientra nella regola Disctale.

## 5. Regola Disctale
- Se Disctale ha una funzione, la mettiamo anche noi, fatta meglio, in stile Discosizer.

## 6. Mini JARVIS per la navigazione
- Nome (deciso da Alessandro il 6 dic 2026): V.I.N.Y.L. – Visionary Independent Neural Yard Label.
- Versione piccolissima di JARVIS, solo per muoversi dentro l'applicazione, agile.
- Il carattere lo forma Alessandro (come per il clone di Messina), senza emotività e senza il resto di JARVIS.
- Nota di JARVIS: valutare prima una navigazione a regole nell'app, con l'intelligenza solo per le frasi non capite.
- Nell'app dalla V106 (7 dic 2026): regole fisse sul telefono per l'elenco approvato, Haiku (funzione `vinyl` sul server, spenta finché Alessandro non dice di accenderla) per le frasi non capite, risposta scritta e voce Apple, si apre tenendo premuta la barra.

## 7. Cosa prendere dal repository aperto di Disctale
- Disctale ha pubblicato il codice del suo motore per BPM e tonalità di brevi pezzi di musica, scritto in Rust, con licenza MIT o Apache 2.0. Va riletta la licenza esatta nel loro repository prima di usarlo.
- Si può riusare davvero, a patto di tenere la licenza e il loro nome nei file usati. Niente copie di nascosto.
- Prendere: l'idea e la logica di stima di BPM e tonalità, utile per lo strumento BPM semplice (punto 4).
- Lasciare: tutto ciò che è server e riconoscimento dei brani sconosciuti. Non è l'app, e per Vinyl Hustler i BPM restano uno strumento semplice di digging, non una sezione da DJ.
- Da fare con Code: leggere il repository, dire cosa vale la pena portare e cosa rifare meglio, in stile Discosizer.
8. Shazam deve riconoscere anche i vinili che suonano in negozio.
