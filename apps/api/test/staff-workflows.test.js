const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const routes=require('../src/modules/admin/admin.routes');

const farmId='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const adminId='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const staffId='eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
const invitationId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

async function withServer(router,run){const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.status?error.message:'Internal server error'}));const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}}
const auth=(supabase)=> (req,_res,next)=>{req.auth={user:{id:adminId,email:'aquagambia761@gmail.com'},supabase};next()};
function farmQuery(rows){const query={select(){return this},eq(){return this},order(){return this},limit(){return this},then(resolve,reject){return Promise.resolve({data:rows,error:null}).then(resolve,reject)}};return query}

test('administrator creates staff invitation on the single active Aqua Gambia farm',async()=>{
 const calls=[];
 const userClient={rpc:async(name,args)=>{calls.push({name,args});return {data:invitationId,error:null}}};
 const admin={from(table){assert.equal(table,'farms');return farmQuery([{id:farmId,name:'Aqua Gambia',status:'ACTIVE'}])},auth:{admin:{listUsers:async()=>({data:{users:[]},error:null}),inviteUserByEmail:async(email,options)=>({data:{user:{id:staffId,email,user_metadata:options.data}},error:null})}},fromTable(){}};
 const client={...admin,from(table){if(table==='farms')return farmQuery([{id:farmId,name:'Aqua Gambia',status:'ACTIVE'}]);if(table==='farm_staff_invitations'){const query={update(value){calls.push({table,value});return this},eq(){return this},select(){return this},maybeSingle:async()=>({data:{id:invitationId},error:null})};return query}throw new Error(`unexpected table ${table}`)}};
 const router=routes.createAdminRouter({authenticate:auth(userClient),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>client,getEnv:()=>({})});
 await withServer(router,async base=>{const response=await fetch(`${base}/staff/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'staff@example.test',fullName:'Staff Member',role:'WORKER',permissions:{'feeding.read':true}})});assert.equal(response.status,201);assert.equal((await response.json()).status,'SENT')});
 assert.equal(calls.find(call=>call.name==='admin_create_farm_staff_invitation').args.p_farm_id,farmId);
 assert.equal(calls.find(call=>call.name==='admin_create_farm_staff_invitation').args.p_role,'WORKER');
});

test('staff account status updates target only the selected farm membership and synchronize Auth bans',async()=>{
 const writes=[];
 const admin={from(table){if(table==='farms')return farmQuery([{id:farmId,name:'Aqua Gambia',status:'ACTIVE'}]);assert.equal(table,'farm_memberships');const query={update(value){writes.push({kind:'membership',value});return this},eq(column,value){writes.push({kind:'filter',column,value});return this},in(column,value){writes.push({kind:'in',column,value});return this},select(){return this},maybeSingle:async()=>({data:{id:'membership-id'},error:null})};return query},auth:{admin:{updateUserById:async(id,value)=>{writes.push({kind:'auth',id,value});return {error:null}}}}};
 const router=routes.createAdminRouter({authenticate:auth({}),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>admin});
 await withServer(router,async base=>{const response=await fetch(`${base}/staff/members/${staffId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({isActive:false})});assert.equal(response.status,200)});
 assert.ok(writes.some(write=>write.kind==='filter'&&write.column==='farm_id'&&write.value===farmId));
 assert.ok(writes.some(write=>write.kind==='in'&&write.column==='role'&&write.value.join(',')==='MANAGER,WORKER'));
 assert.ok(writes.some(write=>write.kind==='auth'&&write.id===staffId&&write.value.ban_duration==='876000h'));
});

test('one-farm invariant rejects ambiguous active farms before staff queries',async()=>{
 const admin={from(table){assert.equal(table,'farms');return farmQuery([{id:farmId,status:'ACTIVE'},{id:'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',status:'ACTIVE'}])}};
 const router=routes.createAdminRouter({authenticate:auth({}),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>admin});
 await withServer(router,async base=>{const response=await fetch(`${base}/staff`);assert.equal(response.status,409)});
});

test('administrator workspace initialization is idempotent and creates only the fixed farm identity',async()=>{
 const records=[],calls=[];
 const admin={from(table){assert.equal(table,'farms');const query={select(){return this},order(){return this},limit(){return this},eq(_key,value){this.id=value;return this},maybeSingle:async()=>({data:records.find(row=>row.id===query.id)||null,error:null}),then(resolve,reject){return Promise.resolve({data:records,error:null}).then(resolve,reject)}};return query}};
 const userClient={rpc:async name=>{calls.push(name);if(!records.length)records.push({id:farmId,name:'Aqua Gambia',location:'Kuloro, Kombo East District, The Gambia',status:'ACTIVE'});return {data:farmId,error:null}}};
 const router=routes.createAdminRouter({authenticate:auth(userClient),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>admin});
 await withServer(router,async base=>{const first=await fetch(`${base}/workspace/initialize`,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});assert.equal(first.status,201);assert.equal((await first.json()).created,true);const second=await fetch(`${base}/workspace/initialize`,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});assert.equal(second.status,200);assert.equal((await second.json()).created,false)});
 assert.deepEqual(calls,['admin_initialize_aqua_gambia_farm']);
});

test('missing initialization RPC returns a migration-specific error without pretending setup succeeded',async()=>{
 const userClient={rpc:async name=>{assert.equal(name,'admin_initialize_aqua_gambia_farm');return {data:null,error:{code:'PGRST202'}}}};
 const admin={from(){return farmQuery([])}};
 const router=routes.createAdminRouter({authenticate:auth(userClient),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>admin});
 await withServer(router,async base=>{const response=await fetch(`${base}/workspace/initialize`,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});assert.equal(response.status,503);assert.match((await response.json()).message,/migration is present/)});
});

test('an existing single farm is returned without calling initialization again',async()=>{
 const calls=[];
 const admin={from(){return farmQuery([{id:farmId,name:'Aqua Gambia',location:'',status:'ACTIVE'}])}};
 const userClient={rpc:async()=>{calls.push('rpc');return {data:farmId,error:null}}};
 const router=routes.createAdminRouter({authenticate:auth(userClient),authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>admin});
 await withServer(router,async base=>{const response=await fetch(`${base}/workspace/initialize`,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});assert.equal(response.status,200);const body=await response.json();assert.equal(body.created,false);assert.equal(body.farm.id,farmId)});
 assert.deepEqual(calls,[]);
});
