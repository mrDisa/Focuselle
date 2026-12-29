// Pure day-template engine. This module never writes the planner or changes
// goal assignments. A caller must display the preview, confirm and revalidate
// it against the current input before applying any additions.
const maxItems = 100;
const idPattern = /^[A-Za-z0-9_-]{1,128}$/;
const months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"];
const weekdays = ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"];
const requireValue = (check, reason) => { if (!check) throw new TypeError(reason); };
const validID = (id) => typeof id === "string" && idPattern.test(id);
const length = (value) => new TextEncoder().encode(value).length;
const pad = (v) => String(v).padStart(2,"0");

function utcDay(year, month, day) {
  const date = new Date(0);
  date.setUTCHours(0, 0, 0, 0);
  date.setUTCFullYear(year, month - 1, day);
  requireValue(year >= 1900 && year <= 2200 && date.getUTCFullYear() === year &&
    date.getUTCMonth() === month - 1 && date.getUTCDate() === day, "Invalid calendar day");
  return date;
}
function dateString(date) {
  return `${date.getUTCFullYear()}-${pad(date.getUTCMonth()+1)}-${pad(date.getUTCDate())}`;
}
export function templateDay(value) {
  requireValue(typeof value === "string", "Missing calendar day");
  let match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (match) return dateString(utcDay(Number(match[1]), Number(match[2]), Number(match[3])));
  match = /^(Sun|Mon|Tue|Wed|Thu|Fri|Sat) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) (\d{2}) (\d{4})$/.exec(value);
  requireValue(match, "Invalid calendar day");
  const date = utcDay(Number(match[4]), months.indexOf(match[2])+1, Number(match[3]));
  requireValue(weekdays[date.getUTCDay()] === match[1], "Invalid weekday");
  return dateString(date);
}
function addDays(day, offset) {
  const d = new Date(day+"T00:00:00Z");
  d.setUTCDate(d.getUTCDate()+offset);
  return templateDay(dateString(d));
}
function minute(value) {
  if (value == null || value === "") return undefined;
  if (typeof value === "string") {
    const match = /^(\d{2}):(\d{2})$/.exec(value);
    requireValue(match && Number(match[1]) < 24 && Number(match[2]) < 60, "Invalid start time");
    return Number(match[1])*60+Number(match[2]);
  }
  requireValue(Number.isInteger(value) && value >= 0 && value < 1440, "Invalid start minute");
  return value;
}
function pastime(value) {
  requireValue(value && validID(value.id) && typeof value.category === "string" &&
    value.category.length > 0 && value.category.length <= 50 &&
    Number.isInteger(value.minutes) && value.minutes >= 1 && value.minutes <= 1440 &&
    Number.isInteger(value.energy) && value.energy >= 0 && value.energy <= 2 &&
    typeof value.resource === "string" && value.resource.length > 0 && value.resource.length <= 50 &&
    (value.name == null || typeof value.name === "string" && length(value.name) <= 10000) &&
    (value.detail == null || typeof value.detail === "string" && length(value.detail) <= 80000),
    "Invalid activity");
  return {id:value.id,category:value.category,minutes:value.minutes,energy:value.energy,resource:value.resource,
    ...(value.name == null ? {} : {name:value.name}), ...(value.detail == null ? {} : {detail:value.detail})};
}
const optional = (key,value) => value == null ? {} : {[key]:value};
function normalizePlans(plans) {
  requireValue(Array.isArray(plans) && plans.length <= 10000, "Invalid plans");
  const ids = new Set();
  return plans.map(p => {
    requireValue(p && validID(p.id) && !ids.has(p.id), "Invalid or duplicate plan ID");
    ids.add(p.id);
    return {id:p.id,item:pastime(p.item),day:templateDay(p.day ?? p.date),
      ...optional("startMinute",minute(p.startMinute ?? p.time)),
      completed:p.done === true || p.completedAt != null};
  });
}
function normalizeAssignments(value = {}) {
  // Use Map internally, so arbitrary property names cannot affect a prototype.
  requireValue(value && typeof value === "object" && !Array.isArray(value), "Invalid goal assignments");
  const result = new Map();
  for (const [itemID,goalID] of Object.entries(value)) {
    requireValue(validID(itemID) && validID(goalID), "Invalid goal assignment");
    result.set(itemID,goalID);
  }
  return result;
}
function normalizeTemplate(template) {
  requireValue(template && validID(template.id) && typeof template.name === "string", "Invalid template");
  const name = template.name.trim();
  requireValue(name.length > 0 && length(name) <= 120 && Array.isArray(template.items) &&
    template.items.length > 0 && template.items.length <= maxItems, "Invalid template name or size");
  const goals = new Map();
  const items = template.items.map(row => {
    requireValue(row && typeof row === "object", "Invalid template item");
    const item = pastime(row.item), startMinute = minute(row.startMinute);
    if (row.goalID != null) {
      requireValue(validID(row.goalID) && (!goals.has(item.id) || goals.get(item.id) === row.goalID),
        "Conflicting goal assignments in template");
      goals.set(item.id,row.goalID);
    }
    return {item,...optional("startMinute",startMinute),...optional("goalID",row.goalID)};
  });
  return {id:template.id,name,items};
}
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === "object") return Object.fromEntries(
    Object.keys(value).filter(key=>value[key]!==undefined).sort().map(key=>[key,canonical(value[key])]));
  return value;
}
function fingerprint(value) {
  let hash = 0xcbf29ce484222325n;
  const bytes = new TextEncoder().encode(JSON.stringify(canonical(value)));
  for (const byte of bytes) hash = BigInt.asUintN(64,(hash ^ BigInt(byte))*0x100000001b3n);
  return hash.toString(16).padStart(16,"0");
}
const cmp = (a,b) => a === b ? 0 : a < b ? -1 : 1;
function slotCompare(a,b) {
  return (a.startMinute??1440)-(b.startMinute??1440) || cmp(a.item.id,b.item.id);
}
const sameSlot = (a,b) => a.item.id === b.item.id && a.startMinute === b.startMinute;
const intersects = (a,b) => a.startMinute != null && b.startMinute != null &&
  a.startMinute < b.startMinute+b.item.minutes && b.startMinute < a.startMinute+a.item.minutes;
const stableID = (template,day,row) =>
  "tpl-"+fingerprint([template.id,day,row.item.id,row.startMinute??null]);

export function captureTemplate({id,name,day,plans,activePlanID=null,goalAssignments={}}) {
  const target = templateDay(day);
  const assignments=normalizeAssignments(goalAssignments);
  if (activePlanID != null) requireValue(validID(activePlanID), "Invalid active plan");
  let rows = normalizePlans(plans)
    .filter(p=>p.day===target && !p.completed && p.id!==activePlanID)
    .sort((a,b)=>slotCompare(a,b)||cmp(a.id,b.id));
  requireValue(rows.length>0,"No unfinished activities to capture");
  return normalizeTemplate({id,name,items:rows.map(p=>({
    item:p.item,...optional("startMinute",p.startMinute),...optional("goalID",assignments.get(p.item.id))
  }))});
}

export function previewTemplate({template,startDay,weeks=1,plans,activePlanID=null,goalAssignments={},goalIDs=null,endMinute=1440}) {
  const snapshot=normalizeTemplate(template);
  const start=templateDay(startDay);
  requireValue(Number.isInteger(weeks)&&weeks>=1&&weeks<=12,"Repeat period must be 1–12 weeks");
  requireValue(Number.isInteger(endMinute)&&endMinute>=1&&endMinute<=1440,"Invalid end of day");
  if (activePlanID != null) requireValue(validID(activePlanID),"Invalid active plan");
  const existing=normalizePlans(plans);
  const currentAssignments=normalizeAssignments(goalAssignments);
  let knownGoals=null;
  if (goalIDs != null) {
    requireValue(Array.isArray(goalIDs) || goalIDs instanceof Set,"Invalid goal IDs");
    knownGoals=new Set(goalIDs);
    for (const goal of knownGoals) requireValue(validID(goal),"Invalid goal ID");
  }
  const days=Array.from({length:weeks},(_,n)=>addDays(start,n*7));
  const token=fingerprint({template:snapshot,startDay:start,weeks,endMinute,activePlanID,
    plans:[...existing].sort((a,b)=>cmp(a.id,b.id)),
    goalAssignments:[...currentAssignments.entries()].sort((a,b)=>cmp(a[0],b[0])),
    goalIDs:knownGoals?[...knownGoals].sort(cmp):null});
  const additions=[], skipped=[];
  const byDay=new Map(days.map(day=>[day,existing.filter(p=>p.day===day).sort((a,b)=>slotCompare(a,b)||cmp(a.id,b.id))]));
  const ids=new Map(existing.map(p=>[p.id,p]));
  const proposedAssignments=new Map(), assignmentConflicts=new Map();
  for (const day of days) {
    const occupied=byDay.get(day);
    for (const row of [...snapshot.items].sort(slotCompare)) {
      const detail={day,itemID:row.item.id,...optional("startMinute",row.startMinute)};
      const candidate={id:stableID(snapshot,day,row),item:row.item,day,...optional("startMinute",row.startMinute)};
      const prior=ids.get(candidate.id);
      // Reject an ID collision with unrelated records, even on another date.
      if (prior && (prior.day!==day || !sameSlot(prior,candidate))) {
        skipped.push({...detail,reason:"id-conflict",conflictingPlanID:prior.id}); continue;
      }
      const duplicate=occupied.find(p=>sameSlot(p,candidate));
      if (duplicate) {
        skipped.push({...detail,reason:"duplicate",conflictingPlanID:duplicate.id}); continue;
      }
      if (row.startMinute != null && row.startMinute+row.item.minutes>endMinute) {
        skipped.push({...detail,reason:"outside-day"}); continue;
      }
      // Completed/active entries also reserve existing slots. Never move one.
      const collision=occupied.find(p=>intersects(p,candidate));
      if (collision) {
        skipped.push({...detail,reason:"overlap",conflictingPlanID:collision.id}); continue;
      }
      additions.push(candidate); occupied.push(candidate); ids.set(candidate.id,candidate);
      if (row.goalID != null) {
        const existingGoalID=currentAssignments.get(row.item.id);
        if (knownGoals && !knownGoals.has(row.goalID)) {
          assignmentConflicts.set(row.item.id,{itemID:row.item.id,...optional("existingGoalID",existingGoalID),
            templateGoalID:row.goalID,reason:"missing-goal"});
        } else if (existingGoalID && existingGoalID!==row.goalID) {
          assignmentConflicts.set(row.item.id,{itemID:row.item.id,existingGoalID,
            templateGoalID:row.goalID,reason:"different-goal"});
        } else if (!existingGoalID) proposedAssignments.set(row.item.id,{itemID:row.item.id,goalID:row.goalID});
      }
    }
  }
  return {fingerprint:token,days,additions,skipped,assignments:[...proposedAssignments.values()],
    assignmentConflicts:[...assignmentConflicts.values()]};
}
export function isTemplatePreviewFresh(preview,input) {
  try {
    const current=previewTemplate(input);
    return typeof preview?.fingerprint==="string" && preview.fingerprint===current.fingerprint &&
      JSON.stringify(canonical(preview))===JSON.stringify(canonical(current));
  } catch {
    return false;
  }
}
