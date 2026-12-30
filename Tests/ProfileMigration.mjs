// Run with @electric-sql/pglite in an isolated in-memory database.
import {PGlite} from '@electric-sql/pglite'
import {readFileSync} from 'node:fs'
import assert from 'node:assert/strict'
const db = new PGlite()
const a='11111111-1111-4111-8111-111111111111', b='22222222-2222-4222-8222-222222222222'
await db.exec("create role anon; create role authenticated; create schema auth; create table auth.users(id uuid primary key); create function auth.uid() returns uuid language sql as $$select nullif(current_setting('app.uid',true),'')::uuid$$; insert into auth.users values ('"+a+"'),('"+b+"')")
await db.exec(readFileSync('account-service/telegram-broker/supabase/migrations/20261231010000_focuselle_profile.sql','utf8'))
const exchange = async (rev, data=null) => (await db.query('select public.focuselle_profile_v1($1,$2) as result',[rev,data && JSON.stringify(data)])).rows[0].result
const user = id => db.exec("set role authenticated; set app.uid='"+id+"'")
const value = {name:'Алексей', nickname:'sample'}
await db.exec('set role anon')
await assert.rejects(exchange(0))
await db.exec('set role authenticated')
await assert.rejects(exchange(0))
await user(a)
await assert.rejects(db.exec('select * from public.focuselle_profiles'))
for (const invalid of [{name:'x'.repeat(61)}, {nickname:'@a'}, {photo:'////'}, {user_id:b}, {photo:'x'.repeat(88000)}]) {
    await assert.rejects(exchange(0,{...value,...invalid}))
}
assert.equal((await exchange(0,value)).revision,1)
assert.equal((await exchange(0,value)).revision,1)
assert.deepEqual((await exchange(0,{...value,name:'stale'})).value,value)
await user(b)
assert.equal((await exchange(0)).revision,0)
assert.equal((await exchange(0,{...value,name:'Другой'})).revision,1)
await user(a)
assert.deepEqual((await exchange(1)).value,value)
assert.equal((await exchange(1,{name:'',nickname:''})).revision,2)
await db.close()
console.log('PASS isolated PostgreSQL: roles, isolation, validation, CAS, replay, reset, duplicate nickname')
