import test from "node:test";
import assert from "node:assert/strict";
import { buildProAnalytics, analyticsForPWA } from "../pwa/pro-analytics.js";

const minute = 60_000;
const ts = (d, min) => +new Date(d+"T00:00:00Z") + min*minute;
const span = (day, from, to) => ({day,start:ts(day,from),end:ts(day,to)});
const near = (a,b) => assert.ok(Math.abs(a-b)<1e-6, `${a} != ${b}`);
const date = "2026-12-10";
const goals = [
  {id:"g1",title:"Development",targetMinutes:60,period:"day"},
  {id:"g2",title:"Design",targetMinutes:180,period:"week"}
];
const currentDate = new Date("2026-12-12T12:00:00Z");
const currentOptions = {endingAt:currentDate,currentDate,days:7,timeZone:"UTC"};

test("empty and missing comparison never invent recorded time or completion",()=>{
  const r=buildProAnalytics({...currentOptions,goals});
  assert.equal(r.hasData,false);
  assert.equal(r.current.actualMinutes,0);
  assert.equal(r.current.completionRate,null);
  assert.equal(r.changePercent,null);
  assert.deepEqual(r.days.map(d=>d.day),["2026-12-06","2026-12-07","2026-12-08","2026-12-09","2026-12-10","2026-12-11","2026-12-12"]);
  assert.equal(r.includesPartialDay,true);
  assert.ok(r.days.every(d=>!d.hasRecords));
  assert.equal(r.goals[0].targetMinutes,420);
  assert.equal(r.goals[1].targetMinutes,180);
  assert.equal(r.goals[1].targetBasis,"currentRate");
  assert.deepEqual(r.productiveDays,[]);
  assert.deepEqual(r.observations,[]);
});

test("plan/fact, cross-device exact overlap, manual duration, passive goal-only time and weekly trend",()=>{
  const plans=[
    {id:"p1",day:date,minutes:60,completed:true},
    {id:"p2",day:"2026-12-11",minutes:45,completed:false},
    {id:"p3",day:date,minutes:15,completed:true},
    {id:"p4",day:"2026-12-12",minutes:30,completed:false},
  ];
  const entry={id:"a",day:date,planID:"p1",goalID:"g1",goalSource:"explicit",spans:[span(date,540,600)]};
  const r=buildProAnalytics({...currentOptions,plans,goals,entries:[
    entry,entry, // duplicate records with same stable ID
    {id:"b",day:date,planID:"p1",goalID:"g1",goalSource:"explicit",focus:true,spans:[span(date,570,630)]},
    {id:"m",day:date,manual:true,scalarMinutes:20,goalID:"g1",goalSource:"explicit"},
    {id:"p",day:date,passive:true,goalID:"g2",spans:[span(date,585,660)]},
    {id:"c",day:date,spans:[span(date,660,670)]},
    {id:"prev",day:"2026-12-02",manual:true,scalarMinutes:60,goalID:"g1",goalSource:"explicit"},
  ]});
  assert.equal(r.current.actualMinutes,120);
  assert.equal(r.current.plannedActualMinutes,90);
  assert.equal(r.current.unplannedMinutes,30);
  assert.equal(r.current.plannedMinutes,150);
  assert.equal(r.current.manualMinutes,20);
  assert.equal(r.current.focusMinutes,60);
  assert.equal(r.current.overlapMinutes,30);
  assert.equal(r.current.unplacedMinutes,20);
  assert.equal(r.current.completedPlans,2);
  assert.equal(r.current.totalPlans,4);
  assert.equal(r.current.completionRate,50);
  assert.equal(r.current.recordCount,4);
  assert.equal(r.current.activeDays,1);
  assert.equal(r.previous.actualMinutes,60);
  assert.equal(r.changePercent,100);
  assert.equal(r.goals[0].actualMinutes,110);
  assert.equal(r.goals[0].previousActualMinutes,60);
  assert.equal(r.goals[0].activeDays,1);
  assert.equal(r.goals[1].actualMinutes,30);
  assert.equal(r.goals[1].automaticMinutes,30);
  assert.equal(r.productiveDays[0].day,date);
  assert.equal(r.productiveDays[0].actualMinutes,120);
  assert.deepEqual(r.observations.find(o=>o.code==="uncompletedPastPlans"),{code:"uncompletedPastPlans",count:1,minutes:45});
  assert.deepEqual(r.observations.find(o=>o.code==="completedWithoutTime"),{code:"completedWithoutTime",count:1,minutes:15});
  assert.deepEqual(r.observations.find(o=>o.code==="unplannedTime"),{code:"unplannedTime",count:2,minutes:30});
});

test("overlapping different explicit goal records do not award the overlap to both or choose arbitrarily",()=>{
  const r=buildProAnalytics({...currentOptions,goals,entries:[
    {id:"1",day:date,focus:true,goalID:"g1",goalSource:"explicit",spans:[span(date,60,120)]},
    {id:"2",day:date,goalID:"g2",goalSource:"explicit",spans:[span(date,90,150)]},
    {id:"automatic",day:date,goalID:"g2",passive:true,spans:[span(date,90,120)]}
  ]});
  assert.equal(r.current.actualMinutes,90);
  assert.equal(r.goals[0].actualMinutes,30);
  assert.equal(r.goals[1].actualMinutes,30);
  assert.equal(r.current.ambiguousGoalMinutes,30);
  assert.equal(r.current.overlapMinutes,30);
});

test("current date unfinished plan is not labeled missed, zero-time completion is honest",()=>{
  const r=buildProAnalytics({...currentOptions,plans:[
    {id:"today",day:"2026-12-12",minutes:25,completed:false},
    {id:"logged",day:date,minutes:10,completed:true}
  ],entries:[
    {id:"zero",day:date,planID:"logged",manual:true,scalarMinutes:0},
    {id:"old",day:"2026-12-03",scalarMinutes:45}
  ]});
  assert.equal(r.current.actualMinutes,0);
  assert.equal(r.current.completedPlans,1);
  assert.equal(r.current.completionRate,50);
  assert.equal(r.current.recordCount,1);
  assert.equal(r.days.find(d=>d.day===date).hasRecords,true);
  assert.equal(r.changePercent,-100);
  assert.ok(!r.observations.some(o=>o.code==="uncompletedPastPlans"));
  assert.ok(r.observations.some(o=>o.code==="completedWithoutTime"));
  assert.ok(!r.observations.some(o=>o.code==="unplannedTime"));
  const missing=buildProAnalytics({...currentOptions,entries:[{id:"old",day:"2026-12-03",scalarMinutes:45}]});
  assert.equal(missing.changePercent,null);
});

test("PWA adapter preserves synced native source-local day across timezone and DST",()=>{
  // March 7 23:30 EST to March 8 03:30 EDT: three real hours, not four.
  const start=+new Date("2026-03-08T04:30:00Z"),end=+new Date("2026-03-08T07:30:00Z");
  const raw={id:"native",startedAt:start/1000,endedAt:end/1000,focusSeconds:10800,localDay:"2026-03-07",
    timeZoneID:"America/New_York",focusSpans:[{start:start/1000,end:end/1000}],goalID:"g"};
  const state={plans:[{id:"p",date:"Sat Mar 07 2026",item:{minutes:30},done:true}],
    goals:[{cloudID:"g",cloudTitle:"Goal",cloudPeriod:"day",target:60,item:{id:"cloud-goal-g"},cloudSynthetic:true}],
    history:[{id:"native",start,elapsed:end-start,focus:true,planID:"p",cloudPayload:JSON.stringify(raw)}]};
  const before=JSON.stringify(state);
  const r=analyticsForPWA(state,{endingAt:"2026-03-08",currentDate:"2026-03-09",days:2,timeZone:"Europe/Moscow"});
  assert.equal(JSON.stringify(state),before);
  assert.equal(r.current.actualMinutes,180);
  assert.equal(r.days[0].actualMinutes,30);
  assert.equal(r.days[1].actualMinutes,150);
  assert.equal(r.days[0].plannedMinutes,30);
  assert.equal(r.goals[0].actualMinutes,180);
  assert.equal(r.current.unplacedMinutes,0);
  // Simultaneous records labelled different local days still count once.
  const clone=structuredClone(state);
  clone.history.push({id:"native-other",start,elapsed:end-start,focus:true,cloudPayload:JSON.stringify({...raw,id:"native-other",localDay:"2026-03-08",timeZoneID:"Europe/Moscow"})});
  const rr=analyticsForPWA(clone,{endingAt:"2026-03-08",currentDate:"2026-03-09",days:2,timeZone:"Europe/Moscow"});
  assert.equal(rr.current.actualMinutes,180);
  assert.equal(rr.current.overlapMinutes,180);
  assert.equal(rr.current.ambiguousCalendarMinutes,30);
});

test("PWA mirror deduplication, explicit historical goal wins over current link, manual legacy data disclosed",()=>{
  const item={id:"work",minutes:25,name:"Work"};
  const start=ts(date,600);
  const state={
    plans:[{id:"p",date:"Thu Dec 10 2026",item,done:true,actual:25}],
    goals:[
      {cloudID:"old",cloudTitle:"Old",target:45,cloudSynthetic:true,item:{id:"cloud-goal-old"}},
      {cloudID:"new",cloudTitle:"New",target:45,cloudLinks:["work"],item},
    ],
    history:[
      {id:"d",item,start,elapsed:25*minute,manual:true,planID:"p",goalID:"old"},
      {id:"manual-activity-d",item,start,elapsed:25*minute,focus:true,goalID:"old"},
      {id:"old-focus",item,start:start+60*minute,elapsed:10*minute,focus:true},
    ],
  };
  const r=analyticsForPWA(state,{...currentOptions});
  assert.equal(r.current.actualMinutes,35);
  assert.equal(r.current.manualMinutes,25);
  assert.equal(r.current.plannedActualMinutes,25);
  assert.equal(r.current.unplacedMinutes,35);
  assert.equal(r.goals.find(g=>g.id==="old").actualMinutes,25);
  assert.equal(r.goals.find(g=>g.id==="new").actualMinutes,10);
  assert.equal(r.current.fallbackGoalMinutes,10);
  assert.ok(r.observations.some(o=>o.code==="currentGoalLinks"));
});
