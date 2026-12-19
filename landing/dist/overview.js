(() => {
  const demo = document.querySelector('[data-next-demo]');
  if (!demo) return;
  const find = name => demo.querySelector('[data-next-' + name + ']');
  const start = find('start'), work = find('work'), fallback = find('fallback');
  const title = find('title'), status = find('status'), progress = find('progress');
  const panes = {ready: find('ready'), running: find('running'), result: find('result')};
  const action = name => demo.querySelector('[data-next-action="' + name + '"]');
  const statuses = {ready: 'Подбор · Силы: мало', running: 'Занятие начато', result: 'Занятие завершено'};
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let state = 'start';
  let effects = [];
  function cancelMotion() { for (const animation of effects) animation.cancel(); effects = []; }
  const animate = (target, frames, duration) => {
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches || !target?.animate) return;
    effects.push(target.animate(frames, {duration, easing: 'cubic-bezier(.22,.61,.36,1)'}));
  };
  function show(next, focus = true) {
    cancelMotion();
    state = next;
    start.hidden = next !== 'start';
    work.hidden = next === 'start';
    fallback.hidden = true;
    for (const [name, node] of Object.entries(panes)) node.hidden = name !== next;
    if (next !== 'start') status.textContent = statuses[next];
    if (!focus) return;
    const target = {start: action('low'), ready: title, running: status, result: progress}[next];
    // Keep focus inside the example. Native focus scrolling still reveals the destination.
    target.focus();
    const enter = next === 'start' ? start : panes[next];
    animate(enter, [{opacity: .76, transform: 'translateY(4px)'}, {opacity: 1, transform: 'translateY(0)'}], 170);
    if (next === 'result') animate(demo.querySelector('.next-bar i'), [{transform: 'scaleX(.14)'}, {transform: 'scaleX(1)'}], 235);
  }
  const transitions = {
    start: {low: 'ready'}, ready: {begin: 'running', reset: 'start'},
    running: {finish: 'result', cancel: 'ready'}, result: {reset: 'start'}
  };
  demo.addEventListener('click', event => {
    const button = event.target.closest('button[data-next-action]');
    if (!button || !demo.contains(button)) return;
    const next = transitions[state][button.dataset.nextAction];
    if (next) show(next);
  });
  motion.addEventListener?.('change', cancelMotion);
  show('start', false);
})();
