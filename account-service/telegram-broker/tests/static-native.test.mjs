import assert from 'node:assert/strict';
import {test} from 'node:test';
import vm from 'node:vm';
import fs from 'node:fs';
const html=fs.readFileSync(new URL('../static/telegram-login.html',import.meta.url),'utf8');
const script=html.match(/<script>([\s\S]*?)<\/script>/)[1];
const start='a'.repeat(43), pin='01234567';
function execute(values){
  const nodes=Object.fromEntries(['status','pairing','pin','copy','open','instructions'].map(k=>[k,{hidden:k==='pairing',textContent:'',href:'',listeners:{},addEventListener(n,fn){this.listeners[n]=fn},removeAttribute(n){delete this[n]}}]));
  let cleared=false, requests=0, expire;
  vm.runInNewContext(script,{URLSearchParams,URL,location:{hash:'#'+new URLSearchParams(values),pathname:'/telegram-login.html'},history:{replaceState(a,b,path){assert.equal(path,'/telegram-login.html');cleared=true}},document:{getElementById(k){return nodes[k]}},navigator:{clipboard:{writeText(){return Promise.resolve()}}},fetch(){requests++;throw Error('unexpected network in native mode')},setTimeout(fn,t){expire=fn;assert.equal(t,300000)}});
  return {nodes,cleared,requests,expire};
}
test('native presentation mode never polls, removes fragment, shows code and exact bot',()=>{
 const r=execute({mode:'native',start,pin,bot:'focuselle_bot'});
 assert.equal(r.cleared,true);assert.equal(r.requests,0);assert.equal(r.nodes.pairing.hidden,false);assert.equal(r.nodes.pin.textContent,pin);assert.equal(r.nodes.open.href,'https://t.me/focuselle_bot?start='+start);assert.match(r.nodes.instructions.textContent,/возвращаться сюда не нужно/);
 r.nodes.open.listeners.click();assert.match(r.nodes.status.textContent,/Focuselle ожидает/);r.expire();assert.equal(r.nodes.pairing.hidden,true);assert.equal(r.nodes.pin.textContent,'');assert.equal(r.nodes.open.href,undefined);
});
test('native presentation rejects extra capabilities, invalid bot, invalid PIN, invalid start',()=>{
 for(const extra of [{browser:'b'.repeat(43)},{csrf:'c'.repeat(64)},{bot:'another_bot'},{pin:'123'},{start:'short'}]){
  const r=execute({mode:'native',start,pin,bot:'focuselle_bot',...extra});assert.equal(r.cleared,true);assert.equal(r.nodes.pairing.hidden,true);assert.equal(r.requests,0);assert.match(r.nodes.status.textContent,/недействителен/);
 }
});
