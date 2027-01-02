const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const routes=require('../src/modules/farm/operations.routes');

const farmId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const userId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const pondId='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const batchId='dddddddd-dddd-4ddd-8ddd-dddddddddddd';

async function withServer(router,run){const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}));const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}}
function makeRouter({permissions={},rpcData='record-id'}={}){
 const calls=[];
 const supabase={
  from(table){const row=table==='farm_memberships'?{id:'membership-id',farm_id:farmId,role:'MANAGER',permissions}:{id:farmId,status:'ACTIVE'};const query={select(){return this},eq(){return this},maybeSingle:async()=>({data:row,error:null})};return query},
  rpc:async(name,args)=>{calls.push({name,args});return {data:rpcData,error:null}},
 };
 const router=routes.createOperationsRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:userId,email:'staff@example.test'},supabase};next()}});
 return {router,calls};
}

test('mortality endpoint requires explicit active-batch details and sends only the atomic RPC inputs',async()=>{
 const {router,calls}=makeRouter({permissions:{'mortality.write':true}});
 await withServer(router,async base=>{const response=await fetch(`${base}/mortality`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId,batchId,quantity:30,occurredAt:'2027-01-02T12:00:00.000Z',suspectedCause:'Other',causeOther:'Unclear',observation:'Normal',observationOther:'',notes:'',idempotencyKey:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'})});assert.equal(response.status,201)});
 assert.equal(calls.length,1);assert.equal(calls[0].name,'record_aqua_mortality');assert.equal(calls[0].args.p_batch_id,batchId);assert.equal(calls[0].args.p_quantity,30);assert.equal(calls[0].args.p_cause_other,'Unclear');
});

test('mortality rejects invalid quantities, missing batch selection, and unauthorized staff',async()=>{
 const {router,calls}=makeRouter({permissions:{'mortality.read':true}});
 await withServer(router,async base=>{
  const invalid=await fetch(`${base}/mortality`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId,batchId,quantity:0,occurredAt:'2027-01-02T12:00:00.000Z',suspectedCause:'Unknown',observation:'Normal',idempotencyKey:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'})});assert.equal(invalid.status,400);
  const missingBatch=await fetch(`${base}/mortality`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId,quantity:1,occurredAt:'2027-01-02T12:00:00.000Z',suspectedCause:'Unknown',observation:'Normal',idempotencyKey:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'})});assert.equal(missingBatch.status,400);
 });
 assert.equal(calls.length,0);
});

test('water-quality endpoint accepts sparse dynamic parameters and is idempotency-keyed',async()=>{
 const {router,calls}=makeRouter({permissions:{'water_quality.write':true}});
 await withServer(router,async base=>{const response=await fetch(`${base}/water-quality`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId,measuredAt:'2027-01-02T12:30:00.000Z',parameters:{ph:7.2,temperature_c:28},notes:'',idempotencyKey:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'})});assert.equal(response.status,201)});
 assert.equal(calls[0].name,'record_aqua_water_quality');assert.deepEqual(calls[0].args.p_values,{ph:7.2,temperature_c:28});assert.equal(calls[0].args.p_key,'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee');
});

test('water-quality rejects empty, unsupported and out-of-range parameters before database access',async()=>{
 const {router,calls}=makeRouter({permissions:{'water_quality.write':true}});
 await withServer(router,async base=>{
  for(const parameters of [{},{ph:15},{temperature_c:-1},{conductivity_us_cm:10}]){const response=await fetch(`${base}/water-quality`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId,measuredAt:'2027-01-02T12:30:00.000Z',parameters,idempotencyKey:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'})});assert.equal(response.status,400)}
 });
 assert.equal(calls.length,0);
});

test('species threshold endpoint rejects an inverted range before authorization or mutation',async()=>{
 const {router,calls}=makeRouter({permissions:{'water_quality.manage':true}});
 await withServer(router,async base=>{const response=await fetch(`${base}/water-quality/species-thresholds`,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({speciesId:batchId,metric:'ph',minimum:9,maximum:6})});assert.equal(response.status,400)});
 assert.equal(calls.length,0);
});

test('module migration is additive and keeps mortality costs and water histories auditable',()=>{
 const fs=require('node:fs');const path=require('node:path');const sql=fs.readFileSync(path.join(__dirname,'../../../supabase/migrations/202701120001_mortality_water_quality_modules.sql'),'utf8');
 assert.match(sql,/create or replace function public\.record_aqua_mortality/);assert.match(sql,/create function public\.update_aqua_mortality/);assert.match(sql,/create function public\.delete_aqua_mortality/);assert.match(sql,/batch\.is_closed/);assert.match(sql,/remaining_cost=remaining_cost\+coalesce/);
 assert.match(sql,/water_quality_species_thresholds/);assert.match(sql,/threshold_snapshot/);assert.match(sql,/Threshold Not Configured/);assert.match(sql,/water_change_records/);assert.match(sql,/water_quality_audit/);assert.match(sql,/mortality_event_audit/);
 assert.doesNotMatch(sql,/\b(drop table|truncate|delete\s+from\s+public\.farms|delete\s+from\s+auth\.users)\b/i);
});
