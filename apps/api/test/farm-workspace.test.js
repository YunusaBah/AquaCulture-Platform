const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const farmRoutes=require('../src/modules/farm/farm.routes');
const operationsRoutes=require('../src/modules/farm/operations.routes');

const farmId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const userId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

function fakeSupabase(results){
 const calls=[];
 return {calls,client:{rpc(name,args){calls.push({method:'rpc',name,args});return Promise.resolve(results[`rpc:${name}`]||{data:null,error:null});},from(table){
  const result=(results[table]||[]).shift()||{data:null,error:null};
  const query={
   select(columns,options){calls.push({table,method:'select',columns,options});return this;},
   eq(column,value){calls.push({table,method:'eq',column,value});return this;},
   order(){return this;},limit(){return this;},range(){return this;},
   insert(value){calls.push({table,method:'insert',value});return this;},
   update(value){calls.push({table,method:'update',value});return this;},
   maybeSingle(){return Promise.resolve(result);},single(){return Promise.resolve(result);},
   then(resolve,reject){return Promise.resolve(result).then(resolve,reject);},
  };
  return query;
 }}};
}

async function withServer(router,run){
 const app=express();app.use(express.json());app.use(router);
 app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,code:error.code,message:error.status?error.message:'Internal server error'}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

function auth(client,role='OWNER',permissions={}){
 return (req,_res,next)=>{req.auth={user:{id:userId},supabase:client};next();};
}
const member={id:'member-id',farm_id:farmId,user_id:userId,role:'OWNER',is_active:true,permissions:{}};
const activeFarm={id:farmId,name:'River Farm',slug:'river-farm',location:'Banjul',status:'ACTIVE'};

test('active owner workspace restores farm-scoped membership and pond setup',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[{data:member,error:null}],farms:[{data:activeFarm,error:null}],ponds:[{count:2,error:null}]});
 await withServer(farmRoutes.createFarmRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/workspace`);const body=await response.json();
  assert.equal(response.status,200);assert.equal(body.farm.id,farmId);assert.equal(body.setup.pondCount,2);
 });
 assert.ok(calls.some(call=>call.table==='farm_memberships'&&call.column==='user_id'&&call.value===userId));
 assert.ok(calls.some(call=>call.table==='ponds'&&call.column==='farm_id'&&call.value===farmId));
});

test('suspended farm hidden by member RLS remains inaccessible without weakening policy',async()=>{
 const suspendedMember={...member,role:'WORKER'};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:suspendedMember,error:null}],farms:[{data:null,error:null}]});
 await withServer(farmRoutes.createFarmRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/workspace`);const body=await response.json();
  assert.equal(response.status,403);assert.equal(body.code,'FARM_MEMBERSHIP_REQUIRED');
  assert.notEqual(body.code,'FARM_INACTIVE');
 });
 assert.ok(calls.some(call=>call.table==='farms'&&call.column==='id'&&call.value===farmId));
});

test('manager with explicitly delegated pond permission can create only in their farm',async()=>{
 const manager={...member,role:'MANAGER',permissions:{'ponds.manage':true}};
 const {client,calls}=fakeSupabase({
  farm_memberships:[{data:manager,error:null}],farms:[{data:activeFarm,error:null}],
  ponds:[{data:{id:'pond-id',name:'North Pond',pond_type:null,area_m2:null,capacity:null,water_source:null,status:'ACTIVE',notes:null,created_at:'2026-12-20T00:00:00Z'},error:null}],
 });
 const admin=fakeSupabase({audit_logs:[{data:null,error:null}]}).client;
 await withServer(farmRoutes.createFarmRouter({authenticate:auth(client),getAdminClient:()=>admin}),async base=>{
  const response=await fetch(`${base}/ponds`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'North Pond'})});
  assert.equal(response.status,201);
 });
 const insert=calls.find(call=>call.table==='ponds'&&call.method==='insert');
 assert.equal(insert.value.farm_id,farmId);
});

test('worker without delegated pond permission is denied before any write',async()=>{
 const worker={...member,role:'WORKER',permissions:{}};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:worker,error:null}],farms:[{data:activeFarm,error:null}]});
 await withServer(farmRoutes.createFarmRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/ponds`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'Hidden Pond'})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.method==='insert'),false);
});

test('manager without financial_reports.read cannot retrieve production costs with reports.read alone',async()=>{
 const reportingManager={...member,role:'MANAGER',permissions:{'reports.read':true}};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:reportingManager,error:null}],farms:[{data:activeFarm,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/production-costs`);assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.table==='production_batches'),false);
});

test('reports.read delegates general operational reads without crossing the membership farm',async()=>{
 const worker={...member,role:'WORKER',permissions:{'reports.read':true}};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:worker,error:null}],farms:[{data:activeFarm,error:null}],fish_species:[{data:[],error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/species`);assert.equal(response.status,200);
 });
 assert.ok(calls.some(call=>call.table==='fish_species'&&call.column==='farm_id'&&call.value===farmId));
});

test('financial_reports.read grants its SQL-defined operational event reads',async()=>{
 const manager={...member,role:'MANAGER',permissions:{'financial_reports.read':true}};
 const source='farm_stocking_events_financial';
 const {client,calls}=fakeSupabase({farm_memberships:[{data:manager,error:null}],farms:[{data:activeFarm,error:null}],[source]:[{data:[],count:0,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/stocking`);assert.equal(response.status,200);
 });
 assert.ok(calls.some(call=>call.table===source&&call.column==='farm_id'&&call.value===farmId));
});

test('reports.read can inspect operational feed stock without seeing lot costs',async()=>{
 const manager={...member,role:'MANAGER',permissions:{'reports.read':true}};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:manager,error:null}],farms:[{data:activeFarm,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/feed-lots`);assert.equal(response.status,200);
 });
 const lotQuery=calls.find(call=>call.table==='feed_purchase_lots');assert.ok(lotQuery);
 assert.equal(lotQuery.columns.includes('unit_cost'),false);assert.equal(lotQuery.columns.includes('package_price'),false);
});

test('daily feeding validates positive grams and uses the inventory-backed RPC',async()=>{
 const manager={...member,role:'MANAGER',permissions:{'feeding.write':true}};
 const {client,calls}=fakeSupabase({'farm_memberships':[{data:manager,error:null}],farms:[{data:activeFarm,error:null}],'rpc:record_daily_feeding':{data:'feed-event-id',error:null}});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const invalid=await fetch(`${base}/feeding/daily`,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({pondId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',feedLotId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',quantityGrams:0,fedAt:new Date().toISOString(),observation:'Normal'})});
  assert.equal(invalid.status,400);
  const valid=await fetch(`${base}/feeding/daily`,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({pondId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',feedLotId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',quantityGrams:250,fedAt:new Date().toISOString(),observation:'Low'})});
  assert.equal(valid.status,201);
 });
 const write=calls.find(call=>call.method==='rpc'&&call.name==='record_daily_feeding');
 assert.deepEqual(write.args,{p_pond_id:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',p_feed_lot_id:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',p_quantity_grams:250,p_fed_at:write.args.p_fed_at,p_observation:'Low'});
});

test('daily feeding edit exposes only product, grams, observation and date to the reconciliation RPC',async()=>{
 const manager={...member,role:'MANAGER',permissions:{'feeding.write':true}};
 const eventId='dddddddd-dddd-4ddd-8ddd-dddddddddddd',lotId='eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
 const {client,calls}=fakeSupabase({'farm_memberships':[{data:manager,error:null}],farms:[{data:activeFarm,error:null}],'rpc:edit_daily_feeding':{data:eventId,error:null}});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/feeding/${eventId}`,{method:'PUT',headers:{'content-type':'application/json'},body:JSON.stringify({feedLotId:lotId,quantityGrams:250,fedAt:new Date().toISOString(),observation:'High'})});
  assert.equal(response.status,200);
  const protectedField=await fetch(`${base}/feeding/${eventId}`,{method:'PUT',headers:{'content-type':'application/json'},body:JSON.stringify({feedLotId:lotId,quantityGrams:250,fedAt:new Date().toISOString(),observation:'High',pondId:farmId})});
  assert.equal(protectedField.status,400);
 });
 const edit=calls.find(call=>call.method==='rpc'&&call.name==='edit_daily_feeding');
 assert.deepEqual(edit.args,{p_event_id:eventId,p_feed_lot_id:lotId,p_quantity_grams:250,p_fed_at:edit.args.p_fed_at,p_observation:'High'});
});

test('deactivated membership cannot perform farm operations',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[{data:null,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client,'WORKER')}),async base=>{
  const response=await fetch(`${base}/species`);assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.table==='fish_species'),false);
});

test('farm owner can record a validated cross-pond fish transfer through the atomic RPC',async()=>{
 const {client,calls}=fakeSupabase({
  farm_memberships:[{data:member,error:null}],farms:[{data:activeFarm,error:null}],
  'rpc:record_fish_transfer_idempotent':{data:'transfer-id',error:null},
 });
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/transfers`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
   sourcePondId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',sourceBatchId:'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
   destinationPondId:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',quantitySent:20,transportLosses:2,
   transferredAt:'2026-12-21T10:00:00.000Z',reason:'Pond maintenance',observations:'Move before cleaning',idempotencyKey:'ffffffff-ffff-4fff-8fff-ffffffffffff'
  })});
  const body=await response.json();assert.equal(response.status,201);assert.equal(body.id,'transfer-id');
 });
 const rpc=calls.find(call=>call.method==='rpc'&&call.name==='record_fish_transfer_idempotent');
 assert.equal(rpc.args.p_quantity_sent,20);assert.equal(rpc.args.p_transport_losses,2);
 assert.equal(rpc.args.p_source_batch_id,'dddddddd-dddd-4ddd-8ddd-dddddddddddd');
});

test('fish transfer rejects same source and destination pond before database mutation',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[{data:member,error:null}],farms:[{data:activeFarm,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/transfers`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
   sourcePondId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',sourceBatchId:'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
   destinationPondId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',quantitySent:20,transportLosses:0,
   transferredAt:'2026-12-21T10:00:00.000Z',reason:'Pond maintenance',idempotencyKey:'ffffffff-ffff-4fff-8fff-ffffffffffff'
  })});
  assert.equal(response.status,400);
 });
 assert.equal(calls.some(call=>call.method==='rpc'),false);
});

test('transfer cohort picker uses the restricted operational RPC for stocking readers',async()=>{
 const worker={...member,role:'WORKER',permissions:{'stocking.read':true,'stocking.write':true}};
 const {client,calls}=fakeSupabase({
  farm_memberships:[{data:worker,error:null}],farms:[{data:activeFarm,error:null}],
  'rpc:get_farm_transfer_batches':{data:[{id:'batch-id',pond_id:'pond-id',live_quantity:12}],error:null},
 });
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/transfer-batches`);const body=await response.json();
  assert.equal(response.status,200);assert.equal(body.batches[0].live_quantity,12);
 });
 assert.ok(calls.some(call=>call.method==='rpc'&&call.name==='get_farm_transfer_batches'));
 assert.equal(calls.some(call=>call.table==='production_batches'),false);
});

test('worker without stocking.write cannot record a fish transfer',async()=>{
 const worker={...member,role:'WORKER',permissions:{'stocking.read':true}};
 const {client,calls}=fakeSupabase({farm_memberships:[{data:worker,error:null}],farms:[{data:activeFarm,error:null}]});
 await withServer(operationsRoutes.createOperationsRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/transfers`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
   sourcePondId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',sourceBatchId:'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
   destinationPondId:'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',quantitySent:20,transportLosses:0,
   transferredAt:'2026-12-21T10:00:00.000Z',reason:'Pond maintenance',idempotencyKey:'ffffffff-ffff-4fff-8fff-ffffffffffff'
  })});
  assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.method==='rpc'),false);
});
