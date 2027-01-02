'use strict'
const test=require('node:test')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const path=require('node:path')
const express=require('express')
const {createEquipmentRouter}=require('../src/modules/farm/equipment.routes')
const {createHarvestSalesRouter}=require('../src/modules/farm/harvest-sales.routes')
const root=path.join(__dirname,'../../..')

async function server(router){const app=express();app.use(express.json());app.use('/equipment',router);app.use('/farm',createHarvestSalesRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:'user'},supabase:req.app.locals.client};next()}}));app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}));const listener=app.listen(0);await new Promise(resolve=>listener.once('listening',resolve));return {base:`http://127.0.0.1:${listener.address().port}`,close:()=>new Promise(resolve=>listener.close(resolve))}}
function memberClient(permission='equipment.write'){let calls=[];const supabase={from(name){return {select(){return this},eq(){return this},maybeSingle:async()=>({data:{farm_id:'farm',role:'WORKER',permissions:{[permission]:true,'assets.read':true,'cash_transactions.write':true,'harvest.write':true,'harvest.read':true,'sales.write':true,'sales.read':true},farms:{status:'ACTIVE'}}})}},rpc:async(name,args)=>{calls.push({name,args});return {data:'record-id',error:null}}};return {supabase,calls}}

test('equipment registration links the selected existing asset through its operational RPC',async()=>{
 const client=memberClient(),instance=await server(createEquipmentRouter({authenticate(req,_res,next){req.auth={user:{id:'user'},supabase:client.supabase};next()}}))
 try{const response=await fetch(`${instance.base}/equipment`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({assetId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',name:'Pump',category:'Water Pumps',customCategory:'',locationType:'FARM',pondId:null,status:'Operational',installedAt:null,nextMaintenanceAt:null,notes:''})});assert.equal(response.status,201);assert.equal(client.calls[0].name,'set_aqua_equipment');assert.equal(client.calls[0].args.p_asset_id,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')}finally{await instance.close()}
})

test('paid equipment maintenance uses the combined maintenance and cash RPC',async()=>{
 const client=memberClient(),instance=await server(createEquipmentRouter({authenticate(req,_res,next){req.auth={user:{id:'user'},supabase:client.supabase};next()}}))
 try{const response=await fetch(`${instance.base}/equipment/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/maintenance`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({date:'2027-01-01',maintenanceType:'Repair',description:'Pump repair',cost:300,productionExpense:100,paymentStatus:'PAID',nextMaintenanceDate:null,technician:'',notes:'',idempotencyKey:'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'})});assert.equal(response.status,201);assert.equal(client.calls[0].name,'record_aqua_equipment_maintenance_with_cash')}finally{await instance.close()}
})

test('harvest requires actual positive weight and calls the batch-resolving transactional RPC',async()=>{
 const client=memberClient('harvest.write'),instance=await server(createEquipmentRouter({authenticate(_req,_res,next){next()}}));await instance.close()
 const app=express();app.use(express.json());app.use('/farm',createHarvestSalesRouter({authenticate(req,_res,next){req.auth={user:{id:'user'},supabase:client.supabase};next()}}));const listener=app.listen(0);await new Promise(resolve=>listener.once('listening',resolve));
 try{const base=`http://127.0.0.1:${listener.address().port}`;const bad=await fetch(`${base}/farm/harvest`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',quantity:5,harvestedAt:'2027-01-01T12:00:00.000Z',totalWeightKg:0,harvestType:'Partial',notes:'',idempotencyKey:'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'})});assert.equal(bad.status,400);assert.equal(client.calls.length,0);const ok=await fetch(`${base}/farm/harvest`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pondId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',quantity:5,harvestedAt:'2027-01-01T12:00:00.000Z',totalWeightKg:4,harvestType:'Partial',notes:'',idempotencyKey:'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'})});assert.equal(ok.status,201);assert.equal(client.calls[0].name,'record_aqua_harvest');assert.equal(client.calls[0].args.p_total_weight_kg,4)}finally{await new Promise(resolve=>listener.close(resolve))}
})

test('sale input requires at least one traceable harvest allocation and positive unit price',async()=>{
 const client=memberClient('sales.write'),app=express();app.use(express.json());app.use('/farm',createHarvestSalesRouter({authenticate(req,_res,next){req.auth={user:{id:'user'},supabase:client.supabase};next()}}));const listener=app.listen(0);await new Promise(resolve=>listener.once('listening',resolve));
 try{const base=`http://127.0.0.1:${listener.address().port}`;const response=await fetch(`${base}/farm/sales`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({soldAt:'2027-01-01',customerId:null,pricePerKg:0,notes:'',lines:[],idempotencyKey:'cccccccc-cccc-4ccc-8ccc-cccccccccccc'})});assert.equal(response.status,400);assert.equal(client.calls.length,0)}finally{await new Promise(resolve=>listener.close(resolve))}
})

test('equipment, harvest and sales migration is additive and keeps stock and payment operations transactional',()=>{
 const sql=fs.readFileSync(path.join(root,'supabase/migrations/202701130001_equipment_harvest_sales.sql'),'utf8')
 for(const table of ['farm_equipment','equipment_maintenance_records','farm_customers','harvested_stock','farm_sales','farm_sale_allocations','farm_sale_payments','farm_sale_stock_movements'])assert.match(sql,new RegExp(`create table public\\.${table}\\b`))
 for(const fn of ['record_aqua_harvest','record_aqua_sale','post_aqua_sale_payment','reverse_aqua_sale','record_aqua_equipment_maintenance'])assert.match(sql,new RegExp(`create function public\\.${fn}\\b`))
 assert.match(sql,/record_costed_harvest\(/);assert.match(sql,/for update of h/);assert.match(sql,/SALE_PAYMENT/);assert.match(sql,/farm_fixed_assets/);assert.doesNotMatch(sql,/drop table|truncate\s|delete\s+from\s+public\.farm_sales/i)
})
