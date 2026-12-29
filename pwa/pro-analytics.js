// Focuselle Pro analytics. Only persisted plans and recorded time are considered.
// No time or attribution is inferred from a habit check, app visit or plan estimate.
// Historical goal targets are not stored on every client: the goal cards use the
// currently configured target rate, not a reconstructed historical promise.
const MINUTE = 60_000;
const DAY = 86_400_000;
const formatters = new Map();
const boundaries = new Map();
const checkedZones = new Map();

function safeZone(zone) {
  if (typeof zone !== "string" || !zone) return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
  if (checkedZones.has(zone)) return checkedZones.get(zone);
  let result;
  try { new Intl.DateTimeFormat("en", { timeZone: zone }); result = zone; }
  catch { result = "UTC"; }
  if (checkedZones.size > 64) checkedZones.clear();
  checkedZones.set(zone, result);
  return result;
}
function keyAt(epoch, zone) {
  if (!Number.isFinite(epoch)) return null;
  if (!formatters.has(zone)) formatters.set(zone, new Intl.DateTimeFormat("en-US", {
    timeZone: zone, calendar: "gregory", numberingSystem: "latn", year: "numeric", month: "2-digit", day: "2-digit",
  }));
  try {
    const parts = Object.fromEntries(formatters.get(zone).formatToParts(epoch).map(p => [p.type, p.value]));
    return parts.year.padStart(4, "0") + "-" + parts.month + "-" + parts.day;
  } catch { return null; }
}
function validKey(v) {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(v + "T12:00:00Z");
  return Number.isFinite(+d) && d.toISOString().slice(0, 10) === v;
}
function offsetDay(day, amount) {
  return new Date(+new Date(day + "T12:00:00Z") + amount * DAY).toISOString().slice(0, 10);
}
// A saved day like "Mon Dec 28 2026" is a calendar key, not an instant.
// Keep it stable if the current device changes time zone.
function savedDay(value, zone) {
  if (validKey(value)) return value;
  if (typeof value === "string") {
    const old = /^(?:Sun|Mon|Tue|Wed|Thu|Fri|Sat) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) (\d{1,2}) (\d{4})$/.exec(value);
    if (old) {
      const month = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split(" ").indexOf(old[1]) + 1;
      const key = old[3] + "-" + String(month).padStart(2, "0") + "-" + old[2].padStart(2, "0");
      return validKey(key) ? key : null;
    }
    return null;
  }
  return keyAt(value instanceof Date ? +value : value, zone);
}
// Binary-search the first actual instant on/after a calendar day, including
// DST jumps and historic missing midnights. Do not assume every day is 24 h.
function dayBoundary(day, zone) {
  const cacheKey = zone + "|" + day;
  if (boundaries.has(cacheKey)) return boundaries.get(cacheKey);
  const mid = +new Date(day + "T12:00:00Z");
  let low = mid - 48 * 3_600_000, high = mid + 48 * 3_600_000;
  while (high - low > 1) {
    const at = Math.floor((low + high) / 2);
    if (keyAt(at, zone) >= day) high = at;
    else low = at;
  }
  // Reports are bounded; avoid a global unbounded cache as the app is used.
  if (boundaries.size > 1800) boundaries.clear();
  boundaries.set(cacheKey, high);
  return high;
}
function splitSpan(start, end, zone, anchorDay, anchorTime) {
  if (!(Number.isFinite(start) && Number.isFinite(end) && end > start)) return [];
  const ownDay = keyAt(anchorTime ?? start, zone);
  const shift = anchorDay && ownDay
    ? Math.round((+new Date(anchorDay + "T12:00:00Z") - +new Date(ownDay + "T12:00:00Z")) / DAY)
    : 0;
  let cursor = start;
  const parts = [];
  // Reject absurd corrupted multi-year spans; input records normally last minutes/hours.
  if (end - start > 366 * DAY || !ownDay) return [];
  for (let i = 0; cursor < end && i <= 368; i++) {
    const local = keyAt(cursor, zone);
    if (!local) break;
    const stop = Math.min(end, dayBoundary(offsetDay(local, 1), zone));
    if (stop <= cursor) break;
    parts.push({ day: shift ? offsetDay(local, shift) : local, start: cursor, end: stop });
    cursor = stop;
  }
  return parts;
}
const finitePositive = value => Number.isFinite(value) && value > 0 ? value : 0;
const idValue = value => typeof value === "string" && value.length > 0 ? value : null;
function parsePayload(value) {
  if (!value || typeof value !== "string") return null;
  try { return JSON.parse(value); } catch { return null; }
}
function chooseUnique(values) {
  const ids = [...new Set(values.filter(Boolean))];
  return ids.length === 1 ? ids[0] : null;
}

function blankDay(day) {
  return { day, plannedMinutes: 0, actualMinutes: 0, plannedActualMinutes: 0, unplannedMinutes: 0,
    focusMinutes: 0, manualMinutes: 0, unplacedMinutes: 0, overlapMinutes: 0,
    ambiguousGoalMinutes: 0, ambiguousCalendarMinutes: 0, fallbackGoalMinutes: 0,
    completedPlans: 0, totalPlans: 0, recordIDs: new Set(), unplannedIDs: new Set(), orphanIDs: new Set(),
    goalMinutes: new Map(), automaticGoalMinutes: new Map() };
}
function addTo(map, key, amount) {
  if (key) map.set(key, (map.get(key) ?? 0) + amount);
}
const round = x => Math.round(x * 1e9) / 1e9;
function aggregate(days) {
  const field = key => round(days.reduce((n, d) => n + d[key], 0));
  const recordCount = new Set(days.flatMap(d => [...d.recordIDs])).size;
  const totalPlans = field("totalPlans"), completedPlans = field("completedPlans");
  return {
    plannedMinutes: field("plannedMinutes"), actualMinutes: field("actualMinutes"),
    plannedActualMinutes: field("plannedActualMinutes"), unplannedMinutes: field("unplannedMinutes"),
    focusMinutes: field("focusMinutes"), manualMinutes: field("manualMinutes"),
    unplacedMinutes: field("unplacedMinutes"), overlapMinutes: field("overlapMinutes"),
    ambiguousGoalMinutes: field("ambiguousGoalMinutes"), ambiguousCalendarMinutes: field("ambiguousCalendarMinutes"),
    fallbackGoalMinutes: field("fallbackGoalMinutes"),
    completedPlans, totalPlans, activeDays: days.filter(d => d.actualMinutes > 0).length, recordCount,
    completionRate: totalPlans ? round(100 * completedPlans / totalPlans) : null,
  };
}
function publicDay(d) {
  const { recordIDs, unplannedIDs, orphanIDs, goalMinutes, automaticGoalMinutes, ...other } = d;
  return { ...Object.fromEntries(Object.entries(other).map(([key, value]) => [key, typeof value === "number" ? round(value) : value])),
    hasRecords: recordIDs.size > 0, recordCount: recordIDs.size };
}
function attribution(active) {
  // A recorded explicit choice wins over inference from current goal links or
  // automatic application rules. Two contradictory explicit choices are
  // ambiguous: no arbitrary goal is credited.
  const direct = active.filter(e => !e.passive);
  const tiers = [direct.filter(e => e.goalSource === "explicit").map(e => e.goalID),
    direct.filter(e => e.goalSource === "linked").map(e => e.goalID),
    active.filter(e => e.passive).map(e => e.goalID)];
  for (let i = 0; i < tiers.length; i++) {
    const ids = new Set(tiers[i].filter(Boolean));
    if (ids.size) return { id: ids.size === 1 ? [...ids][0] : null, ambiguous: ids.size > 1, automatic: i === 2, fallback: i === 1 };
  }
  return { id: null, ambiguous: false, automatic: false, fallback: false };
}

/**
 * Normalized input:
 * plans: {id,day:"YYYY-MM-DD",minutes,completed}
 * entries: {id,day,planID?,goalID?,goalSource?:"explicit"|"linked",focus?,manual?,
 *           scalarMinutes?,passive?,spans?: [{day,start,end}] (milliseconds epoch)}
 * goals: {id,title,targetMinutes,period:"day"|"week"}
 * The report covers trailing calendar days ending on endingAt (inclusive).
 * Missing days are not evidence of inactivity; comparison is of recorded time.
 */
export function buildProAnalytics({ plans = [], entries = [], goals = [], endingAt = new Date(), days = 7, timeZone, currentDate = new Date() } = {}) {
  const zone = safeZone(timeZone);
  const n = Math.min(366, Math.max(1, Number.isFinite(days) ? Math.trunc(days) : 7));
  const endDay = savedDay(endingAt, zone) ?? keyAt(Date.now(), zone);
  const startDay = offsetDay(endDay, 1 - n), earlier = offsetDay(startDay, -n);
  const reportDays = Array.from({length: n * 2}, (_, i) => blankDay(offsetDay(earlier, i)));
  const byDay = new Map(reportDays.map(d => [d.day, d]));
  const planIDs = new Map();
  for (const p of plans) {
    if (!idValue(p?.id) || !validKey(p.day) || planIDs.has(p.id)) continue;
    planIDs.set(p.id, p);
    const d = byDay.get(p.day);
    if (!d) continue;
    d.totalPlans++;
    d.plannedMinutes += finitePositive(p.minutes);
    if (p.completed === true) d.completedPlans++;
  }
  const today = savedDay(currentDate, zone) ?? keyAt(Date.now(), zone);
  const spanFirst = offsetDay(earlier, -2), spanLast = offsetDay(endDay, 2);
  const recordsWithTime = new Set();
  const seen = new Set(), events = [];
  for (const source of entries) {
    if (!idValue(source?.id) || seen.has(source.id) || !validKey(source.day)) continue;
    seen.add(source.id);
    const entry = { ...source, planID: idValue(source.planID), goalID: idValue(source.goalID) };
    const scalar = finitePositive(entry.scalarMinutes);
    const d = byDay.get(entry.day);
    if (!entry.passive && d) {
      d.recordIDs.add(entry.id);
      if (!entry.planID && scalar > 0) d.unplannedIDs.add(entry.id);
      if (entry.planID && !planIDs.has(entry.planID)) d.orphanIDs.add(entry.id);
      if (scalar) {
        d.actualMinutes += scalar;
        if (entry.planID) d.plannedActualMinutes += scalar;
        else d.unplannedMinutes += scalar;
        if (entry.focus) d.focusMinutes += scalar;
        if (entry.manual) d.manualMinutes += scalar;
        d.unplacedMinutes += scalar;
        if (entry.goalID) addTo(d.goalMinutes, entry.goalID, scalar);
        if (entry.goalID && entry.goalSource === "linked") d.fallbackGoalMinutes += scalar;
      }
    }
    if (!entry.passive && scalar && entry.planID) recordsWithTime.add(entry.planID);
    // The input spans are already split on source-local midnight boundaries.
    const pieces = Array.isArray(entry.spans) ? entry.spans : [];
    for (const p of pieces) {
      if (!p || !validKey(p.day) || !Number.isFinite(p.start) || !Number.isFinite(p.end) || p.end <= p.start) continue;
      if (!entry.passive && entry.planID) recordsWithTime.add(entry.planID);
      // Include adjacent days when two devices have different local day labels.
      if (p.day < spanFirst || p.day > spanLast) continue;
      const piece = { entry, day: p.day, index: events.length };
      events.push({time:p.start, piece, starts:true}, {time:p.end, piece, starts:false});
    }
  }
  events.sort((a,b) => a.time - b.time || Number(a.starts) - Number(b.starts) || a.piece.index-b.piece.index);
  const active = new Map();
  let previousTime = events[0]?.time;
  let i = 0;
  while (i < events.length) {
    const time = events[i].time;
    if (time > previousTime && active.size) {
      const members = [...active.values()];
      const direct = members.filter(p => !p.entry.passive);
      const labels = new Set((direct.length ? direct : members).map(p => p.day));
      const label = labels.size === 1 ? [...labels][0] : keyAt(previousTime + (time-previousTime)/2, zone);
      const d = byDay.get(label);
      const minutes = (time - previousTime) / MINUTE;
      if (d) {
        const directEntries = [...new Map(direct.map(p => [p.entry.id,p.entry])).values()];
        if (directEntries.length) {
          d.actualMinutes += minutes;
          if (directEntries.some(e => e.planID)) d.plannedActualMinutes += minutes;
          else d.unplannedMinutes += minutes;
          if (directEntries.some(e => e.focus)) d.focusMinutes += minutes;
          d.overlapMinutes += minutes * (directEntries.length-1);
          if (labels.size > 1) d.ambiguousCalendarMinutes += minutes;
          for (const e of directEntries) {
            d.recordIDs.add(e.id);
            if (!e.planID) d.unplannedIDs.add(e.id);
            if (e.planID && !planIDs.has(e.planID)) d.orphanIDs.add(e.id);
          }
        }
        const choice = attribution([...new Map(members.map(p => [p.entry.id,p.entry])).values()]);
        if (choice.id) {
          addTo(d.goalMinutes, choice.id, minutes);
          if (choice.automatic) addTo(d.automaticGoalMinutes, choice.id, minutes);
          if (choice.fallback) d.fallbackGoalMinutes += minutes;
        } else if (choice.ambiguous) d.ambiguousGoalMinutes += minutes;
      }
    }
    while (i < events.length && events[i].time === time) {
      const event = events[i++];
      if (event.starts) active.set(event.piece.index, event.piece);
      else active.delete(event.piece.index);
    }
    previousTime = time;
  }

  const selected = reportDays.slice(n), prior = reportDays.slice(0,n);
  const current = aggregate(selected), previous = aggregate(prior);
  const userGoals = [];
  const uniqueGoals = new Set();
  for (const g of goals) {
    if (!idValue(g?.id) || uniqueGoals.has(g.id) || !Number.isFinite(g.targetMinutes) || g.targetMinutes <= 0) continue;
    uniqueGoals.add(g.id);
    const period = g.period === "week" ? "week" : "day";
    const targetMinutes = round(g.targetMinutes*n/(period === "week" ? 7 : 1));
    const actualMinutes = round(selected.reduce((total,d) => total + (d.goalMinutes.get(g.id)??0), 0));
    const automaticMinutes = round(selected.reduce((total,d) => total + (d.automaticGoalMinutes.get(g.id)??0), 0));
    const previousActualMinutes=round(prior.reduce((total,d)=>total+(d.goalMinutes.get(g.id)??0),0));
    const goalDays=selected.map(d=>({day:d.day,actualMinutes:round(d.goalMinutes.get(g.id)??0)}));
    userGoals.push({id:g.id,title:String(g.title??g.id),period,targetMinutes,actualMinutes,automaticMinutes,previousActualMinutes,
      activeDays:goalDays.filter(d=>d.actualMinutes>0).length,days:goalDays,
      configuredTargetMinutes:g.targetMinutes,targetBasis:"currentRate",progressPercent:round(100*actualMinutes/targetMinutes)});
  }

  const inRange = [...planIDs.values()].filter(p => p.day >= startDay && p.day <= endDay);
  const observations = [];
  function observe(code, count, minutes) {
    if (count > 0 || minutes > 0) observations.push({code,count,minutes:round(minutes)});
  }
  const unfinished = inRange.filter(p => p.day < today && !p.completed);
  observe("uncompletedPastPlans", unfinished.length, unfinished.reduce((n,p) => n+finitePositive(p.minutes),0));
  const unlogged = inRange.filter(p => p.completed && !recordsWithTime.has(p.id));
  observe("completedWithoutTime", unlogged.length, unlogged.reduce((n,p) => n+finitePositive(p.minutes),0));
  observe("unplannedTime", new Set(selected.flatMap(d => [...d.unplannedIDs])).size, current.unplannedMinutes);
  observe("missingPlanReference", new Set(selected.flatMap(d => [...d.orphanIDs])).size, 0);
  observe("overlapRemoved", selected.filter(d => d.overlapMinutes > 0).length, current.overlapMinutes);
  observe("unplacedTime", selected.filter(d => d.unplacedMinutes > 0).length, current.unplacedMinutes);
  observe("ambiguousGoalTime", selected.filter(d => d.ambiguousGoalMinutes > 0).length, current.ambiguousGoalMinutes);
  observe("ambiguousCalendarTime", selected.filter(d => d.ambiguousCalendarMinutes > 0).length, current.ambiguousCalendarMinutes);
  observe("currentGoalLinks", selected.filter(d => d.fallbackGoalMinutes > 0).length, current.fallbackGoalMinutes);

  return {
    startDay,endDay,hasData:current.recordCount>0 || current.totalPlans>0 || userGoals.some(g=>g.actualMinutes>0),
    includesPartialDay:endDay===today,comparisonBasis:"recordedTime",
    days:selected.map(publicDay),current,previous,
    changePercent:previous.actualMinutes>0 && current.recordCount>0 ? round((current.actualMinutes-previous.actualMinutes)*100/previous.actualMinutes) : null,
    productiveDays:selected.filter(d=>d.actualMinutes>0).sort((a,b)=>b.actualMinutes-a.actualMinutes||b.day.localeCompare(a.day)).slice(0,3).map(publicDay),
    goals:userGoals,observations,
  };
}

/** Adapter from current application state. Never mutates state or uploads anything. */
export function analyticsForPWA(state, { endingAt = new Date(), days = 7, timeZone, titleForItem, currentDate = new Date() } = {}) {
  const zone = safeZone(timeZone);
  const plans = (state?.plans??[]).map(p => ({id:p.id,day:savedDay(p.date??p.day,zone),minutes:p.item?.minutes,completed:p.done===true||p.completedAt!=null}));
  const priorGoals = new Map((state?.cloud?.focusRecords??[]).filter(r=>r.kind==="goal"&&r.payload).map(r=>[r.id,parsePayload(r.payload)]));
  const goals = (state?.goals??[]).flatMap(g=>{
    const id = idValue(g.cloudID??g.item?.id);
    if (!id) return [];
    const native = priorGoals.get(id);
    return [{id,title:g.cloudTitle||g.item?.name||(titleForItem&&titleForItem(g.item))||g.item?.id||id,
      period:g.cloudPeriod||native?.period||"day",targetMinutes:Number(g.target??native?.targetMinutes),
      itemIDs:new Set([...(g.cloudLinks??[]),...(!g.cloudSynthetic&&g.item?.id?[g.item.id]:[])]),
      taskIDs:new Set(native?.taskIDs??[])}];
  });
  const history = state?.history??[];
  const activityIDs = new Set(history.filter(e=>!e.focus&&e.id).map(e=>e.id));
  const entries = [];
  for (const [index,e] of history.entries()) {
    if (!e) continue;
    const raw=parsePayload(e.cloudPayload);
    // Native's goal-progress projection of a DayEntry is not an additional session.
    const mirror = typeof e.id==="string" && /^(?:manual-)?activity-(.+)$/.exec(e.id);
    if (e.focus&&mirror&&activityIDs.has(mirror[1])) continue;
    const id=idValue(e.id) ? (e.focus?"focus:":"activity:")+e.id : "local:"+index;
    const sourceZone = safeZone(raw?.timeZoneID||zone);
    const rawStart = Number.isFinite(raw?.startedAt) ? raw.startedAt*1000 : Number.isFinite(raw?.start) ? raw.start*1000 : e.start;
    const day = savedDay(raw?.localDay??e.cloudDay,sourceZone)||keyAt(rawStart,sourceZone);
    if (!day) continue;
    let goalID=idValue(e.goalID??raw?.goalID), goalSource=goalID?"explicit":null;
    if (!goalID) {
      const linked = goals.filter(g=>g.itemIDs.has(e.item?.id)||g.taskIDs.has(raw?.taskID)).map(g=>g.id);
      goalID=chooseUnique(linked);
      if (!goalID&&!linked.length&&e.focus) goalID=chooseUnique(goals.filter(g=>g.itemIDs.has("focusTitle")).map(g=>g.id));
      if(goalID) goalSource="linked";
    }
    const planID=idValue(e.planID??raw?.planID)||
      (raw?.taskID&&plans.some(p=>p.id==="legacy-task-"+raw.taskID)?"legacy-task-"+raw.taskID:null);
    const manual=e.manual===true||raw?.loggedMinutes!=null||typeof e.id==="string"&&/^manual-(?:task|goal|activity)-/.test(e.id);
    const elapsed=finitePositive(e.elapsed)/MINUTE;
    let scalarMinutes=0,spans=[];
    if(manual) scalarMinutes=elapsed;
    else if(e.focus&&Array.isArray(raw?.focusSpans)&&raw.focusSpans.length){
      spans=raw.focusSpans.flatMap(p=>splitSpan(p.start*1000,p.end*1000,sourceZone,day,rawStart));
      scalarMinutes=finitePositive(raw.legacyFocusSeconds)/60;
    } else if(!e.focus&&Number.isFinite(raw?.start)&&Number.isFinite(raw?.end)&&raw.end>raw.start&&!(e.pauses>0)){
      spans=splitSpan(raw.start*1000,raw.end*1000,sourceZone,day,rawStart);
    } else if(!e.focus&&e.watch===true&&!e.pauses&&elapsed>0){
      spans=splitSpan(rawStart,rawStart+elapsed*MINUTE,sourceZone,day,rawStart);
    } else {
      // Older focus/session rows and paused stopwatch logs lack an exact active
      // interval timeline. Their durations count, but cannot be de-overlapped.
      scalarMinutes=elapsed;
    }
    if(!spans.length&&!scalarMinutes&&elapsed>0) scalarMinutes=elapsed;
    entries.push({id,day,planID,goalID,goalSource,focus:!!e.focus,manual:!!manual,scalarMinutes,spans});
  }
  return buildProAnalytics({plans,entries,goals,endingAt,days,timeZone:zone,currentDate});
}
