// Pure, deterministic day-plan proposal. No DOM, storage, time or network access.
// All times are integer minutes within the selected local day. The caller owns
// data conversion, preview, authorization and re-checking before any mutation.
const int = Number.isSafeInteger;
const clamp = (n, a, b) => Math.min(b, Math.max(a, n));
const idOK = n => typeof n === "string" && n.length > 0 && n.length <= 256;
const priority = n => int(n) ? clamp(n, 1, 3) : 2;
const cleanEnergy = n => int(n) && n >= 0 && n <= 2 ? n : null;
const str = x => typeof x === "string" ? x : "";
const cmp = (a, b) => a < b ? -1 : a > b ? 1 : 0;
const duration = r => r.endMinute - r.startMinute;
const intersect = (a, b) => ({
  startMinute: Math.max(a.startMinute, b.startMinute),
  endMinute: Math.min(a.endMinute, b.endMinute),
});
const validRange = r => r && int(r.startMinute) && int(r.endMinute)
  && r.startMinute >= 0 && r.endMinute <= 1440 && r.endMinute > r.startMinute;
function merge(ranges) {
  const arr = ranges.filter(r => duration(r) > 0)
    .map(r => ({ startMinute: r.startMinute, endMinute: r.endMinute }))
    .sort((a, b) => a.startMinute - b.startMinute || a.endMinute - b.endMinute);
  const result = [];
  for (const r of arr) {
    const last = result.at(-1);
    if (last && last.endMinute >= r.startMinute) last.endMinute = Math.max(last.endMinute, r.endMinute);
    else result.push(r);
  }
  return result;
}
function subtract(ranges, occupied) {
  const result = [];
  for (const r of ranges) {
    let cursor = r.startMinute;
    for (const busy of occupied) {
      if (busy.endMinute <= cursor || busy.startMinute >= r.endMinute) continue;
      if (cursor < busy.startMinute) result.push({ startMinute: cursor, endMinute: busy.startMinute });
      cursor = Math.max(cursor, busy.endMinute);
      if (cursor >= r.endMinute) break;
    }
    if (cursor < r.endMinute) result.push({ startMinute: cursor, endMinute: r.endMinute });
  }
  return result;
}
function normalize(input = {}) {
  const errors = [];
  if (!input || typeof input !== "object" || Array.isArray(input)) input = {};
  const now = input.nowMinute, end = input.endMinute;
  if (!int(now) || !int(end) || now < 0 || end > 1440 || end < now) errors.push("invalid-day-range");
  const dayRange = errors.length ? { startMinute: 0, endMinute: 0 } : { startMinute: now, endMinute: end };
  function array(name, fallback = []) {
    const v = input[name];
    if (v == null) return fallback;
    if (!Array.isArray(v)) { errors.push("invalid-" + name); return []; }
    // Bound the planner against unexpectedly large imported data sets.
    if (v.length > 5000) { errors.push("too-many-" + name); return []; }
    return v;
  }
  const windows = array("windows", [dayRange]);
  if (windows.some(w => !validRange(w) && !(w === dayRange && duration(w) === 0))) errors.push("invalid-window");
  const clippedWindows = merge(windows.filter(validRange).map(w => intersect(w, dayRange)));
  if (input.budgetMinutes != null && (!int(input.budgetMinutes) || input.budgetMinutes < 0)) errors.push("invalid-budget");
  const budget = input.budgetMinutes == null ? null : int(input.budgetMinutes) ? clamp(input.budgetMinutes, 0, 1440) : 0;
  const fixedIDs = new Set();
  const fixed = [];
  for (const f of array("fixed")) {
    if (!validRange(f) || !idOK(f.id) || fixedIDs.has(f.id)) { errors.push("invalid-fixed"); continue; }
    fixedIDs.add(f.id);
    fixed.push({ id: f.id, startMinute: f.startMinute, endMinute: f.endMinute,
      goalID: idOK(f.goalID) ? f.goalID : null, candidateID: idOK(f.candidateID) ? f.candidateID : null,
      status: str(f.status) || "pending" });
  }
  fixed.sort((a, b) => a.startMinute - b.startMinute || a.endMinute - b.endMinute || cmp(a.id, b.id));
  const goalIDs = new Set(), goals = [];
  for (const g of array("goals")) {
    if (!g || !idOK(g.id) || goalIDs.has(g.id) || !int(g.targetMinutes) || !int(g.completedMinutes)
      || g.targetMinutes < 0 || g.targetMinutes > 100000 || g.completedMinutes < 0 || g.completedMinutes > 100000) {
      errors.push("invalid-goal"); continue;
    }
    goalIDs.add(g.id);
    goals.push({ id: g.id, title: str(g.title), targetMinutes: g.targetMinutes, completedMinutes: g.completedMinutes,
      daysRemaining: int(g.daysRemaining) ? clamp(g.daysRemaining, 1, 366) : 1,
      priority: priority(g.priority), deadlineDays: int(g.deadlineDays) ? clamp(g.deadlineDays, -365, 366) : null });
  }
  goals.sort((a, b) => cmp(a.id, b.id));
  const candidateIDs = new Set(), candidates = [];
  for (const c of array("candidates")) {
    if (!c || !idOK(c.id) || candidateIDs.has(c.id) || !int(c.minutes) || c.minutes < 1 || c.minutes > 1440) {
      errors.push("invalid-candidate"); continue;
    }
    candidateIDs.add(c.id);
    candidates.push({ id: c.id, title: str(c.title), minutes: c.minutes,
      goalID: idOK(c.goalID) && goalIDs.has(c.goalID) ? c.goalID : null,
      priority: c.priority == null ? null : priority(c.priority),
      deadlineDays: int(c.deadlineDays) ? clamp(c.deadlineDays, -365, 366) : null,
      energy: cleanEnergy(c.energy), completionRate: int(c.completionRate) ? clamp(c.completionRate, 0, 100) : null,
      status: str(c.status) || "pending", splittable: c.splittable === true });
  }
  candidates.sort((a, b) => cmp(a.id, b.id));
  const energy = cleanEnergy(input.energy);
  const breakMinutes = input.breakMinutes == null ? 10 : int(input.breakMinutes) ? clamp(input.breakMinutes, 0, 45) : 10;
  const focusBlockMinutes = input.focusBlockMinutes == null ? 50 : int(input.focusBlockMinutes) ? clamp(input.focusBlockMinutes, 15, 180) : 50;
  return { dayRange, budget, windows: clippedWindows, fixed, goals, candidates, energy, breakMinutes,
    focusBlockMinutes, errors: [...new Set(errors)].sort(cmp) };
}
// Stable semantic fingerprint, not an authorization primitive. The caller must
// also revalidate each block against persisted data before committing.
function fingerprint(n) {
  const ints = [];
  const encoder = new TextEncoder();
  const atom = v => {
    if (v == null) { ints.push("-"); return; }
    const s = String(v);
    ints.push(encoder.encode(s).length + ":" + s);
  };
  function seq(values) { atom(values.length); for (const v of values) atom(v); }
  seq([n.dayRange.startMinute,n.dayRange.endMinute,n.budget,n.energy,n.breakMinutes,n.focusBlockMinutes]);
  seq(n.errors);
  atom(n.windows.length); for (const w of n.windows) seq([w.startMinute,w.endMinute]);
  atom(n.fixed.length); for (const f of n.fixed) seq([f.id,f.startMinute,f.endMinute,f.goalID,f.candidateID,f.status]);
  atom(n.goals.length); for (const g of n.goals) seq([g.id,g.title,g.targetMinutes,g.completedMinutes,g.daysRemaining,g.priority,g.deadlineDays]);
  atom(n.candidates.length); for (const c of n.candidates) seq([c.id,c.title,c.minutes,c.goalID,c.priority,c.deadlineDays,c.energy,c.completionRate,c.status,c.splittable ? 1 : 0]);
  const bytes = encoder.encode(ints.join("|"));
  // Two independent 32-bit FNV lanes keep the identifier compact and stable.
  let a = 2166136261, b = 0x9e3779b9;
  for (const v of bytes) {
    a = Math.imul(a ^ v, 16777619) >>> 0;
    b = Math.imul(b ^ v, 2246822519) >>> 0;
  }
  return a.toString(16).padStart(8,"0") + b.toString(16).padStart(8,"0");
}
function goalTargets(n) {
  const goalMap = new Map(n.goals.map(g => {
    const remaining = Math.max(0, g.targetMinutes - g.completedMinutes);
    const effectiveDays = Math.min(g.daysRemaining, g.deadlineDays == null ? g.daysRemaining : Math.max(1, g.deadlineDays + 1));
    return [g.id, { ...g, remainingTotalMinutes: remaining, targetTodayMinutes: Math.ceil(remaining / effectiveDays),
      fixedMinutes: 0, proposedMinutes: 0 }];
  }));
  // A fixed commitment is accounted for once. Existing overlapping commitments
  // stay untouched, but only unclaimed minutes are credited to goal pacing.
  let claimed = [];
  for (const f of n.fixed) {
    const g = goalMap.get(f.goalID);
    const clipped = intersect(f, n.dayRange);
    if (duration(clipped) <= 0) continue;
    const unclaimed = subtract([clipped], claimed);
    if (g && f.status !== "completed") g.fixedMinutes += unclaimed.reduce((sum, r) => sum + duration(r), 0);
    claimed = merge([...claimed, clipped]);
  }
  return goalMap;
}
const deficit = g => g ? Math.max(0, g.targetTodayMinutes - g.fixedMinutes - g.proposedMinutes) : 0;
function score(c, g, n) {
  const p = c.priority ?? g?.priority ?? 2;
  const d = [c.deadlineDays, g?.deadlineDays].filter(d => d != null).reduce((a, b) => Math.min(a, b), Infinity);
  const due = d <= 0 ? 10000 + Math.min(365, -d) : d <= 1 ? 5000 : d <= 3 ? 2500 : d <= 7 ? 800 : 0;
  const behind = deficit(g) > 0 ? 800 + Math.min(500, deficit(g)) : 0;
  const history = c.completionRate == null ? 0 : Math.floor((c.completionRate - 50) / 5);
  const energyFit = n.energy == null || c.energy == null ? 0 : c.energy <= n.energy ? 10 : -20 * (c.energy - n.energy);
  return due + p * 300 + behind + history + energyFit;
}
const taskDue = c => c.deadlineDays != null && c.deadlineDays <= 0;
function eligible(c, g) { return c.remaining > 0 && c.status === "pending" && !c.fixed && (!g || deficit(g) > 0 || taskDue(c)); }
function reasonCodes(c, g, n, isSplit) {
  const reasons = [];
  if (deficit(g) > 0) reasons.push("goal-behind");
  if ((c.deadlineDays != null && c.deadlineDays <= 7) || (g?.deadlineDays != null && g.deadlineDays <= 7)) reasons.push("deadline");
  if ((c.priority ?? g?.priority ?? 2) === 3) reasons.push("priority");
  if (c.completionRate != null && c.completionRate >= 80) reasons.push("history-achievable");
  if (c.completionRate != null && c.completionRate < 40) reasons.push("history-conservative");
  if (n.energy != null && c.energy != null && c.energy <= n.energy) reasons.push("energy-fit");
  if (isSplit) reasons.push("partial");
  reasons.push("fits-window");
  return reasons;
}
function desiredLength(c, g, n) {
  if (!c.splittable) return c.remaining;
  const target = g && !taskDue(c) ? Math.max(1, deficit(g)) : c.remaining;
  return Math.min(c.remaining, n.focusBlockMinutes, target);
}
// A small chunk is allowed when it completes the activity or the remaining
// goal target. Otherwise avoid meaningless one-minute fragments.
function fit(c, g, n, capacity, continuousWork) {
  const desired = desiredLength(c, g, n);
  const threshold = Math.min(10, desired);
  // Leave work untouched if it cannot actually fit alongside necessary rest.
  const rest = continuousWork > 0 && n.breakMinutes > 0
    && (continuousWork >= n.focusBlockMinutes
      || continuousWork >= Math.floor(n.focusBlockMinutes / 2) && continuousWork + desired > n.focusBlockMinutes + Math.min(10, Math.floor(n.focusBlockMinutes / 5)))
    ? n.breakMinutes : 0;
  const space = capacity - rest;
  const length = c.splittable ? Math.min(desired, space) : desired <= space ? desired : 0;
  if (length < threshold && c.splittable || length <= 0) return null;
  return { length, rest };
}
export function makeProPlan(input) {
  const n = normalize(input);
  const goals = goalTargets(n);
  const fingerprintValue = fingerprint(n);
  const free = subtract(n.windows, merge(n.fixed));
  const available = free.reduce((a, b) => a + duration(b), 0);
  const freeMinutes = n.errors.length ? 0 : Math.min(available, n.budget ?? available);
  let budget = freeMinutes, plannedMinutes = 0, restMinutes = 0;
  const fixedCandidateIDs = new Set(n.fixed.map(f => f.candidateID ?? f.id));
  const candidates = n.candidates.map(c => ({ ...c, remaining: c.minutes,
    fixed: fixedCandidateIDs.has(c.id) }));
  const blocks = [];
  if (!n.errors.length) {
    let lastActivityEnd = null, continuousWork = 0;
    for (let slotIndex = 0; slotIndex < free.length && budget > 0; slotIndex++) {
      const window = free[slotIndex];
      let cursor = window.startMinute;
      if (lastActivityEnd == null || cursor - lastActivityEnd >= n.breakMinutes) continuousWork = 0;
      while (cursor < window.endMinute && budget > 0) {
        const capacity = Math.min(window.endMinute - cursor, budget);
        const ordered = candidates.filter(c => eligible(c, goals.get(c.goalID)))
          .sort((a, b) => score(b, goals.get(b.goalID), n) - score(a, goals.get(a.goalID), n)
            || cmp(a.id, b.id));
        let chosen = null;
        for (let index = 0; index < ordered.length; index++) {
          const c = ordered[index], g = goals.get(c.goalID);
          const f = fit(c, g, n, capacity, continuousWork);
          if (!f) continue;
          // Reserve enough budget for a strictly higher-ranked item that fits
          // a later window, rather than consume the last available minutes now.
          const laterWindows = free.slice(slotIndex + 1);
          const priorityStarved = ordered.slice(0, index).some(h => {
            const hg = goals.get(h.goalID);
            if (fit(h, hg, n, capacity, continuousWork)) return false;
            const laterFit = laterWindows.map(w => fit(h, hg, n, Math.min(duration(w), budget), 0))
              .find(Boolean);
            return laterFit != null && budget - f.length - f.rest < laterFit.length + laterFit.rest;
          });
          if (priorityStarved) continue;
          chosen = { c, g, ...f };
          break;
        }
        if (!chosen) break;
        const { c, g, length, rest } = chosen;
        if (rest > 0) {
          blocks.push({ kind: "break", startMinute: cursor, endMinute: cursor + rest, reasons: ["rest"] });
          cursor += rest; budget -= rest; restMinutes += rest; continuousWork = 0;
        }
        const reasons = reasonCodes(c, g, n, length < c.remaining);
        const block = { kind: "activity", candidateID: c.id, title: c.title,
          startMinute: cursor, endMinute: cursor + length, reasons };
        if (c.goalID != null) block.goalID = c.goalID;
        blocks.push(block);
        cursor += length; budget -= length; plannedMinutes += length; continuousWork += length;
        lastActivityEnd = cursor; c.remaining -= length;
        if (g) g.proposedMinutes += length;
      }
    }
  }
  const deferred = candidates.filter(c => c.remaining > 0 && c.status === "pending" && !c.fixed)
    .map(c => ({ candidateID: c.id, reason: n.errors.length ? "invalid-input" :
      goals.has(c.goalID) && deficit(goals.get(c.goalID)) <= 0 && !taskDue(c) ? "goal-met" : "no-time",
      remainingMinutes: c.remaining }));
  const goalProgress = [...goals.values()].map(g => ({
    goalID: g.id, targetTodayMinutes: g.targetTodayMinutes, fixedMinutes: g.fixedMinutes,
    proposedMinutes: g.proposedMinutes, remainingMinutes: deficit(g), remainingTotalMinutes: g.remainingTotalMinutes,
  }));
  return { fingerprint: fingerprintValue, blocks, deferred, goalProgress, freeMinutes, plannedMinutes, restMinutes,
    remainingFreeMinutes: freeMinutes - plannedMinutes - restMinutes, errors: n.errors };
}
export function isProPlanFresh(proposal, input) {
  if (!proposal || typeof proposal.fingerprint !== "string") return false;
  const normalized = normalize(input);
  return normalized.errors.length === 0 && proposal.fingerprint === fingerprint(normalized);
}
