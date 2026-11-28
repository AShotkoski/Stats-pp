// Hand-rolled SVG charts: thin marks, hairline grid, one y-axis, hover tooltips.
const TMSCharts = (() => {
  const NS = 'http://www.w3.org/2000/svg';
  const M = { top: 14, right: 18, bottom: 30, left: 62 };

  function el(name, attrs = {}, parent) {
    const e = document.createElementNS(NS, name);
    for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
    if (parent) parent.appendChild(e);
    return e;
  }

  // ---- shared tooltip (values lead, labels follow; textContent only) ----
  let tip;
  function tooltip() {
    if (!tip) {
      tip = document.createElement('div');
      tip.className = 'viz-tip';
      tip.setAttribute('role', 'status');
      document.body.appendChild(tip);
    }
    return tip;
  }
  function showTip(clientX, clientY, lines) {
    const t = tooltip();
    t.replaceChildren();
    for (const l of lines) {
      const row = document.createElement('div');
      row.className = 'viz-tip-row';
      if (l.color) {
        const key = document.createElement('span');
        key.className = 'viz-tip-key';
        key.style.background = l.color;
        row.appendChild(key);
      }
      const v = document.createElement('strong');
      v.textContent = l.value;
      row.appendChild(v);
      if (l.label) {
        const s = document.createElement('span');
        s.textContent = l.label;
        row.appendChild(s);
      }
      t.appendChild(row);
    }
    t.style.display = 'block';
    const r = t.getBoundingClientRect();
    let x = clientX + 14, y = clientY + 14;
    if (x + r.width > window.innerWidth - 8) x = clientX - r.width - 14;
    if (y + r.height > window.innerHeight - 8) y = clientY - r.height - 14;
    t.style.left = `${x}px`;
    t.style.top = `${y}px`;
  }
  function hideTip() { if (tip) tip.style.display = 'none'; }

  // ---- scales & ticks ----
  function niceStep(range, target) {
    const raw = range / Math.max(1, target);
    const p = Math.pow(10, Math.floor(Math.log10(raw)));
    const n = raw / p;
    return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10) * p;
  }
  function niceTicks(min, max, target = 5) {
    if (min === max) { min -= 1; max += 1; }
    const step = niceStep(max - min, target);
    const lo = Math.floor(min / step) * step, hi = Math.ceil(max / step) * step;
    const ticks = [];
    for (let v = lo; v <= hi + step * 1e-9; v += step) ticks.push(+v.toFixed(10));
    return { lo, hi, ticks, step };
  }
  const TIME_STEPS = [60, 120, 300, 600, 900, 1800, 3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, 86400, 2 * 86400, 3 * 86400, 4 * 86400, 7 * 86400, 14 * 86400, 30 * 86400, 61 * 86400, 91 * 86400, 182 * 86400, 365 * 86400];
  function timeTicks(min, max, target = 5) {
    if (min === max) { min -= 1800; max += 1800; }
    const step = TIME_STEPS.find(s => (max - min) / s <= target) || TIME_STEPS[TIME_STEPS.length - 1];
    const offset = new Date().getTimezoneOffset() * 60;  // align day ticks to local midnight
    const lo = Math.floor((min - offset) / step) * step + offset;
    const ticks = [];
    for (let v = lo; v <= max; v += step) if (v >= min) ticks.push(v);
    if (!ticks.length) ticks.push(min);
    const p = n => String(n).padStart(2, '0');
    const fmt = v => {
      const d = new Date(v * 1000);
      return step < 86400 && max - min < 2 * 86400 ? `${p(d.getHours())}:${p(d.getMinutes())}` : `${d.getFullYear() !== new Date().getFullYear() ? d.getFullYear() + '-' : ''}${p(d.getMonth() + 1)}-${p(d.getDate())}`;
    };
    return { lo: min, hi: max, ticks, fmt };
  }

  function frame(container, height) {
    container.replaceChildren();
    const W = Math.max(280, Math.floor(container.clientWidth || 600));
    const svg = el('svg', { width: W, height, viewBox: `0 0 ${W} ${height}`, class: 'viz' }, container);
    return { svg, W, H: height, iw: W - M.left - M.right, ih: height - M.top - M.bottom };
  }

  function yAxis(g, f, ticks, sy, fmt) {
    for (const t of ticks) {
      const y = sy(t);
      el('line', { x1: M.left, x2: M.left + f.iw, y1: y, y2: y, class: 'viz-grid' }, g);
      const tx = el('text', { x: M.left - 8, y: y + 4, 'text-anchor': 'end', class: 'viz-tick' }, g);
      tx.textContent = fmt(t);
    }
  }
  function xAxisLabels(g, f, ticks, sx, fmt) {
    el('line', { x1: M.left, x2: M.left + f.iw, y1: M.top + f.ih, y2: M.top + f.ih, class: 'viz-axis' }, g);
    for (const t of ticks) {
      const tx = el('text', { x: sx(t), y: M.top + f.ih + 18, 'text-anchor': 'middle', class: 'viz-tick' }, g);
      tx.textContent = fmt(t);
    }
  }

  /**
   * Time-series chart. series: [{name, color, points:[{x (unix s), y, label}], step, line, markers}]
   * opts: {height, yFormat, invert (smaller = higher on screen), yLabel}
   */
  function timeChart(container, series, opts = {}) {
    const f = frame(container, opts.height || 260);
    const all = series.flatMap(s => s.points);
    if (!all.length) return;
    const now = opts.extendTo || null;
    let xmin = Math.min(...all.map(p => p.x)), xmax = Math.max(...all.map(p => p.x), now || -Infinity);
    const pad = (xmax - xmin) * 0.04 || 1800;
    xmin -= pad; xmax += pad;
    const xt = timeTicks(xmin, xmax, Math.max(4, Math.floor(f.iw / 90)));
    let ymin = Math.min(...all.map(p => p.y)), ymax = Math.max(...all.map(p => p.y));
    const ypad = (ymax - ymin) * 0.08 || Math.max(1, Math.abs(ymax) * 0.02);
    const yt = niceTicks(ymin - ypad, ymax + ypad, Math.max(2, Math.floor(f.ih / 45)));
    if (opts.floor != null && yt.lo < opts.floor) { yt.lo = opts.floor; yt.ticks = yt.ticks.filter(t => t >= opts.floor); }
    const sx = x => M.left + (x - xmin) / (xmax - xmin) * f.iw;
    const sy = opts.invert
      ? y => M.top + (y - yt.lo) / (yt.hi - yt.lo) * f.ih
      : y => M.top + f.ih - (y - yt.lo) / (yt.hi - yt.lo) * f.ih;
    const g = el('g', {}, f.svg);
    yAxis(g, f, yt.ticks, sy, opts.yFormat || String);
    xAxisLabels(g, f, xt.ticks, sx, xt.fmt);

    for (const s of series) {
      const pts = s.points.slice().sort((a, b) => a.x - b.x);
      if (s.line !== false && pts.length > 1) {
        let d = `M${sx(pts[0].x)},${sy(pts[0].y)}`;
        for (let i = 1; i < pts.length; i++) {
          d += s.step ? `H${sx(pts[i].x)}V${sy(pts[i].y)}` : `L${sx(pts[i].x)},${sy(pts[i].y)}`;
        }
        if (s.step && now) d += `H${sx(now)}`;
        el('path', { d, fill: 'none', stroke: s.color, 'stroke-width': 2, 'stroke-linejoin': 'round', 'stroke-linecap': 'round' }, g);
      }
      if (s.markers !== false) {
        for (const p of pts) {
          if (s.shape === 'up') {
            const X = sx(p.x), Y = sy(p.y);
            el('path', { d: `M${X},${Y - 6}L${X + 6},${Y + 4.5}L${X - 6},${Y + 4.5}Z`, fill: s.color, class: 'viz-dot' }, g);
          } else {
            el('circle', { cx: sx(p.x), cy: sy(p.y), r: s.r || 4, fill: s.color, class: 'viz-dot' }, g);
          }
        }
      }
    }
    // Direct label on the last point of each series (selective, not every point)
    if (opts.endLabels) {
      for (const s of series) {
        if (!s.points.length) continue;
        const last = s.points.reduce((a, b) => (b.x > a.x ? b : a));
        const t = el('text', { x: Math.min(sx(last.x) + 8, f.W - 4), y: sy(last.y) - 8, class: 'viz-label', 'text-anchor': sx(last.x) > f.W - 80 ? 'end' : 'start' }, g);
        t.textContent = opts.endLabels(s, last);
      }
    }

    // Crosshair snapping to the nearest point in x; readout lists every series.
    const xs = [...new Set(all.map(p => p.x))].sort((a, b) => a - b);
    const cross = el('line', { y1: M.top, y2: M.top + f.ih, class: 'viz-cross', visibility: 'hidden' }, g);
    const hit = el('rect', { x: M.left, y: M.top, width: f.iw, height: f.ih, fill: 'transparent' }, f.svg);
    hit.addEventListener('pointermove', ev => {
      const r = f.svg.getBoundingClientRect();
      const px = ev.clientX - r.left;
      let best = xs[0];
      for (const x of xs) if (Math.abs(sx(x) - px) < Math.abs(sx(best) - px)) best = x;
      cross.setAttribute('x1', sx(best)); cross.setAttribute('x2', sx(best));
      cross.setAttribute('visibility', 'visible');
      const lines = [{ value: TMSData.fmtDate(best, true) }];
      for (const s of series) {
        // value of the series at that x (step: last value at or before x)
        const pts = s.points.filter(p => (s.step ? p.x <= best : p.x === best));
        if (!pts.length) continue;
        const p = s.step ? pts.reduce((a, b) => (b.x > a.x ? b : a)) : pts[0];
        lines.push({ color: s.color, value: (opts.yFormat || String)(p.y), label: p.label || s.name });
      }
      showTip(ev.clientX, ev.clientY, lines);
    });
    hit.addEventListener('pointerleave', () => { cross.setAttribute('visibility', 'hidden'); hideTip(); });
  }

  /** Column chart. bars: [{x (label), y}], opts: {height, xTitle, color, valueLabel} */
  function columnChart(container, bars, opts = {}) {
    const f = frame(container, opts.height || 220);
    if (!bars.length) return;
    const yt = niceTicks(0, Math.max(...bars.map(b => b.y)), Math.max(2, Math.min(5, Math.floor(f.ih / 40))));
    const ticks = yt.ticks.filter(t => Number.isInteger(t));
    const sy = y => M.top + f.ih - y / yt.hi * f.ih;
    const g = el('g', {}, f.svg);
    yAxis(g, f, ticks, sy, v => v.toLocaleString());
    const band = f.iw / bars.length;
    const bw = Math.min(24, band * 0.6);
    el('line', { x1: M.left, x2: M.left + f.iw, y1: M.top + f.ih, y2: M.top + f.ih, class: 'viz-axis' }, g);
    bars.forEach((b, i) => {
      const cx = M.left + band * (i + 0.5);
      const y0 = M.top + f.ih, y1 = sy(b.y), h = y0 - y1;
      const r = Math.min(4, h, bw / 2);
      // 4px rounded data end, square at the baseline
      const d = h <= 0 ? '' : `M${cx - bw / 2},${y0}V${y1 + r}Q${cx - bw / 2},${y1} ${cx - bw / 2 + r},${y1}H${cx + bw / 2 - r}Q${cx + bw / 2},${y1} ${cx + bw / 2},${y1 + r}V${y0}Z`;
      const bar = el('path', { d, fill: opts.color || 'var(--series-1)', class: 'viz-bar' }, g);
      const lab = el('text', { x: cx, y: y0 + 18, 'text-anchor': 'middle', class: 'viz-tick' }, g);
      lab.textContent = b.x;
      if (h > 0) {
        const v = el('text', { x: cx, y: y1 - 6, 'text-anchor': 'middle', class: 'viz-label' }, g);
        v.textContent = b.y.toLocaleString();
      }
      const hit = el('rect', { x: cx - band / 2, y: M.top, width: band, height: f.ih, fill: 'transparent', tabindex: 0 }, g);
      const show = ev => {
        bar.classList.add('is-hover');
        const r = hit.getBoundingClientRect();
        showTip(ev.clientX ?? r.left + r.width / 2, ev.clientY ?? r.top, [{ value: b.y.toLocaleString(), label: `${opts.xTitle || ''} ${b.x}`.trim() }]);
      };
      hit.addEventListener('pointermove', show);
      hit.addEventListener('focus', show);
      const hide = () => { bar.classList.remove('is-hover'); hideTip(); };
      hit.addEventListener('pointerleave', hide);
      hit.addEventListener('blur', hide);
    });
    if (opts.xTitle) {
      const t = el('text', { x: M.left + f.iw, y: f.H - 2, 'text-anchor': 'end', class: 'viz-tick' }, g);
      t.textContent = opts.xTitle;
    }
  }

  /**
   * Top-down map (x/z), equal scale on both axes, z growing downwards. Fills the container's width; the
   * height follows the data's aspect ratio (clamped).
   * series: dots [{name, color, shape, points:[{x, y, info}]}]
   * opts: {path: [[{x, z}]] (driven line segments), marks: [{cp, x, z, finish}], minHeight, maxHeight}
   */
  const MM = { top: 12, right: 12, bottom: 26, left: 12 };
  function mapScatter(container, series, opts = {}) {
    const path = opts.path || [], marks = opts.marks || [];
    let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity;
    const grow = (x, y) => { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y; };
    for (const s of series) for (const p of s.points) grow(p.x, p.y);
    for (const seg of path) for (const p of seg) grow(p.x, p.z);
    for (const m of marks) grow(m.x, m.z);
    if (x0 > x1) { container.replaceChildren(); return; }
    const wx = Math.max(x1 - x0, 64) * 1.08, wy = Math.max(y1 - y0, 64) * 1.08;
    const W = Math.max(280, Math.floor(container.clientWidth || 600));
    const iw = W - MM.left - MM.right;
    const H = Math.round(Math.min(opts.maxHeight || 640, Math.max(opts.minHeight || 300, iw * wy / wx + MM.top + MM.bottom)));
    const f = frame(container, H);
    f.svg.classList.add('viz-map');
    const ih = H - MM.top - MM.bottom;
    const scale = Math.min(iw / wx, ih / wy);
    const cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
    const ox = MM.left + iw / 2, oy = MM.top + ih / 2;
    const sx = x => ox + (x - cx) * scale;
    const sy = y => oy + (y - cy) * scale;   // z grows downwards, like a top-down view
    const g = el('g', {}, f.svg);
    // grid in metres, 32 m = one Trackmania block
    const block = 32 * Math.max(1, Math.round(Math.max(wx, wy) / 32 / 8));
    for (let gx = Math.ceil((cx - iw / 2 / scale) / block) * block; sx(gx) <= MM.left + iw; gx += block) {
      if (sx(gx) >= MM.left) el('line', { x1: sx(gx), x2: sx(gx), y1: MM.top, y2: MM.top + ih, class: 'viz-grid' }, g);
    }
    for (let gy = Math.ceil((cy - ih / 2 / scale) / block) * block; sy(gy) <= MM.top + ih; gy += block) {
      if (sy(gy) >= MM.top) el('line', { x1: MM.left, x2: MM.left + iw, y1: sy(gy), y2: sy(gy), class: 'viz-grid' }, g);
    }
    const note = el('text', { x: MM.left + iw, y: H - 8, 'text-anchor': 'end', class: 'viz-tick' }, g);
    note.textContent = `${block} m`;

    const hover = [];   // {X, Y, m, color, value, label}
    // driven line, one polyline per segment (never drawn across a respawn)
    for (const seg of path) {
      let d = '';
      for (let i = 0; i < seg.length; i++) d += `${i ? 'L' : 'M'}${sx(seg[i].x).toFixed(1)},${sy(seg[i].z).toFixed(1)}`;
      el('path', { d, class: 'viz-path' }, g);
    }
    // CP marks with their number
    for (const mk of marks) {
      const X = sx(mk.x), Y = sy(mk.z);
      const m = el('rect', { x: X - 4, y: Y - 4, width: 8, height: 8, class: 'viz-mark' }, g);
      const t = el('text', { x: X + 7, y: Y - 6, class: 'viz-mark-label' }, g);
      t.textContent = mk.finish ? 'Finish' : String(mk.cp);
      hover.push({ X, Y, m, value: mk.finish ? 'Finish' : `CP ${mk.cp}` });
    }
    if (path.length && path[0].length) {
      const X = sx(path[0][0].x), Y = sy(path[0][0].z);
      const m = el('path', { d: `M${X},${Y - 7}L${X + 6},${Y + 4}L${X - 6},${Y + 4}Z`, class: 'viz-start' }, g);
      hover.push({ X, Y, m, value: 'Start' });
    }
    for (const s of series) {
      for (const p of s.points) {
        const X = sx(p.x), Y = sy(p.y);
        const m = s.shape === 'diamond'
          ? el('path', { d: `M${X},${Y - 6}L${X + 6},${Y}L${X},${Y + 6}L${X - 6},${Y}Z`, fill: s.color, class: 'viz-dot' }, g)
          : el('circle', { cx: X, cy: Y, r: 5, fill: s.color, class: 'viz-dot' }, g);
        hover.push({ X, Y, m, color: s.color, value: p.info, label: s.name });
      }
    }
    // nearest-point hover layer (dots last, so they win ties over the marks beneath them)
    const hit = el('rect', { x: MM.left, y: MM.top, width: iw, height: ih, fill: 'transparent' }, f.svg);
    let cur = null;
    hit.addEventListener('pointermove', ev => {
      const r = f.svg.getBoundingClientRect();
      const px = ev.clientX - r.left, py = ev.clientY - r.top;
      let best = null, bd = 24 * 24;
      for (const d of hover) { const dd = (d.X - px) ** 2 + (d.Y - py) ** 2; if (dd <= bd) { bd = dd; best = d; } }
      if (cur && cur !== best) cur.m.classList.remove('is-hover');
      cur = best;
      if (!best) { hideTip(); return; }
      best.m.classList.add('is-hover');
      showTip(ev.clientX, ev.clientY, [{ color: best.color, value: best.value, label: best.label }]);
    });
    hit.addEventListener('pointerleave', () => { if (cur) cur.m.classList.remove('is-hover'); cur = null; hideTip(); });
  }

  return { timeChart, columnChart, mapScatter, hideTip };
})();
