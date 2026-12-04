/*
 * Tempo e tonalità di un pezzo di audio mono, oppure il motivo per cui non si danno.
 *
 * Traduzione in JavaScript di disctale-key 0.1.0 (crates/disctale-key/src/lib.rs),
 * https://github.com/formray/disctale-bpm-key-detector — stesse soglie, stessi passi.
 *
 * MIT License
 *
 * Copyright (c) 2026 Formray (Giuseppe Albrizio)
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 *
 * I profili delle tonalità sono di Á. Faraldo, S. Jordà e P. Herrera, «A Multi-Profile
 * Method for Key Estimation in EDM», AES Semantic Audio 2017.
 */
(function (globale) {
  'use strict';
  const MIN_SECONDS = 10;
  const SILENCE_RMS = 1e-4;

  // ---------------------------------------------------------------- ingresso
  function prepara(samples, rate) {
    if (!(rate >= 4000 && rate <= 384000)) return { err: 'InvalidInput' };
    for (let i = 0; i < samples.length; i++) if (!Number.isFinite(samples[i])) return { err: 'InvalidInput' };
    if (samples.length < MIN_SECONDS * rate) return { err: 'TooShort' };
    let s2 = 0; for (let i = 0; i < samples.length; i++) s2 += samples[i] * samples[i];
    const rms = Math.sqrt(s2 / samples.length);
    if (rms < SILENCE_RMS) return { err: 'Silent' };
    const out = new Float64Array(samples.length);
    for (let i = 0; i < samples.length; i++) out[i] = samples[i] / rms;
    return { signal: out };
  }

  // ---------------------------------------------------------------- spettri
  function fft(re, im) {
    const n = re.length;
    let j = 0;
    for (let i = 1; i < n; i++) {
      let bit = n >> 1;
      while (j & bit) { j ^= bit; bit >>= 1; }
      j |= bit;
      if (i < j) { let t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
    }
    for (let len = 2; len <= n; len <<= 1) {
      const angle = -2 * Math.PI / len, sr = Math.cos(angle), si = Math.sin(angle), half = len >> 1;
      for (let start = 0; start < n; start += len) {
        let wr = 1, wi = 0;
        for (let k = 0; k < half; k++) {
          const a = start + k, b = a + half;
          const tr = re[b] * wr - im[b] * wi, ti = re[b] * wi + im[b] * wr;
          re[b] = re[a] - tr; im[b] = im[a] - ti; re[a] += tr; im[a] += ti;
          const nx = wr * sr - wi * si; wi = wr * si + wi * sr; wr = nx;
        }
      }
    }
  }
  function perOgniSpettro(signal, frame, hop, ogni) {
    const win = new Float64Array(frame);
    for (let n = 0; n < frame; n++) win[n] = 0.5 - 0.5 * Math.cos(2 * Math.PI * n / frame);
    const scale = 2 / frame, re = new Float64Array(frame), im = new Float64Array(frame), mag = new Float64Array(frame / 2 + 1);
    for (let start = 0; start + frame <= signal.length; start += hop) {
      for (let n = 0; n < frame; n++) { re[n] = signal[start + n] * win[n]; im[n] = 0; }
      fft(re, im);
      for (let k = 0; k < mag.length; k++) mag[k] = Math.sqrt(re[k] * re[k] + im[k] * im[k]) * scale;
      ogni(mag);
    }
  }
  const potenzaDiDue = (len) => 1 << Math.floor(Math.log2(Math.max(len, 2)));

  // ---------------------------------------------------------------- tempo
  const ENVELOPE_RATE = 200, ONSET_LOW_HZ = 30, ONSET_TOP_HZ = 5000, ONSET_BANDS = 40, ONSET_COMPRESSION = 100;
  const MIN_BPM = 50, MAX_BPM = 220, HARMONICS = 4, LAG_STEP = 0.05, SAME_PEAK = 1.04, WINDOW_AGREEMENT = 1.02;
  const WINDOW_SECONDS = 10, WINDOW_HOP_SECONDS = 5, PRIOR_CENTRE_BPM = 120, PRIOR_WIDTH_OCTAVES = 1;
  const MIN_PERIODICITY = 0.1, OCTAVE_RIVAL = 0.5, NO_ACCENT = 0.9, PRIOR_TIE = 0.9, THREE_TWO_RIVAL = 1.0;

  function relazione(ratio) {
    const near = (t) => Math.abs(Math.abs(Math.log(ratio)) - Math.log(t)) < Math.log(SAME_PEAK);
    if (near(2)) return 'Octave';
    if (near(1.5)) return 'ThreeTwo';
    return 'Other';
  }
  function autoSomiglianza(env, maxLag) {
    const n = env.length; let mean = 0; for (let i = 0; i < n; i++) mean += env[i]; mean /= n;
    const c = new Float64Array(n); for (let i = 0; i < n; i++) c[i] = env[i] - mean;
    const L = Math.min(maxLag, n - 1), r = new Float64Array(L + 1);
    for (let lag = 0; lag <= L; lag++) { let s = 0; for (let i = 0; i < n - lag; i++) s += c[i] * c[i + lag]; r[lag] = s / (n - lag); }
    const zero = r[0];
    if (zero <= 0) return new Float64Array(r.length);
    for (let i = 0; i < r.length; i++) r[i] /= zero;
    return r;
  }
  function at(sim, lag) {
    const i = Math.floor(lag);
    if (i + 1 >= sim.length) return 0;
    const f = lag - i; return sim[i] * (1 - f) + sim[i + 1] * f;
  }
  function comb(sim, lag) { let s = 0; for (let k = 1; k <= HARMONICS; k++) s += Math.max(0, at(sim, k * lag)); return s / HARMONICS; }
  function prior(bpm) { const o = Math.log2(bpm / PRIOR_CENTRE_BPM) / PRIOR_WIDTH_OCTAVES; return Math.exp(-0.5 * o * o); }

  function polso(env, fps) {
    const lagOf = (bpm) => 60 * fps / bpm, shortest = lagOf(MAX_BPM), longest = lagOf(MIN_BPM);
    const reach = Math.ceil(HARMONICS * longest * SAME_PEAK) + 2;
    if (env.length <= reach) return null;
    const sim = autoSomiglianza(env, reach);
    const steps = Math.floor((longest - shortest) / LAG_STEP) + 1;
    const lags = new Float64Array(steps), score = new Float64Array(steps);
    for (let i = 0; i < steps; i++) { lags[i] = shortest + i * LAG_STEP; score[i] = comb(sim, lags[i]) * prior(60 * fps / lags[i]); }
    let best = -1;
    for (let i = 1; i < steps - 1; i++) if (score[i] > 0 && score[i] >= score[i - 1] && score[i] >= score[i + 1] && (best < 0 || score[i] > score[best])) best = i;
    if (best < 0) return null;
    const half = (lag) => lag / 2 < shortest ? 0 : at(sim, lag / 2) / at(sim, lag);
    let lag = lags[best];
    if (half(lag) >= NO_ACCENT && prior(lagOf(lag / 2)) >= PRIOR_TIE * prior(lagOf(lag))) lag /= 2;
    const own = comb(sim, lag);
    const rival = (target) => {
      if (!(target >= shortest && target <= longest) || own <= 0) return 0;
      let most = 0; for (let c = target / SAME_PEAK; c <= target * SAME_PEAK; c += LAG_STEP) most = Math.max(most, comb(sim, c));
      return most / own;
    };
    return { lag, clarity: at(sim, lag), half: half(lag), threeTwo: Math.max(rival(lag * 1.5), rival(lag / 1.5)) };
  }
  function rifinisci(env, lag) {
    const multiples = Math.max(1, Math.floor(Math.floor(env.length / 2) / lag));
    const reach = Math.ceil(multiples * lag * 1.02) + 2;
    const sim = autoSomiglianza(env, reach);
    const fit = (l) => { let s = 0; for (let k = 1; k <= multiples; k++) s += at(sim, k * l); return s; };
    let best = [lag, fit(lag)];
    for (let c = lag * 0.99; c <= lag * 1.01; c += 0.002) { const v = fit(c); if (v > best[1]) best = [c, v]; }
    return best[0];
  }
  function inviluppoAttacchi(signal, rate) {
    const hop = Math.max(1, Math.round(rate / ENVELOPE_RATE)), fps = rate / hop, frame = potenzaDiDue(rate * 0.06);
    const mel = (hz) => 2595 * Math.log10(1 + hz / 700), low = mel(ONSET_LOW_HZ), high = mel(ONSET_TOP_HZ);
    const bandOf = new Int32Array(frame / 2 + 1).fill(-1), width = new Int32Array(ONSET_BANDS);
    for (let k = 0; k <= frame / 2; k++) { const hz = k * rate / frame;
      if (hz >= ONSET_LOW_HZ && hz < ONSET_TOP_HZ) { bandOf[k] = Math.min(ONSET_BANDS - 1, Math.floor((mel(hz) - low) / (high - low) * ONSET_BANDS)); width[bandOf[k]]++; } }
    let previous = null; const flux = [], bands = new Float64Array(ONSET_BANDS);
    perOgniSpettro(signal, frame, hop, (mag) => {
      bands.fill(0);
      for (let k = 0; k < mag.length; k++) if (bandOf[k] >= 0) bands[bandOf[k]] += mag[k];
      const logs = []; for (let b = 0; b < ONSET_BANDS; b++) if (width[b] > 0) logs.push(Math.log(1 + ONSET_COMPRESSION * bands[b] / width[b]));
      if (!previous) flux.push(0); else { let s = 0; for (let i = 0; i < logs.length; i++) s += Math.max(0, logs[i] - previous[i]); flux.push(s); }
      previous = logs;
    });
    const reach = Math.round(0.1 * fps), prefix = new Float64Array(flux.length + 1);
    for (let i = 0; i < flux.length; i++) prefix[i + 1] = prefix[i] + flux[i];
    const peaks = new Float64Array(flux.length);
    for (let i = 0; i < flux.length; i++) { const lo = Math.max(0, i - reach), hi = Math.min(flux.length, i + reach + 1); peaks[i] = Math.max(0, flux[i] - (prefix[hi] - prefix[lo]) / (hi - lo)); }
    const kernel = [1, 2, 3, 2, 1], env = new Float64Array(peaks.length);
    for (let i = 0; i < peaks.length; i++) { let s = 0, w = 0; for (let j = 0; j < 5; j++) { const n = i + j - 2; if (n >= 0 && n < peaks.length) { s += kernel[j] * peaks[n]; w += kernel[j]; } } env[i] = s / w; }
    return { env, fps };
  }
  function leggiTempo(signal, rate) {
    const { env, fps } = inviluppoAttacchi(signal, rate);
    const window = Math.min(Math.floor(WINDOW_SECONDS * fps), env.length);
    const count = env.length <= window ? 1 : Math.round((env.length - window) / (WINDOW_HOP_SECONDS * fps)) + 1;
    const windows = [];
    for (let i = 0; i < count; i++) {
      const start = count === 1 ? 0 : Math.floor(i * (env.length - window) / (count - 1));
      const p = polso(env.subarray(start, start + window), fps);
      if (p && p.clarity >= MIN_PERIODICITY) windows.push(60 * fps / p.lag);
    }
    const unrelated = (a, b) => Math.abs(Math.log(a / b)) > Math.log(WINDOW_AGREEMENT) && relazione(a / b) === 'Other';
    const esito = { inviluppo: env, fps, finestre: windows };
    if (windows.some((a) => windows.some((b) => unrelated(a, b)))) return { ...esito, no: 'UnstableTempo' };
    const p = polso(env, fps);
    if (!p || p.clarity < MIN_PERIODICITY) return { ...esito, no: 'NoSteadyPulse' };
    const bpm = 60 * fps / p.lag;
    if (windows.some((w) => unrelated(w, bpm))) return { ...esito, no: 'UnstableTempo' };
    const agreeing = windows.filter((w) => Math.abs(Math.log(w / bpm)) <= Math.log(WINDOW_AGREEMENT)).length;
    if (agreeing * 2 < count) return { ...esito, no: windows.some((w) => relazione(w / bpm) === 'Octave') ? 'DoubleOrHalfTime' : 'NoSteadyPulse' };
    if (p.half >= OCTAVE_RIVAL) return { ...esito, no: 'DoubleOrHalfTime', candidato: bpm };
    if (p.threeTwo >= THREE_TWO_RIVAL) return { ...esito, no: 'ThreeAgainstTwo', candidato: bpm };
    const rival = Math.max(p.half / OCTAVE_RIVAL, p.threeTwo / THREE_TWO_RIVAL);
    return { ...esito, bpm: 60 * fps / rifinisci(env, p.lag), sicurezza: Math.min(1, Math.max(0, p.clarity * (1 - rival))) };
  }

  // ---------------------------------------------------------------- tonalità
  const MAJOR_PROFILE = [1.00, 0.00, 0.42, 0.00, 0.53, 0.37, 0.00, 0.77, 0.00, 0.38, 0.21, 0.30];
  const MINOR_PROFILE = [1.00, 0.00, 0.36, 0.39, 0.00, 0.38, 0.00, 0.74, 0.27, 0.00, 0.42, 0.23];
  const LOWEST_NOTE = 28, HIGHEST_NOTE = 96, BASS_TOP_NOTE = 52, BASS_WEIGHT = 0.5, MIN_TONAL_SHARE = 0.0025;
  const MIN_KEY_MARGIN = 0.12, FLOOR_REACH_HZ = 27, HELD_OVER_FLOOR = 3, PARTIAL_OVER_FLOOR = 1.5, MIN_DISTINCT_NOTES = 3;

  function mediana(arr, n) {                       // l'elemento in posizione n/2 dopo l'ordinamento (come select_nth_unstable)
    const a = Array.prototype.slice.call(arr, 0, n).sort((x, y) => x - y); return a[Math.floor(n / 2)];
  }
  function toni(signal, rate) {
    const frame = potenzaDiDue(rate * 0.75), reach = Math.round(FLOOR_REACH_HZ * frame / rate), bins = [];
    for (let k = 1; k <= frame / 2; k++) {
      const hz = k * rate / frame, pitch = 69 + 12 * Math.log2(hz / 440), note = Math.round(pitch), weight = 1 - 2 * Math.abs(pitch - note);
      if (note >= LOWEST_NOTE && note < HIGHEST_NOTE && weight > 0) bins.push([k, note, weight]);
    }
    const t = { bass: new Float64Array(12), upper: new Float64Array(12), held: 0 };
    let total = 0, held = 0; const vicini = new Float64Array(2 * reach + 1);
    perOgniSpettro(signal, frame, frame / 2, (mag) => {
      for (const [k, note, weight] of bins) {
        total += weight * mag[k];
        const lo = Math.max(0, k - reach), hi = Math.min(mag.length, k + reach + 1), n = hi - lo;
        for (let i = 0; i < n; i++) vicini[i] = mag[lo + i];
        const floor = mediana(vicini, n);
        held += weight * Math.max(0, mag[k] - HELD_OVER_FLOOR * floor);
        const part = weight * Math.max(0, mag[k] - PARTIAL_OVER_FLOOR * floor), cls = note % 12;
        if (note < BASS_TOP_NOTE) t.bass[cls] += part; else t.upper[cls] += part;
      }
    });
    t.heldShare = total > 0 ? held / total : 0;
    return t;
  }
  function unita(v) { let s = 0; for (const x of v) s += x; return Array.from(v, (x) => s > 0 ? x / s : 0); }
  function correlazione(a, b) {
    let ma = 0, mb = 0; for (let i = 0; i < 12; i++) { ma += a[i]; mb += b[i]; } ma /= 12; mb /= 12;
    let c = 0, va = 0, vb = 0; for (let i = 0; i < 12; i++) { c += (a[i] - ma) * (b[i] - mb); va += (a[i] - ma) ** 2; vb += (b[i] - mb) ** 2; }
    return va <= 0 || vb <= 0 ? 0 : c / Math.sqrt(va * vb);
  }
  function noteDistinte(ch) {
    const floor = Math.min(...ch), above = ch.map((c) => c - floor), tot = above.reduce((a, b) => a + b, 0);
    if (tot <= 0) return 0; return 1 / above.reduce((a, x) => a + (x / tot) ** 2, 0);
  }
  function leggiTonalita(signal, rate) {
    const t = toni(signal, rate), b = unita(t.bass), u = unita(t.upper), chroma = u.map((x, i) => BASS_WEIGHT * b[i] + x);
    const esito = { cromatico: chroma, quotaTenuta: t.heldShare };
    if (t.heldShare < MIN_TONAL_SHARE) return { ...esito, no: 'NoTonalContent' };
    const fits = [];
    for (let tonic = 0; tonic < 12; tonic++) for (const [modo, prof] of [['Major', MAJOR_PROFILE], ['Minor', MINOR_PROFILE]]) {
      const rot = prof.map((_, i) => prof[(i + 12 - tonic) % 12]); fits.push({ r: correlazione(chroma, rot), tonic, modo });
    }
    fits.sort((x, y) => y.r - x.r);
    const margin = fits[0].r - fits[1].r, heldV = Array.from(t.bass, (x, i) => x + t.upper[i]), notes = noteDistinte(heldV);
    Object.assign(esito, { classifica: fits, margine: margin, note: notes });
    if (notes < MIN_DISTINCT_NOTES || margin < MIN_KEY_MARGIN) return { ...esito, no: 'AmbiguousKey' };
    return { ...esito, tonica: fits[0].tonic, modo: fits[0].modo, sicurezza: Math.min(1, Math.max(0, margin)) };
  }

  function analizza(samples, rate) {
    const p = prepara(samples, rate);
    if (p.err) return { tempo: { no: p.err }, tonalita: { no: p.err } };
    return { tempo: leggiTempo(p.signal, rate), tonalita: leggiTonalita(p.signal, rate) };
  }
  // Open Key (1d = Do maggiore, 1m = La minore) e il codice a numero e lettera usato dai DJ (8B = Do maggiore, 8A = La minore)
  function openKey(tonic, modo) { return modo === 'Major' ? (tonic * 7 % 12 + 1) + 'd' : ((tonic + 3) * 7 % 12 + 1) + 'm'; }
  function codice(tonic, modo) { const n = modo === 'Major' ? tonic * 7 % 12 + 1 : (tonic + 3) * 7 % 12 + 1; return ((n + 6) % 12 + 1) + (modo === 'Major' ? 'B' : 'A'); }

  const api = { analizza, openKey, codice, MIN_SECONDS };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else globale.Disctale = api;
})(typeof self !== 'undefined' ? self : this);
