// Funzione Supabase "vinyl": il «cervello» di V.I.N.Y.L. (Visionary Independent Neural Yard Label).
// L'app capisce da sola le frasi dell'elenco approvato (regole fisse sul telefono, gratis).
// Solo quando una frase non la capisce la manda qui: Haiku sceglie UNA azione tra quelle che l'app
// sa fare e la rimanda indietro. Qui non si esegue niente: l'azione la fa l'app, e le cose che a voce
// non si fanno (eliminare, pubblicare, Vacanza, comprare, prezzi) l'app le trasforma in «ti porto lì».
//
// Interruttore: VINYL_AI = "on" accende Haiku; senza (o "off") risponde «non ho capito» senza spendere.
// Tetto: lo stesso dell'AI delle foto (profiles.ai_monthly_cap_eur), prenotato prima di ogni chiamata.
//
// Pubblicazione:  supabase functions deploy vinyl
// Secret:         ANTHROPIC_API_KEY (c'è già per ai-cover), VINYL_AI=on per accenderlo

import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const MODEL = Deno.env.get("VINYL_MODEL") ?? "claude-haiku-5-5";
const ACCESO = (Deno.env.get("VINYL_AI") ?? "off") === "on";
// Prezzi in dollari per milione di token (input, output), prompt sotto i 100 000 token; per prudenza 1 $ = 1 €.
const PRICES: Record<string, [number, number]> = {
  "claude-haiku-5-5": [0.1, 0.5],
  "claude-sonnet-5-5": [2, 10],
};
const MAX_FRASE = 300;
const MAX_OUT = 300;

// Tutte le azioni che V.I.N.Y.L. può chiedere all'app. L'app manda quelle che sa fare nella sua versione:
// Haiku può scegliere solo tra quelle (più "nessuna").
const AZIONI: Record<string, string> = {
  apri: "open a section of the app (put its id in 'sezione')",
  indietro: "go back / close the sheet that is open",
  chiudi: "close V.I.N.Y.L. / never mind / cancel",
  scatta: "take a photo of a record (Foto section)",
  registra: "start recording a video of records (Foto section)",
  ferma: "stop the video recording",
  quante_bozze: "how many drafts are waiting (Bozze)",
  dove: "where is a record in the shop's inventory: the record goes in 'testo'",
  quanti_in_vendita: "how many records are for sale (Inventario)",
  cerca_inventario: "search the seller's own inventory: the words go in 'testo'",
  da_spedire: "how many orders must be shipped (Ordini)",
  incassato: "how much money the orders brought in (Ordini)",
  carrello: "open the shopping cart (Cerca)",
  digging: "browse/listen to records of an artist, label or genre on the 3D shelf: the words go in 'testo'",
  valore_collezione: "how much the personal collection is worth",
  cerca_collezione: "search the personal collection: the words go in 'testo'",
  cerca: "search a record on Discogs (to buy or check): the words go in 'testo'",
  scrivi_a: "open the chat with a user: the user's name goes in 'testo'",
  non_letti: "how many unread chat messages",
  negozi: "record shops of a genre: the genre goes in 'testo'",
  che_canzone: "recognise the song that is playing",
  bpm: "measure the BPM of the music that is playing",
  copia_link: "copy the link of the user's public page",
  mia_pagina: "open the user's public page",
  elimina: "the user wants to delete a record: the record goes in 'testo' (the app only shows it, the user deletes)",
  pubblica: "the user wants to publish drafts (the app only opens Bozze, the user publishes)",
  vacanza: "the user wants to turn holiday mode on or off (the app only opens Settings)",
  compra: "the user wants to buy a record or change a price: the record goes in 'testo' (the app only shows it)",
};
const SEZIONI: Record<string, string> = {
  foto: "Foto: camera to photograph records to sell",
  bozze: "Bozze: drafts of listings before publishing",
  inventario: "Inventario: the records the shop has for sale, with their position",
  ordini: "Ordini: orders received, to ship",
  cerca: "Cerca: search Discogs, wantlist, cart, Digging",
  collection: "Collection: the personal record collection on a 3D shelf",
  chat: "Chat: messages with other users",
  settings: "Settings: account, Discogs connection, holiday mode, voice",
  negozi: "Negozi: record shops on a map",
  orecchio: "Orecchio: recognise the song playing",
  bpm: "BPM: measure tempo, key and pitch",
  pagina: "Pagina: the user's public profile page",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
const capito = () => json({ azione: "nessuna", testo: "", sezione: "", risposta: "", cost: 0 });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "solo POST" }, 405);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // 1. Chi chiama? Solo utenti dell'app con una sessione valida.
  const jwt = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: auth } = await admin.auth.getUser(jwt);
  const user = auth?.user;
  if (!user) return json({ error: "accesso richiesto" }, 401);

  // 2. La frase e quello che l'app sa fare
  const body = await req.json().catch(() => null);
  const frase = String(body?.frase ?? "").replace(/\s+/g, " ").trim().slice(0, MAX_FRASE);
  if (!frase) return capito();
  const azioni = (Array.isArray(body?.azioni) ? body.azioni : []).map(String).filter((a: string) => a in AZIONI);
  const sezioni = (Array.isArray(body?.sezioni) ? body.sezioni : []).map(String).filter((s: string) => s in SEZIONI);
  const qui = String(body?.qui ?? "");
  if (azioni.length === 0) return capito();
  if (!ACCESO) return capito();                       // Haiku spento: nessuna spesa

  // 3. Tetto del mese: prenota il massimo possibile, poi si corregge col costo vero
  const { data: profile } = await admin.from("profiles").select("ai_monthly_cap_eur").eq("id", user.id).single();
  const cap = Number(profile?.ai_monthly_cap_eur ?? 3);
  const [pin, pout] = PRICES[MODEL] ?? [5, 25];
  const reserved = (4000 * pin + MAX_OUT * pout) / 1e6;
  const { data: ok } = await admin.rpc("reserve_ai", { p_user: user.id, p_cost: reserved, p_cap: cap });
  if (ok !== true) return json({ error: "tetto AI del mese raggiunto" }, 402);

  const elencoAzioni = azioni.map((a: string) => `- ${a}: ${AZIONI[a]}`).join("\n");
  const elencoSezioni = sezioni.map((s: string) => `- ${s}: ${SEZIONI[s]}`).join("\n");
  const schema = {
    type: "object",
    properties: {
      azione: { type: "string", enum: [...azioni, "nessuna"] },
      testo: { type: "string" },
      sezione: { type: "string", enum: [...sezioni, ""] },
      risposta: { type: "string" },
    },
    required: ["azione", "testo", "sezione", "risposta"],
    additionalProperties: false,
  };
  const system = `You are V.I.N.Y.L., the voice assistant inside Vinyl Hustler, an Italian iPhone app for record sellers and collectors.
The user spoke one short phrase in Italian (speech-to-text, so words can be misheard). Pick the ONE action of the app that the user wants.

Actions the app can do:
${elencoAzioni}
- nessuna: none of the above fits (a question outside the app, small talk, or unclear)

Sections (for 'apri'):
${elencoSezioni}

Rules:
- 'testo': the record, artist, label, genre or user name exactly as the user said it (keep their capitalisation, fix only obvious speech-to-text slips); empty if the action needs none.
- 'sezione': only for 'apri', otherwise empty.
- 'risposta': only for 'nessuna': one short sentence in Italian, informal "tu", saying what you can do (e.g. "Posso aprire le sezioni, cercare dischi e dirti ordini e bozze."). Never invent numbers, prices or data. Empty for every other action.
- Deleting, publishing, holiday mode, buying and prices are never done by voice: use elimina, pubblica, vacanza or compra and the app will only show the place.
- The user is now in the section: ${qui || "unknown"}.`;

  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "x-api-key": Deno.env.get("ANTHROPIC_API_KEY")!,
      "anthropic-version": "2023-06-01",
      "content-type": "application/json",
    },
    body: JSON.stringify({
      model: MODEL,
      max_tokens: MAX_OUT,
      system,
      messages: [{ role: "user", content: frase }],
      output_config: { format: { type: "json_schema", schema }, effort: "low" },
    }),
  });
  if (!res.ok) {
    await admin.rpc("adjust_ai", { p_user: user.id, p_delta: -reserved, p_call: false });   // restituisce la prenotazione
    console.error(`Anthropic ${res.status}: ${await res.text()}`);
    return json({ error: "AI non disponibile, riprova tra poco" }, 502);
  }
  const msg = await res.json();
  const cost = (msg.usage.input_tokens * pin + msg.usage.output_tokens * pout) / 1e6;
  await admin.from("ai_calls").insert({
    user_id: user.id, task: "vinyl", model: MODEL, input_tokens: msg.usage.input_tokens,
    output_tokens: msg.usage.output_tokens, cost_eur: cost,
  });
  await admin.rpc("adjust_ai", { p_user: user.id, p_delta: cost - reserved, p_call: true });   // costo vero

  // 4. Risposta all'app, ricontrollata: solo azioni e sezioni ammesse
  let out: Record<string, unknown> = {};
  try {
    const text = (msg.content ?? []).find((b: { type: string }) => b.type === "text")?.text ?? "{}";
    out = msg.stop_reason === "end_turn" ? JSON.parse(text) : {};
  } catch {
    out = {};
  }
  const azione = azioni.includes(String(out.azione)) ? String(out.azione) : "nessuna";
  const sezione = sezioni.includes(String(out.sezione)) ? String(out.sezione) : "";
  if (azione === "apri" && !sezione) return json({ azione: "nessuna", testo: "", sezione: "", risposta: "", cost });
  return json({
    azione,
    testo: String(out.testo ?? "").trim().slice(0, 120),
    sezione: azione === "apri" ? sezione : "",
    risposta: azione === "nessuna" ? String(out.risposta ?? "").trim().slice(0, 200) : "",
    cost,
  });
});
