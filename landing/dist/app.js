(() => {
  'use strict';
  const qs = (selector) => document.querySelector(selector);
  const scene = qs('.native-focus');
  const controls = scene.querySelector('.native-transport');
  const stage = scene.querySelector('.native-focus-stage');
  const view = scene.querySelector('.native-dial');
  const canvas = scene.querySelector('.native-wave');
  const digits = scene.querySelector('#clock');
  const phaseLabel = scene.querySelector('#phase');
  const subject = scene.querySelector('#timer-subject');
  const toggle = scene.querySelector('#toggle');
  const toggleLabel = scene.querySelector('#toggle-label');
  const toggleGlyph = scene.querySelector('#toggle-glyph');
  const finish = scene.querySelector('#reset');
  const parameters = scene.querySelector('.native-parameters');
  const parameterToggle = parameters.querySelector('summary');
  const phaseSelect = scene.querySelector('#focus-phase-settings');
  const durationSelect = scene.querySelector('#focus-duration-settings');
  const returnToFocus = scene.querySelector('.native-back');
  const phaseText = { focus: 'Фокус', shortBreak: 'Короткий отдых', longBreak: 'Длинный отдых' };
  const presets = [[25,5],[50,10],[90,10]];
  const play = 'M8 4.5a1 1 0 0 1 1.53-.84l11 7a1 1 0 0 1 0 1.68l-11 7A1 1 0 0 1 8 18.5z';
  const pause = 'M6 4h3.5a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1zm8.5 0H18a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-3.5a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z';
  const motionQuery = '(prefers-reduced-motion: reduce)';
  const preference = matchMedia(motionQuery);
  const reduced = () => matchMedia(motionQuery).matches;
  const now = () => performance.now();
  let selected = 0, phase = 'focus', state = 'ready';
  let duration = 1500, left = duration, deadline = 0, tick = 0, priorSeconds = -1;
  let context;
  try { context = canvas.getContext('2d'); } catch { /* The same static contour is already visible. */ }
  let visible = false, size = 0, ratio = 1, frame = 0, lastFrame = 0, waveTime = 0;

  // Exact native FocusWave coefficients (TimerViews.swift); precompute time-independent parts.
  const steps = 180, layers = 24, tau = Math.PI * 2, totalCycle = 8;
  const angles = Array.from({length: steps}, (_, i) => i * Math.PI / 90);
  const x = angles.map(Math.cos), y = angles.map(Math.sin);
  const mesh = Array.from({length: layers}, (_, layer) => {
    const t = layer / (layers - 1);
    return {
      r: 143 + 12 * (t - .5),
      alpha: .13 + .22 * t,
      aSin: angles.map(a => Math.sin(3 * a + 3.8 * t)),
      aCos: angles.map(a => Math.cos(3 * a + 3.8 * t)),
      bSin: angles.map(a => Math.sin(5 * a + 2 * t)),
      bCos: angles.map(a => Math.cos(5 * a + 2 * t))
    };
  });
  const fraction = () => Math.min(1, Math.max(0, left / duration));
  function paintNativeWave() {
    if (!context || !visible || document.hidden || !size) return;
    const c = context, center = size / 2, scale = size / 326;
    const theta = waveTime * tau / totalCycle, sin = Math.sin(theta), cos = Math.cos(theta), remaining = fraction();
    c.clearRect(0,0,size,size);
    function contours(multiply) {
      c.lineWidth = .8 * scale;
      for (const layer of mesh) {
        c.beginPath();
        for (let i=0; i<steps; i++) {
          const ripple = 9*(layer.aSin[i]*cos + layer.aCos[i]*sin) + 3*(layer.bCos[i]*cos + layer.bSin[i]*sin);
          const r = (layer.r + ripple) * scale, xx=center+x[i]*r, yy=center+y[i]*r;
          if(i) c.lineTo(xx,yy); else c.moveTo(xx,yy);
        }
        c.closePath();
        c.strokeStyle = 'rgba(255,255,255,'+(layer.alpha*multiply)+')';
        c.stroke();
      }
    }
    if (remaining >= .99999) {
      contours(1);
    } else {
      contours(.18);
      if (remaining > .00001) {
        // SwiftUI AngularGradient mask: remaining span clockwise from 12 o'clock.
        c.save(); c.beginPath(); c.moveTo(center, center);
        c.arc(center, center, size, -Math.PI / 2, -Math.PI / 2 + remaining * tau);
        c.closePath(); c.clip(); c.clearRect(0,0,size,size);
        contours(1); c.restore();
      }
    }
    view.setAttribute('data-rendered','');
  }
  function fit() {
    if (!context) return;
    const next = Math.max(1, Math.round(view.getBoundingClientRect().width));
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if(next===size && dpr===ratio && canvas.width===Math.round(next*dpr))return;
    size=next; ratio=dpr;
    canvas.width=canvas.height=Math.round(size*ratio);
    context.setTransform(ratio,0,0,ratio,0,0);
    paintNativeWave();
  }
  const motion = () => context && visible && !document.hidden && state!=='paused' && !reduced();
  function requestWave() {
    if (!frame && motion()) frame = requestAnimationFrame(animate);
  }
  function stopWave() {
    if (frame) cancelAnimationFrame(frame);
    frame=0; lastFrame=0;
  }
  function syncWave() {
    if (motion()) requestWave();
    else { stopWave(); paintNativeWave(); }
  }
  function animate(timestamp) {
    frame=0;
    if (!motion()) { stopWave(); paintNativeWave(); return; }
    if (!lastFrame || timestamp-lastFrame >= 1000/30-.4) {
      if(lastFrame)waveTime=(waveTime+Math.min(.100,(timestamp-lastFrame)/1000))%totalCycle;
      lastFrame=timestamp;
      paintNativeWave();
    }
    requestWave();
  }

  function paintTime() {
    const rounded = Math.max(0, Math.ceil(left));
    if (rounded === priorSeconds) return;
    priorSeconds = rounded;
    digits.textContent = String(Math.floor(rounded / 60)).padStart(2, '0') + ':' + String(rounded % 60).padStart(2, '0');
    if (!motion()) paintNativeWave();
  }
  function updateControls() {
    const active=state!=='ready';
    const caption = state==='running' ? 'Сессия идёт' : state==='paused' ? 'Сессия на паузе' : phaseText[phase];
    if (phaseLabel.textContent !== caption) phaseLabel.textContent=caption;
    subject.textContent=phase==='focus'?'Свободный фокус':phaseText[phase];
    toggleLabel.textContent=state==='running'?'Пауза':state==='paused'?'Продолжить':'Начать';
    toggleGlyph.setAttribute('d',state==='running'?pause:play);
    finish.setAttribute('aria-label',phase==='focus'?'Завершить сессию':'Закончить перерыв');
    finish.hidden=!active; parameters.hidden=active;
    returnToFocus.hidden=active||phase==='focus';
    if(active)parameters.open=false;
    stage.dataset.phase=phase;stage.dataset.state=state;
    phaseSelect.value=phase;durationSelect.value=String(selected);
    if(!motion())paintNativeWave();
    syncWave();
  }
  function phaseDuration() {
    return (phase==='focus'?presets[selected][0]:phase==='shortBreak'?presets[selected][1]:15)*60;
  }
  function resetClock() {
    clearInterval(tick); tick=0;
    state='ready'; duration=left=phaseDuration(); deadline=0;
    paintTime(); updateControls();
  }
  function refreshClock() {
    if(state!=='running')return;
    left=Math.max(0,(deadline-now())/1000);
    if(left<=0) {
      // The released app auto-advances by default: one fresh interval, not accumulated missed cycles.
      phase=phase==='focus'?'shortBreak':'focus';
      duration=left=phaseDuration();
      deadline=now()+1000*duration;
      updateControls();
    }
    paintTime();
  }
  toggle.addEventListener('click',()=>{
    if(state==='running'){
      refreshClock(); clearInterval(tick); tick=0; state='paused';
    }else{
      state='running'; deadline=now()+left*1000; tick=window.setInterval(refreshClock,125);
    }
    paintTime();updateControls();
  });
  finish.addEventListener('click',()=>{
    resetClock(); toggle.focus({preventScroll:true});
  });
  function closeParameters(restoreFocus) {
    parameters.open=false;
    if(restoreFocus) parameterToggle.focus({preventScroll:true});
  }
  qs('.native-done').addEventListener('click',()=>closeParameters(true));
  document.addEventListener('keydown',event=>{
    if(event.key==='Escape'&&parameters.open&&!event.defaultPrevented){
      event.preventDefault(); closeParameters(true);
    }
  });
  document.addEventListener('click',event=>{
    if(parameters.open&&!parameters.contains(event.target))closeParameters(false);
  });
  durationSelect.addEventListener('change',()=>{
    if(state!=='ready')return;
    selected=Number(durationSelect.value); phase='focus'; resetClock();
  });
  phaseSelect.addEventListener('change',()=>{
    if(state!=='ready'||!(phaseSelect.value in phaseText))return;
    phase=phaseSelect.value; resetClock();
  });
  returnToFocus.addEventListener('click',()=>{phase='focus';resetClock();toggle.focus({preventScroll:true})});
  controls.hidden=false;
  fit();
  if ('ResizeObserver' in window) new ResizeObserver(fit).observe(view);
  else addEventListener('resize', fit, {passive:true});
  if ('IntersectionObserver' in window) new IntersectionObserver(([entry])=>{
    visible=entry.isIntersecting; syncWave();
  },{threshold:.04}).observe(view);
  else { visible=true; syncWave(); }
  if(preference.addEventListener) preference.addEventListener('change',syncWave);
  else if(preference.addListener) preference.addListener(syncWave);
  document.addEventListener('visibilitychange',()=>{
    if(!document.hidden)refreshClock();
    syncWave();
  });
  const install=qs('#install');
  function openInstall(){if(location.hash==='#install')install.open=true}
  addEventListener('hashchange',openInstall);
  openInstall();
  paintTime();
  updateControls();
})();

