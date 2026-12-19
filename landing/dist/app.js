(() => {
  'use strict';
  const qs = (selector) => document.querySelector(selector);
  const scene = qs('.instrument');
  const controls = qs('.instrument-controls');
  const stage = qs('.stage');
  const dial = qs('#clock');
  const phaseLabel = qs('#phase');
  const toggle = qs('#toggle');
  const toggleLabel = qs('#toggle-label');
  const toggleGlyph = qs('#toggle-glyph');
  const reset = qs('#reset');
  const presets = [...document.querySelectorAll('.presets button')];
  let work = 25 * 60, rest = 5 * 60, left = work, length = work;
  let phase = 'work', state = 'ready', deadline = 0, tick = 0;
  let priorSeconds = -1;
  const captions = {
    work: { ready: 'Фокус · готово к старту', running: 'Фокус · идёт', paused: 'Фокус · на паузе' },
    rest: { ready: 'Фокус завершён · время отдыха', running: 'Перерыв · идёт', paused: 'Перерыв · на паузе' },
    done: { ready: 'Перерыв завершён · новый фокус' }
  };
  const labels = { ready: 'Начать', running: 'Пауза', paused: 'Продолжить' };
  const play = 'M9 5l11 7-11 7z', pause = 'M8 5v14m8-14v14';
  function paintTime() {
    const s = Math.max(0, Math.ceil(left));
    if (s === priorSeconds) return;
    priorSeconds = s;
    modelTime();
    dial.textContent = String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
  }
  function paintControls() {
    const caption = captions[phase][state];
    if (phaseLabel.textContent !== caption) phaseLabel.textContent = caption;
    toggleLabel.textContent = phase === 'rest' && state === 'ready' ? 'Перерыв' : labels[state];
    toggleGlyph.setAttribute('d', state === 'running' ? pause : play);
    scene.toggleAttribute('data-running', state === 'running');
    stage.dataset.phase = phase;
    stage.dataset.state = state;
    modelTime();
    requestDraw();
  }
  function refreshClock() {
    if (state !== 'running') return;
    left = Math.max(0, (deadline - Date.now()) / 1000);
    if (left <= 0) {
      clearInterval(tick);
      tick = 0;
      phase = phase === 'work' ? 'rest' : 'done';
      left = length = phase === 'rest' ? rest : work;
      state = 'ready';
      paintControls();
    }
    paintTime();
  }
  function resetClock() {
    clearInterval(tick);
    tick = 0;
    phase = 'work';
    state = 'ready';
    left = length = work;
    paintTime();
    paintControls();
    requestDraw();
  }
  toggle.addEventListener('click', () => {
    refreshClock();
    if (state === 'running') {
      clearInterval(tick);
      tick = 0;
      state = 'paused';
    } else {
      if (phase === 'done') phase = 'work';
      deadline = Date.now() + left * 1000;
      state = 'running';
      tick = window.setInterval(refreshClock, 180);
    }
    paintControls();
    requestDraw();
  });
  reset.addEventListener('click', resetClock);
  for (const button of presets) {
    button.addEventListener('click', () => {
      if (button.getAttribute('aria-pressed') === 'true') return;
      for (const candidate of presets) candidate.setAttribute('aria-pressed', String(candidate === button));
      work = Number(button.dataset.work) * 60;
      rest = Number(button.dataset.rest) * 60;
      resetClock();
    });
  }
  controls.hidden = false;
  document.addEventListener('visibilitychange', () => { if (!document.hidden) refreshClock(); });
  const install = qs('#install');
  function openInstall() { if (location.hash === '#install') install.open = true; }
  addEventListener('hashchange', openInstall);
  openInstall();

  // A solid timer model: x/y/z vertices, perspective, shaded bevels and a time arc.
  // Rendering is isolated from wall-clock logic; it is idle offscreen and in reduced motion.
  const canvas = qs('#timer-model');
  let context;
  try { context = canvas.getContext('2d'); } catch { /* The SVG remains visible. */ }
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const view = qs('#model-view');
  const progress = qs('#stage-progress');
  const TAU = Math.PI * 2;
  const angles = Array.from({ length: 65 }, (_, i) => TAU * i / 64);
  const cosines = angles.map(Math.cos), sines = angles.map(Math.sin);
  let frame = 0, last = 0, visible = true, width = 0, height = 0;
  let elapsed = 0, currentX = .58, currentY = -.58, targetX = 0, targetY = 0, alternate = false, spread = 0;
  function fit() {
    if (!context || reduce.matches) return;
    const rect = canvas.getBoundingClientRect();
    width = Math.max(1, Math.round(rect.width));
    height = Math.max(1, Math.round(rect.height));
    const dpr = Math.min(window.devicePixelRatio || 1, 1.75);
    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
    context.setTransform(dpr, 0, 0, dpr, 0, 0);
    requestDraw();
  }
  function modelTime() {
    const value = Math.max(0, Math.min(1, 1 - left / length));
    progress.style.setProperty('--elapsed', `${value * 100}%`);
    return value;
  }
  function paintModel() {
    if (!width || !height || !context || reduce.matches) return;
    const live = state === 'running';
    const resting = phase === 'rest';
    const remaining = modelTime();
    const cx = width * .49, cy = height * .47;
    const size = Math.min(width * .405, height * .35) * (1 - spread * .12);
    const offsetRear = spread * -.36, offsetFace = spread * .59;
    const sx = Math.sin(currentX), cxr = Math.cos(currentX), sy = Math.sin(currentY), cyr = Math.cos(currentY);
    const project = (x, y, z) => {
      const px = x * cyr + z * sy;
      const pz = z * cyr - x * sy;
      const py = y * cxr - pz * sx;
      const dz = y * sx + pz * cxr;
      const perspective = 4.65 / (4.65 - dz);
      return [cx + px * size * perspective, cy + py * size * perspective, dz];
    };
    const ring = (radius, z) => cosines.map((x, i) => project(x * radius, sines[i] * radius, z));
    function shape(points, fill, stroke, lineWidth = 1) {
      context.beginPath();
      for (let i = 0; i < points.length; i++) {
        const [x, y] = points[i];
        if (i) context.lineTo(x, y); else context.moveTo(x, y);
      }
      context.closePath();
      if (fill) { context.fillStyle = fill; context.fill(); }
      if (stroke) { context.lineWidth = lineWidth; context.strokeStyle = stroke; context.stroke(); }
    }
    const ink = (t) => 'rgb(' + t + ',' + (t + 3) + ',' + (t + 5) + ')';
    function band(outer, inner, base, span) {
      const facets = [];
      for (let i = 0; i < angles.length - 1; i++) {
        const points = [outer[i], outer[i + 1], inner[i + 1], inner[i]];
        const depth = points.reduce((v, p) => v + p[2], 0);
        const angle = angles[i] + currentY * .22;
        const light = (Math.cos(angle + 1.95) + 1) / 2;
        facets.push({depth,points,color:ink(Math.round(base + light * span))});
      }
      facets.sort((a,b) => a.depth - b.depth).forEach(({points,color}) => shape(points,color,color,.50));
    }
    const gradient = (x0, y0, x1, y1, stops) => {
      const g = context.createLinearGradient(x0, y0, x1, y1);
      stops.forEach(([at, color]) => g.addColorStop(at, color));
      return g;
    };
    context.clearRect(0,0,width,height);
    context.save();
    context.translate(cx + size * .15, cy + size * .87);
    context.scale(1,.27);
    const shadow = context.createRadialGradient(0,0,4,0,0,size*1.36);
    shadow.addColorStop(0,'#000c'); shadow.addColorStop(.54,'#0009'); shadow.addColorStop(1,'#0000');
    context.fillStyle=shadow; context.fillRect(-size * 1.5,-size * 1.5,size * 3,size * 3);
    context.restore();
    // Stepped rear case, narrow gasket, broad metal wall, bevel and circular face.
    const bottom = ring(.88,-.43+offsetRear), heel = ring(.97,-.36+offsetRear), base = ring(1,-.28+offsetRear);
    const seam = ring(1,-.13+offsetRear), wall = ring(1,-.09), lip = ring(1,.16), rim = ring(.936,.245);
    shape(bottom, '#293236');
    band(bottom, heel, 43, 48); band(heel,base,40,52); band(base,seam,57,79);
    if (spread > .08) {
      shape(seam,'#647370','#82928c',.65);
      shape(ring(.85,-.125+offsetRear),'#283535','#445151',.8);
      shape(ring(.58,-.12+offsetRear),'#657473','#9daba6',.8);
      shape(ring(.45,-.115+offsetRear),'#394645','#778581',.8);
    } else band(seam,wall,19,23);
    band(wall,lip,65,112); band(lip,rim,76,108);
    shape(rim,gradient(cx-size,cy-size,cx+size*.7,cy+size,[[0,'#d7dcdb'],[.39,'#9aa5a5'],[.73,'#697474'],[1,'#a5afae']]),'#d5d9d7',.65);
    if (spread > .08) {
      shape(ring(.827,.25),'#2d3d3c','#364847',.8);
      band(ring(.795,.255+offsetFace),ring(.83,.26+offsetFace),64,75);
    }
    const chamfer = ring(.83,.254+offsetFace);
    shape(chamfer,gradient(cx-size*.65,cy-size*.6,cx+size*.7,cy+size*.64,[[0,'#121b1c'],[1,'#5d686a']]),'#182123',1.25);
    shape(ring(.795,.265+offsetFace),gradient(cx-size*.56,cy-size*.68,cx+size*.36,cy+size*.61,[[0,'#293635'],[.62,'#121a19'],[1,'#0e1615']]),'#101717',1);
    function line(a,b,color,w) {
      context.beginPath(); context.moveTo(a[0],a[1]); context.lineTo(b[0],b[1]);
      context.strokeStyle=color; context.lineWidth=w; context.lineCap='round'; context.stroke();
    }
    const point = (r,a,z=.275) => project(Math.cos(a)*r, Math.sin(a)*r,z+offsetFace);
    const accents = resting ? ['#d3b07b','#b98c57'] : ['#aee4ca','#83b6a8'];
    const accent = accents[live ? 0 : 1];
    // Outer division marks are instrument hardware; the inset arc shows actual elapsed fraction.
    for(let i=0;i<60;i++){
      const a=TAU*i/60-Math.PI/2, major=i%5===0;
      line(point(major?.64:.679,a),point(.724,a),major?'#dce4de':'#7b918b',major?1.35:.65);
    }
    function arc(radius, fraction, color, weight) {
      if(fraction<=0) return;
      const count=Math.max(2,Math.ceil(72*fraction));
      context.beginPath();
      for(let i=0;i<=count;i++){
        const [x,y]=point(radius,TAU*fraction*i/count-Math.PI/2);
        if(i)context.lineTo(x,y);else context.moveTo(x,y);
      }
      context.strokeStyle=color;context.lineWidth=weight;context.lineCap='round';context.stroke();
    }
    arc(.566,1,'#40534d',2.2);
    arc(.566,remaining,accent,2.25);
    const angle = TAU*remaining-Math.PI/2;
    const [dotX,dotY]=point(.566,angle);
    context.beginPath();context.arc(dotX,dotY,Math.max(1.7,size*.021),0,TAU);
    context.fillStyle=accent;context.fill();
    // The machined inset carries the brand letter instead of arbitrary faux controls.
    shape(ring(.30,.275+offsetFace),gradient(cx-size*.26,cy-size*.24,cx+size*.24,cy+size*.26,[[0,'#303a39'],[1,'#222b2b']]),'#56615b',.65);
    const logo = [[-.11,-.15],[.16,-.15],[.16,-.100],[-.045,-.100],[-.045,-.023],[.108,-.023],[.108,.027],[-.045,.027],[-.045,.15],[-.11,.15]];
    shape(logo.map(([x,y])=>project(x,y,.289+offsetFace)), '#c4cdc5');
    stage.setAttribute('data-model-ready','');
  }
  function requestDraw() {
    if (!context || frame || !visible || document.hidden || reduce.matches) return;
    frame = requestAnimationFrame(draw);
  }
  function draw(now) {
    frame = 0;
    if (!visible || document.hidden || reduce.matches) return;
    if (last && now - last < 27) { requestDraw(); return; }
    const dt = last ? Math.min(60, now-last) : 32;
    last = now;
    if (state === 'running') elapsed += dt;
    const speed = state === 'running' ? (phase === 'rest' ? .00048 : .00083) : 0;
    const float = speed ? Math.sin(elapsed*speed)*.073 : 0;
    const x = (alternate ? .31 : .58) + targetX + float;
    const y = (alternate ? .62 : -.58) + targetY + float * .65;
    currentX += (x - currentX) * .17;
    currentY += (y - currentY) * .17;
    const desiredSpread = Number(alternate);
    spread += (desiredSpread-spread)*.16;
    paintModel();
    if (state === 'running' || Math.abs(x-currentX) > .003 || Math.abs(y-currentY) > .003 || Math.abs(desiredSpread-spread) > .003) requestDraw();
  }
  view.hidden = !context || reduce.matches;
  view.addEventListener('click', () => {
    alternate = !alternate;
    view.setAttribute('aria-pressed',String(alternate));
    view.title = alternate ? 'Собрать 3D-модель' : 'Разобрать 3D-модель';
    requestDraw();
  });
  const pointer = qs('.model-scene');
  pointer.addEventListener('pointermove', (event) => {
    if (event.pointerType !== 'mouse') return;
    const rect = pointer.getBoundingClientRect();
    targetY = (.5 - (event.clientX - rect.left) / rect.width) * .47;
    targetX = (.5 - (event.clientY - rect.top) / rect.height) * .22;
    requestDraw();
  }, { passive: true });
  pointer.addEventListener('pointerleave', () => { targetX = targetY = 0; requestDraw(); }, { passive: true });
  if ('ResizeObserver' in window) new ResizeObserver(fit).observe(canvas);
  else addEventListener('resize', fit, { passive:true });
  if ('IntersectionObserver' in window) new IntersectionObserver(([entry]) => {
    visible=entry.isIntersecting;
    if (visible) { last=0; requestDraw(); }
    else if(frame) { cancelAnimationFrame(frame); frame=0; }
  }).observe(stage);
  function paintMotionMode() {
    view.hidden = !context || reduce.matches;
    if (reduce.matches) {
      if(frame) cancelAnimationFrame(frame);
      frame=0;
      delete stage.dataset.modelReady;
    } else { last=0; fit(); }
  }
  document.addEventListener('visibilitychange', () => { if (!document.hidden) { last=0; requestDraw(); } });
  if (reduce.addEventListener) reduce.addEventListener('change',paintMotionMode);
  else if (reduce.addListener) reduce.addListener(paintMotionMode);
  fit();


})();
