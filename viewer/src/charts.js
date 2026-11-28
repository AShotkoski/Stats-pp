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

  // integer axis (run # / finish #)
  function intTicks(min, max, target = 5) {
    const step = Math.max(1, Math.ceil(niceStep(max - min, target)));
    const ticks = [];
    for (let v = Math.ceil(min / step) * step; v <= max; v += step) ticks.push(v);
    return { lo: min, hi: max, ticks, fmt: v => String(v) };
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
    let xmin = Math.min(...all.map(p => p.x)), xmax = Math.max(...all.map(p => p.x), now ?? -Infinity);
    // opts.xNumeric: run # / finish # on x (integer ticks), else unix seconds
    const num = !!opts.xNumeric;
    const pad = num ? Math.max(0.5, (xmax - xmin) * 0.04) : (xmax - xmin) * 0.04 || 1800;
    xmin -= pad; xmax += pad;
    const xt = num ? intTicks(xmin, xmax, Math.max(4, Math.floor(f.iw / 70))) : timeTicks(xmin, xmax, Math.max(4, Math.floor(f.iw / 90)));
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
      const lines = [{ value: num ? (opts.xTitle || String)(best) : TMSData.fmtDate(best, true) }];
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
   * Map positions in 3D, orthographic: with d = point - centre of the 3D bounds, yaw psi about the vertical
   * axis and pitch theta, x1 = dx cos psi - dz sin psi, z1 = dx sin psi + dz cos psi; screen x = x1,
   * screen y (down) = z1 sin theta - dy cos theta. psi = 0, theta = 90 is the top view (z down).
   * Fills the container's width; the height follows the top-view aspect ratio (clamped) and stays fixed
   * while rotating. Every layout fits and centres the projected bounds (dots, marks, line, grid), so the
   * scale changes with the view. Pointer drag rotates.
   * series: dots [{name, color, shape, points:[{x, y (altitude), z, info}]}]
   * opts: {path: [[{x, y, z}]] (driven line segments), marks: [{cp, x, y, z, finish}], view: {yaw, pitch}
   *        (degrees, updated while dragging), minHeight, maxHeight}
   */
  const MM = { top: 12, right: 12, bottom: 26, left: 12 };
  const DRAG_DEG_PER_PX = 0.5;
  function mapScatter(container, series, opts = {}) {
    const path = opts.path || [], marks = opts.marks || [];
    const view = opts.view || { yaw: 0, pitch: 90 };
    let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity, z0 = Infinity, z1 = -Infinity;
    const grow = p => {
      if (p.x < x0) x0 = p.x; if (p.x > x1) x1 = p.x; if (p.z < z0) z0 = p.z; if (p.z > z1) z1 = p.z;
      if (p.y != null) { if (p.y < y0) y0 = p.y; if (p.y > y1) y1 = p.y; }
    };
    for (const s of series) for (const p of s.points) grow(p);
    for (const seg of path) for (const p of seg) grow(p);
    for (const m of marks) grow(m);
    if (x0 > x1) { container.replaceChildren(); return; }
    if (y0 > y1) { y0 = 0; y1 = 0; }
    const alt = p => (p.y != null ? p.y : y0);   // missing altitude: on the ground

    // ground grid at the lowest altitude, on multiples of 32 m (step 32 k, at most ~12 lines per direction)
    const step = 32 * Math.max(1, Math.ceil(Math.max(x1 - x0, z1 - z0) / (32 * 9)));
    const gx0 = Math.floor(x0 / step) * step, gz0 = Math.floor(z0 / step) * step;
    const gx1 = Math.max(gx0 + step, Math.ceil(x1 / step) * step), gz1 = Math.max(gz0 + step, Math.ceil(z1 / step) * step);
    const c = { x: (gx0 + gx1) / 2, y: (y0 + y1) / 2, z: (gz0 + gz1) / 2 };
    const wx = gx1 - gx0, wz = gz1 - gz0;

    const W = Math.max(280, Math.floor(container.clientWidth || 600));
    const iw = W - MM.left - MM.right;
    const H = Math.round(Math.min(opts.maxHeight || 640, Math.max(opts.minHeight || 300, iw * wz / wx + MM.top + MM.bottom)));
    const f = frame(container, H);
    f.svg.classList.add('viz-map');
    const ih = H - MM.top - MM.bottom;
    const ox = MM.left + iw / 2, oy = MM.top + ih / 2;
    const g = el('g', {}, f.svg);
    const note = el('text', { x: MM.left + iw, y: H - 8, 'text-anchor': 'end', class: 'viz-tick' }, g);
    note.textContent = `${step} m`;

    // projection for the current view
    let ca = 1, sa = 0, cb = 0, sb = 1;
    const setView = () => {
      const a = view.yaw * Math.PI / 180, b = view.pitch * Math.PI / 180;
      ca = Math.cos(a); sa = Math.sin(a);
      cb = view.pitch >= 90 ? 0 : Math.cos(b); sb = view.pitch >= 90 ? 1 : Math.sin(b);
    };
    // projected (metres, unscaled): [screen x, screen y down]
    const proj = p => {
      const dx = p[0] - c.x, dy = p[1] - c.y, dz = p[2] - c.z;
      return [dx * ca - dz * sa, (dx * sa + dz * ca) * sb - dy * cb];
    };

    // elements are created once; layout() moves them for the current view
    const gridX = [], gridZ = [];   // one boustrophedon polyline per direction
    for (let i = 0, x = gx0; x <= gx1 + 1e-6; i++, x += step) gridX.push([x, y0, i % 2 ? gz1 : gz0], [x, y0, i % 2 ? gz0 : gz1]);
    for (let i = 0, z = gz0; z <= gz1 + 1e-6; i++, z += step) gridZ.push([i % 2 ? gx1 : gx0, y0, z], [i % 2 ? gx0 : gx1, y0, z]);
    const gridEls = [el('path', { class: 'viz-grid' }, g), el('path', { class: 'viz-grid' }, g)];
    const pathEls = path.map(seg => ({ el: el('path', { class: 'viz-path' }, g), pts: seg.map(p => [p.x, alt(p), p.z]) }));
    const hover = [];   // {w: [x, y, z], X, Y, m, place(X, Y), color, value, label}
    for (const mk of marks) {
      const m = el('rect', { width: 8, height: 8, class: 'viz-mark' }, g);
      const t = el('text', { class: 'viz-mark-label' }, g);
      t.textContent = mk.finish ? 'Finish' : String(mk.cp);
      hover.push({ w: [mk.x, alt(mk), mk.z], m, value: mk.finish ? 'Finish' : `CP ${mk.cp}`,
        place: (X, Y) => { m.setAttribute('x', X - 4); m.setAttribute('y', Y - 4); t.setAttribute('x', X + 7); t.setAttribute('y', Y - 6); } });
    }
    if (path.length && path[0].length) {
      const s0 = path[0][0];
      const m = el('path', { class: 'viz-start' }, g);
      hover.push({ w: [s0.x, alt(s0), s0.z], m, value: 'Start', place: (X, Y) => m.setAttribute('d', `M${X},${Y - 7}L${X + 6},${Y + 4}L${X - 6},${Y + 4}Z`) });
    }
    for (const s of series) {
      for (const p of s.points) {
        const diamond = s.shape === 'diamond';
        const m = diamond ? el('path', { fill: s.color, class: 'viz-dot' }, g) : el('circle', { r: 5, fill: s.color, class: 'viz-dot' }, g);
        hover.push({ w: [p.x, alt(p), p.z], m, color: s.color, value: p.info, label: s.name,
          place: diamond ? (X, Y) => m.setAttribute('d', `M${X},${Y - 6}L${X + 6},${Y}L${X},${Y + 6}L${X - 6},${Y}Z`)
            : (X, Y) => { m.setAttribute('cx', X); m.setAttribute('cy', Y); } });
      }
    }
    // project everything, then fit and centre the projected bounds (spans at least 64 m) in the inner area
    const layout = () => {
      setView();
      const gx = gridX.map(proj), gz = gridZ.map(proj);
      const lines = pathEls.map(pe => pe.pts.map(proj));
      const pts = hover.map(h => proj(h.w));
      let u0 = Infinity, u1 = -Infinity, v0 = Infinity, v1 = -Infinity;
      const fit = q => { if (q[0] < u0) u0 = q[0]; if (q[0] > u1) u1 = q[0]; if (q[1] < v0) v0 = q[1]; if (q[1] > v1) v1 = q[1]; };
      gx.forEach(fit); gz.forEach(fit); pts.forEach(fit);
      for (const l of lines) l.forEach(fit);
      const scale = Math.min(iw / Math.max(u1 - u0, 64), ih / Math.max(v1 - v0, 64)) / 1.06;
      const cu = (u0 + u1) / 2, cv = (v0 + v1) / 2;
      const S = q => [ox + (q[0] - cu) * scale, oy + (q[1] - cv) * scale];
      const poly = qs => qs.map((q, i) => { const [X, Y] = S(q); return `${i ? 'L' : 'M'}${X.toFixed(1)},${Y.toFixed(1)}`; }).join('');
      gridEls[0].setAttribute('d', poly(gx));
      gridEls[1].setAttribute('d', poly(gz));
      pathEls.forEach((pe, i) => pe.el.setAttribute('d', poly(lines[i])));
      hover.forEach((h, i) => { [h.X, h.Y] = S(pts[i]); h.place(h.X, h.Y); });
    };
    layout();

    // drag rotates (yaw from horizontal, pitch from vertical movement); otherwise nearest-point hover
    const hit = el('rect', { x: MM.left, y: MM.top, width: iw, height: ih, fill: 'transparent', class: 'viz-map-hit' }, f.svg);
    let cur = null, drag = null;
    const unhover = () => { if (cur) cur.m.classList.remove('is-hover'); cur = null; hideTip(); };
    hit.addEventListener('pointerdown', ev => {
      drag = { x: ev.clientX, y: ev.clientY, yaw: view.yaw, pitch: view.pitch };
      try { hit.setPointerCapture(ev.pointerId); } catch (_) { /* pointer already gone */ }
      hit.classList.add('is-drag');
      unhover();
    });
    const endDrag = ev => {
      if (!drag) return;
      drag = null;
      hit.classList.remove('is-drag');
      if (hit.hasPointerCapture(ev.pointerId)) hit.releasePointerCapture(ev.pointerId);
    };
    hit.addEventListener('pointerup', endDrag);
    hit.addEventListener('pointercancel', endDrag);
    hit.addEventListener('pointermove', ev => {
      if (drag) {
        // grab: the near side (lower half) follows the cursor. d(screen x)/d(yaw) = -dz there, so yaw falls
        // when dragging right; dragging up (dy < 0) lowers the pitch toward the horizon (same as the plugin)
        view.yaw = drag.yaw - (ev.clientX - drag.x) * DRAG_DEG_PER_PX;
        view.pitch = Math.min(90, Math.max(0, drag.pitch + (ev.clientY - drag.y) * DRAG_DEG_PER_PX));
        layout();
        return;
      }
      const rc = f.svg.getBoundingClientRect();
      const px = ev.clientX - rc.left, py = ev.clientY - rc.top;
      let best = null, bd = 24 * 24;
      for (const d of hover) { const dd = (d.X - px) ** 2 + (d.Y - py) ** 2; if (dd <= bd) { bd = dd; best = d; } }
      if (cur && cur !== best) cur.m.classList.remove('is-hover');
      cur = best;
      if (!best) { hideTip(); return; }
      best.m.classList.add('is-hover');
      showTip(ev.clientX, ev.clientY, [{ color: best.color, value: best.value, label: best.label }]);
    });
    hit.addEventListener('pointerleave', () => { if (!drag) unhover(); });
  }

  return { timeChart, columnChart, mapScatter, hideTip };
})();
