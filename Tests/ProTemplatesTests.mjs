import assert from "node:assert/strict";
import {captureTemplate,previewTemplate,isTemplatePreviewFresh,templateDay} from "../pwa/pro-templates.js";

const work={id:"edit",name:"Монтаж",category:"work",minutes:60,energy:1,resource:"none"};
const study={id:"learn",name:"Учёба",category:"study",minutes:45,energy:2,resource:"none"};
const rest={id:"rest",name:"Перерыв",category:"rest",minutes:15,energy:0,resource:"none"};
const walk={id:"walk",name:"Прогулка",category:"rest",minutes:30,energy:0,resource:"none"};
const goals={edit:"goal-edit",learn:"goal-learn",walk:"goal-rest"};
const source=[
  {id:"s1",item:work,date:"Mon Dec 28 2026",time:"09:00"},
  {id:"s2",item:study,date:"Mon Dec 28 2026",time:"10:00",done:true},
  {id:"s3",item:rest,date:"Mon Dec 28 2026",time:"11:30"},
  {id:"s4",item:walk,date:"Mon Dec 28 2026",time:""},
  {id:"s5",item:study,date:"Tue Dec 29 2026",time:"13:00"},
];
const template=captureTemplate({id:"tpl-study",name:"  Рабочий день ",day:"Mon Dec 28 2026",plans:source,
  activePlanID:"s3",goalAssignments:goals});
assert.deepEqual(template,{id:"tpl-study",name:"Рабочий день",items:[
  {item:work,startMinute:540,goalID:"goal-edit"},{item:walk,goalID:"goal-rest"}
]});
assert.equal(source.length,5);
assert.notEqual(template.items[0].item,work);
assert.throws(()=>captureTemplate({id:"t",name:"x",day:"2026-12-27",plans:source}));
assert.equal(templateDay("2026-02-28"),"2026-02-28");
assert.equal(templateDay("Tue Feb 29 2028"),"2028-02-29");
assert.throws(()=>templateDay("2027-02-29"));
assert.throws(()=>templateDay("Mon Feb 29 2028"));
assert.throws(()=>templateDay("2026-1-01"));

const patterned={id:"pattern1",name:"Работа и отдых",items:[
  {item:work,startMinute:540,goalID:"goal-edit"},
  {item:study,startMinute:610,goalID:"goal-learn"},
  {item:rest,startMinute:650}, // overlaps study when that is accepted
  {item:walk,goalID:"goal-rest"},
  {item:rest,startMinute:1370}, // outside e.g. 21:00
  {item:work,startMinute:540,goalID:"goal-edit"}, // exact duplicate
]};
const existing=[
  {id:"existing-a",item:{...study,minutes:20},day:"2026-12-29",startMinute:555},
  {id:"existing-b",item:{...walk},day:"2027-01-05"},
  {id:"existing-done",item:{...rest,minutes:15},day:"2027-01-05",startMinute:625,completedAt:1799140000},
];
const input={template:patterned,startDay:"Tue Dec 29 2026",weeks:2,plans:existing,endMinute:1260,
  activePlanID:"existing-a",goalAssignments:{learn:"existing-goal"},goalIDs:["goal-edit","goal-learn","goal-rest"]};
const before=JSON.stringify(input), preview=previewTemplate(input);
assert.deepEqual(preview.days,["2026-12-29","2027-01-05"]);
assert.equal(preview.additions.length,4);
assert.deepEqual(preview.additions.map(p=>[p.day,p.item.id,p.startMinute]),[
 ["2026-12-29","learn",610],["2026-12-29","walk",undefined],
 ["2027-01-05","edit",540],["2027-01-05","rest",650],
]);
assert.equal(preview.skipped.length,8);
assert(preview.skipped.some(v=>v.reason==="overlap"&&v.conflictingPlanID==="existing-a"));
assert(preview.skipped.some(v=>v.reason==="overlap"&&v.conflictingPlanID==="existing-done"));
assert(preview.skipped.some(v=>v.reason==="duplicate"&&v.conflictingPlanID==="existing-b"));
assert.equal(preview.skipped.filter(v=>v.reason==="outside-day").length,2);
assert.deepEqual(preview.assignments,[{itemID:"walk",goalID:"goal-rest"},{itemID:"edit",goalID:"goal-edit"}]);
assert.deepEqual(preview.assignmentConflicts,[{itemID:"learn",existingGoalID:"existing-goal",templateGoalID:"goal-learn",reason:"different-goal"}]);
assert.equal(JSON.stringify(input),before,"preview must not change input");
assert(isTemplatePreviewFresh(preview,input));
assert(isTemplatePreviewFresh(preview,{...input,plans:[...existing].reverse(),goalIDs:[...input.goalIDs].reverse()}));
assert(!isTemplatePreviewFresh(preview,{...input,weeks:1}));
assert(!isTemplatePreviewFresh(preview,{...input,endMinute:1200}));
assert(!isTemplatePreviewFresh(preview,{...input,plans:[...existing,{id:"new",item:work,day:"2026-12-29"}]}));
assert(!isTemplatePreviewFresh(preview,{...input,goalAssignments:{learn:"different"}}));

const applied=previewTemplate({...input,plans:[...existing,...preview.additions]});
assert.equal(applied.additions.length,0,"repeated apply may not duplicate existing slots");
assert.equal(applied.assignments.length,0);
assert.notEqual(preview.fingerprint,applied.fingerprint);
assert.equal(new Set(preview.additions.map(p=>p.id)).size,preview.additions.length);
assert.equal(previewTemplate(input).additions[0].id,preview.additions[0].id);
assert(/^tpl-[a-f0-9]{16}$/.test(preview.additions[0].id));

// Same stable record ID must not be reused for an unrelated day or activity.
const first=preview.additions[0];
const collision=previewTemplate({...input,plans:[...existing,{...first,day:"2026-12-30"}]});
assert(collision.skipped.some(s=>s.reason==="id-conflict"&&s.conflictingPlanID===first.id));
assert(!collision.additions.some(p=>p.id===first.id));

const missing=previewTemplate({template,startDay:"2027-01-03",plans:[],goalIDs:[]});
assert.equal(missing.additions.length,2);
assert.equal(missing.assignments.length,0);
assert.equal(missing.assignmentConflicts.length,2);
assert(missing.assignmentConflicts.every(c=>c.reason==="missing-goal"));
const relative=previewTemplate({template,startDay:"2027-03-07",weeks:3,plans:[]});
assert.deepEqual(relative.days,["2027-03-07","2027-03-14","2027-03-21"]);
assert.throws(()=>previewTemplate({template,startDay:"2026-12-29",weeks:0,plans:[]}));
assert.throws(()=>previewTemplate({template,startDay:"2026-12-29",weeks:13,plans:[]}));
assert.throws(()=>previewTemplate({template:{...template,items:[{item:work,startMinute:1440}]},startDay:"2026-12-29",plans:[]}));
assert.throws(()=>previewTemplate({template,startDay:"2026-12-29",plans:[source[0],source[0]]}));
assert.throws(()=>previewTemplate({template:{...template,items:[{item:work,goalID:"a"},{item:work,goalID:"b"}]},startDay:"2026-12-29",plans:[]}));

// Distinct templates for the same slot cannot create duplicate activities,
// and existing flexible tasks are not implicitly moved into a timed slot.
const flexible=previewTemplate({template:{id:"counter",name:"Pattern",items:[{item:walk,startMinute:0}]},
  startDay:"2027-01-05",plans:[existing[1]]});
assert.equal(flexible.additions.length,1);
const duplicate=previewTemplate({template:{id:"other",name:"Other",items:[{item:walk}]},
  startDay:"2027-01-05",plans:[existing[1]]});
assert.equal(duplicate.additions.length,0);
assert.equal(duplicate.skipped[0].reason,"duplicate");

// Deterministic property coverage: every proposal must preserve all existing
// rows, never overlap a timed row and be idempotent when its additions exist.
let seed=71933; const random=(max)=>((seed=(seed*1664525+1013904223)>>>0)%max);
for(let trial=0;trial<100;trial++){
  const pool=[work,study,rest,walk];
  const rows=Array.from({length:6},(_,i)=>({id:"base-"+i,item:pool[random(pool.length)],
    day:"2026-12-29",startMinute:random(2)?random(960):undefined,completedAt:random(3)===0?1790000000:null}));
  const input={template:{id:"random-"+trial,name:"Trial",items:Array.from({length:10},()=>({
    item:pool[random(pool.length)],startMinute:random(2)?random(960):undefined
  }))},startDay:"2026-12-29",weeks:3,plans:rows,endMinute:1200};
  const serialized=JSON.stringify(input), result=previewTemplate(input);
  const occupied=[...rows];
  for(const row of result.additions){
    assert(!occupied.some(p=>p.day===row.day&&p.item.id===row.item.id&&p.startMinute===row.startMinute));
    if(row.startMinute!=null){
      assert(row.startMinute+row.item.minutes<=input.endMinute);
      assert(!occupied.some(p=>p.day===row.day&&p.startMinute!=null&&p.startMinute<row.startMinute+row.item.minutes&&row.startMinute<p.startMinute+p.item.minutes));
    }
    occupied.push(row);
  }
  assert.equal(previewTemplate({...input,plans:occupied}).additions.length,0);
  assert.equal(JSON.stringify(input),serialized);
  if(result.additions.length){
    const edited=structuredClone(result);edited.additions[0].item.name="Modified preview";
    assert(!isTemplatePreviewFresh(edited,input));
  }
}

console.log("PASS template capture, strict dates, weekly DST-safe dates, flexible items, overlap, idempotence, stable IDs, goal conflicts, stale preview and input preservation");
