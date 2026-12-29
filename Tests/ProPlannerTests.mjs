import assert from "node:assert/strict";
import fs from "node:fs";
import {makeProPlan, isProPlanFresh} from "../pwa/pro-planner.js";

const fixtures = JSON.parse(fs.readFileSync(new URL("./ProPlannerFixtures.json", import.meta.url), "utf8"));
const cases = Object.fromEntries(fixtures.map(f => [f.name, f]));
const len = b => b.endMinute - b.startMinute;
const activities = p => p.blocks.filter(b => b.kind === "activity");
const breaks = p => p.blocks.filter(b => b.kind === "break");
const candidateIDs = p => activities(p).map(b => b.candidateID);
function verifyInvariants(input, proposal) {
  const {blocks} = proposal;
  assert(proposal.plannedMinutes >= 0 && proposal.restMinutes >= 0 && proposal.remainingFreeMinutes >= 0);
  assert.equal(proposal.plannedMinutes, activities(proposal).reduce((s, b) => s + len(b), 0));
  assert.equal(proposal.restMinutes, breaks(proposal).reduce((s, b) => s + len(b), 0));
  assert.equal(proposal.freeMinutes, proposal.plannedMinutes + proposal.restMinutes + proposal.remainingFreeMinutes);
  if (input.budgetMinutes != null) assert(proposal.freeMinutes <= input.budgetMinutes);
  const byCandidate = new Map();
  for (let i = 0; i < blocks.length; i++) {
    const b = blocks[i];
    assert(b.startMinute >= input.nowMinute && b.endMinute <= input.endMinute && len(b) > 0);
    assert(Number.isInteger(b.startMinute) && Number.isInteger(b.endMinute));
    if (i > 0) assert(b.startMinute >= blocks[i-1].endMinute);
    assert((input.fixed ?? []).every(f => b.endMinute <= f.startMinute || b.startMinute >= f.endMinute));
    // Windows can overlap/touch; verify actual available minute coverage.
    if (input.windows) for (let minute=b.startMinute; minute<b.endMinute; minute++) {
      assert(input.windows.some(w=>minute>=w.startMinute&&minute<w.endMinute));
    }
    if (b.kind === "activity") {
      const c = input.candidates.find(c => c.id === b.candidateID);
      assert(c && (!c.status || c.status === "pending"));
      assert(!(input.fixed ?? []).some(f => (f.candidateID ?? f.id) === c.id));
      const prev = byCandidate.get(c.id) ?? 0;
      assert(c.splittable || prev === 0);
      byCandidate.set(c.id, prev + len(b));
      assert(byCandidate.get(c.id) <= c.minutes);
    } else {
      assert.equal(b.kind, "break");
      assert(i>0 && i<blocks.length-1, "No solitary or trailing break");
      assert.equal(blocks[i+1].kind, "activity");
      assert.equal(blocks[i+1].startMinute, b.endMinute);
    }
  }
  for (const g of proposal.goalProgress) {
    const got = activities(proposal).filter(b => b.goalID === g.goalID).reduce((sum,b)=>sum+len(b),0);
    assert.equal(g.proposedMinutes, got);
    assert.equal(g.remainingMinutes, Math.max(0,g.targetTodayMinutes-g.fixedMinutes-g.proposedMinutes));
  }
}
for (const {name,input,expected} of fixtures) {
  const snapshot = JSON.stringify(input);
  const got=makeProPlan(input);
  assert.deepEqual(got,expected,name);
  assert.equal(JSON.stringify(input),snapshot,"No input mutation");
  verifyInvariants(input,got);
  assert.equal(isProPlanFresh(got,input),got.errors.length===0);
}
const actual=name=>makeProPlan(cases[name].input);
const normal=actual("everyday");
assert.equal(normal.plannedMinutes,105);
assert.equal(normal.restMinutes,10);
assert.equal(normal.goalProgress.find(g=>g.goalID==="m").proposedMinutes,60);
assert.equal(normal.goalProgress.find(g=>g.goalID==="e").proposedMinutes,30);
assert(candidateIDs(normal).includes("b"), "The smaller independent activity fits after both goals.");
assert.deepEqual(candidateIDs(actual("scarcity")),["urgent"], "Short early gap must not burn the deadline budget.");
const overlap=actual("overlap");
assert.equal(overlap.freeMinutes,90);
assert.equal(overlap.goalProgress.find(g=>g.goalID==="g1").fixedMinutes,60);
assert.equal(overlap.goalProgress.find(g=>g.goalID==="g2").fixedMinutes,30, "An overlapping commitment cannot count the same minutes twice.");
assert(candidateIDs(overlap).every(id=>id!=="done"&&id!=="live"&&id!=="already"));
assert.deepEqual(candidateIDs(actual("met")),["new"]);
assert.equal(actual("met").deferred[0].reason,"goal-met");
assert.deepEqual(candidateIDs(actual("optional")),["a"]);
assert.deepEqual(candidateIDs(actual("energy")),["b"]);
assert(!actual("optional").blocks.some(b=>b.reasons.includes("energy-fit")));
assert.deepEqual(candidateIDs(actual("priorityHistory")),["a"]);
assert(actual("priorityHistory").blocks[0].reasons.includes("history-achievable"));
assert.deepEqual(actual("invalid").blocks,[]);
assert.equal(actual("invalid").errors[0],"invalid-fixed");
assert.equal(actual("empty").freeMinutes,0);
assert.deepEqual(candidateIDs(actual("deadlineAfterGoalMet")),["a"], "A concrete due-today task is not made optional by a completed weekly target.");
assert.deepEqual(candidateIDs(actual("goalCoveredByFixed")),["b"]);
assert(!isProPlanFresh(normal,cases.replan.input));
const input=cases.everyday.input;
const reorder={...input,candidates:[...input.candidates].reverse(),goals:[...input.goals].reverse()};
assert(isProPlanFresh(normal,reorder), "Equivalent ordering must not invalidate a proposal");
for(const change of [
 {...input,nowMinute:541},
 {...input,budgetMinutes:119},
 {...input,fixed:[{id:"new-fixed",startMinute:550,endMinute:560}]},
 {...input,goals:input.goals.map(g=>g.id==="m"?{...g,completedMinutes:g.completedMinutes+5}:g)},
 {...input,candidates:input.candidates.map(c=>c.id==="m1"?{...c,status:"completed"}:c)},
]) assert(!isProPlanFresh(normal,change));
assert.deepEqual(makeProPlan({nowMinute:540,endMinute:600,budgetMinutes:-1,candidates:[{id:"a",minutes:20}]}).errors,["invalid-budget"]);
assert.equal(makeProPlan({nowMinute:540,endMinute:600,fixed:[{id:"f",startMinute:550,endMinute:540}],candidates:[{id:"a",minutes:20}]}).blocks.length,0);
assert.equal(makeProPlan({nowMinute:540,endMinute:600,candidates:[{id:"a",minutes:20},{id:"a",minutes:30}]}).blocks.length,0);
assert.equal(makeProPlan({nowMinute:540,endMinute:600,windows:[],candidates:[{id:"a",minutes:20}]}).blocks.length,0);

// Deterministic randomized scenarios exercise clipping, overlapping commitments,
// variable estimates, budgets, and stale user-provided goal links.
let seed=0x9e3779b9;
function rand(max) {seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed%max;}
for(let i=0;i<500;i++){
 const nowMinute=rand(1000),endMinute=Math.min(1440,nowMinute+1+rand(450));
 const range = () => {const startMinute=rand(1439);return{startMinute,endMinute:startMinute+1+rand(1440-startMinute)};};
 const fixed=Array.from({length:rand(7)},(_,k)=>({id:"f"+k,...range(),goalID:"g"+rand(4)}));
 const goals=Array.from({length:3},(_,k)=>({id:"g"+k,title:"Goal",targetMinutes:rand(600),completedMinutes:rand(300),daysRemaining:1+rand(7),priority:1+rand(3)}));
 const candidates=Array.from({length:1+rand(25)},(_,k)=>({id:"c"+k,title:"Task",minutes:1+rand(130),goalID:"g"+rand(4),priority:1+rand(3),splittable:rand(2)===1,status:rand(7)===0?"completed":"pending"}));
 const input={nowMinute,endMinute,budgetMinutes:rand(400),windows:Array.from({length:1+rand(5)},range),fixed,goals,candidates};
 const p=makeProPlan(input);
 assert.equal(p.errors.length,0);
 verifyInvariants(input,p);
 assert(isProPlanFresh(p,input));
 assert.deepEqual(p,makeProPlan(input));
}
console.log("PASS ProPlanner: 12 parity fixtures, stale/replan, input validation, 500 randomized invariants");
