'use strict'
const test=require('node:test')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const path=require('node:path')
const express=require('express')
const {createAssetRouter}=require('../src/modules/farm/assets.routes')
const {openingBookValue,monthlyDepreciation,cappedRecovery}=require('../src/modules/farm/asset-accounting')
const root=path.join(__dirname,'../../..')

test('opening book value and depreciation preserve the residual floor',()=>{
 assert.equal(openingBookValue(30000,10000),20000)
 assert.equal(monthlyDepreciation({cost:30000,residual:5000,usefulLifeYears:5}),416.67)
 assert.equal(monthlyDepreciation({cost:30000,residual:29000,usefulLifeYears:5,method:'REDUCING_BALANCE',rate:12,bookValue:30000}),300)
 assert.equal(monthlyDepreciation({cost:30000,residual:29990,usefulLifeYears:5,method:'REDUCING_BALANCE',rate:12,bookValue:30000}),10)
 assert.equal(monthlyDepreciation({cost:30000,residual:5000,usefulLifeYears:5,method:'NONE'}),0)
 assert.throws(()=>openingBookValue(100,101),RangeError)
 assert.throws(()=>monthlyDepreciation({cost:100,residual:0,usefulLifeYears:0}),RangeError)
})

test('startup recovery calculates each method and caps at the remaining target',()=>{
 assert.equal(cappedRecovery({target:900,recovered:0,quantityKg:300,method:'PER_KG',rate:5}),900)
 assert.equal(cappedRecovery({target:1000,recovered:500,revenue:10000,method:'PERCENTAGE_OF_SALES',rate:5}),500)
 assert.equal(cappedRecovery({target:2000,recovered:0,fish:500,method:'PER_FISH',rate:2}),1000)
 assert.equal(cappedRecovery({target:1000,recovered:1000,fish:500,method:'PER_FISH',rate:2}),0)
})

function server(router){const app=express();app.use(express.json());app.use('/assets',router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}));const listener=app.listen(0);return new Promise(resolve=>listener.once('listening',()=>resolve({base:`http://127.0.0.1:${listener.address().port}`,close:()=>new Promise((done,reject)=>listener.close(error=>error?reject(error):done()))})))}

test('asset endpoints reject a missing authenticated session before processing requests',async()=>{
 const instance=await server(createAssetRouter({authenticate(_req,res){return res.status(401).json({success:false,message:'Authentication required.'})}}))
 try{const response=await fetch(`${instance.base}/assets`);assert.equal(response.status,401)}finally{await instance.close()}
})

test('asset API checks active farm permissions and validates inputs before RPC writes',async()=>{
 let rpcCalls=0
 const supabase={from(){return {select(){return this},eq(){return this},maybeSingle:async()=>({data:{farm_id:'farm',role:'WORKER',permissions:{'assets.read':true},farms:{status:'ACTIVE'}}})}},rpc:async()=>{rpcCalls++;return {data:{},error:null}}}
 const instance=await server(createAssetRouter({authenticate(req,_res,next){req.auth={user:{id:'staff'},supabase};next()}}))
 try{
  const forbidden=await fetch(`${instance.base}/assets`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({isExisting:false,name:'Generator',category:'Generators',cost:100,acquisitionDate:'2026-01-01',usefulLife:5,residual:0,method:'STRAIGHT_LINE',rate:null,condition:'Good',productionAsset:true,description:'',openingBookValue:null,cashPaid:0,replacesAssetId:null,idempotencyKey:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'})})
  assert.equal(forbidden.status,403,await forbidden.clone().text())
  assert.equal(rpcCalls,0)
  const invalid=await fetch(`${instance.base}/assets`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({isExisting:true,name:'Generator',category:'Generators',cost:100,acquisitionDate:'2026-01-01',usefulLife:5,residual:50,method:'STRAIGHT_LINE',rate:null,condition:'Good',productionAsset:true,description:'',openingBookValue:40,cashPaid:0,replacesAssetId:null,idempotencyKey:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'})})
  assert.equal(invalid.status,400)
  assert.equal(rpcCalls,0)
 }finally{await instance.close()}
})

test('assets migration is additive, farm-scoped and does not add replacement recovery',()=>{
 const migration=fs.readFileSync(path.join(root,'supabase/migrations/202701100001_assets_depreciation_startup_recovery.sql'),'utf8')
 for(const table of ['farm_fixed_assets','farm_asset_depreciation','farm_asset_depreciation_allocations','farm_asset_maintenance','farm_asset_disposals','startup_recovery_policies','startup_recovery_transactions'])assert.match(migration,new RegExp(`create table public\\.${table}\\b`))
 for(const rpc of ['register_farm_asset','post_farm_asset_depreciation','allocate_farm_asset_depreciation','record_farm_asset_maintenance','dispose_farm_asset','configure_startup_recovery','get_farm_assets'])assert.match(migration,new RegExp(`create(?: or replace)? function public\\.${rpc}\\b`))
 for(const table of ['farm_fixed_assets','farm_asset_depreciation','farm_asset_depreciation_allocations','farm_asset_setting_changes','farm_asset_maintenance','farm_asset_disposals','startup_recovery_policies','startup_recovery_policy_revisions','startup_recovery_transactions'])assert.match(migration,new RegExp(`alter table public\\.${table} enable row level security`))
 assert.match(migration,/revoke all on function public\.register_farm_asset/)
 assert.match(migration,/grant execute on function public\.register_farm_asset[^;]+to authenticated/)
 assert.match(migration,/notify pgrst,'reload schema'/)
 assert.match(migration,/private\.has_farm_permission\(fid,'assets\.write'\)/)
 assert.match(migration,/startup_recovery_contribution_sale_uidx/)
 assert.match(migration,/least\(round\(calculated,2\),cap\)/)
 assert.match(migration,/period>=date_trunc\('month',current_date\)::date/)
 assert.doesNotMatch(migration,/replacement_recovery|replacement_target|replacement_contribution/i)
 assert.doesNotMatch(migration,/\b(drop\s+table|truncate\s+|delete\s+from\s+public\.(farms|production_batches)|delete\s+from\s+auth\.users)\b/i)
})
