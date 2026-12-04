// Il calcolo gira qui, fuori dalla pagina, così lo schermo non si blocca mentre legge BPM e tonalità.
importScripts('analisi.js');
self.onmessage = (e) => {
  const { campioni, rate } = e.data;
  const t0 = Date.now();
  const r = self.Disctale.analizza(campioni, rate);
  r.ms = Date.now() - t0;
  self.postMessage(r);
};
