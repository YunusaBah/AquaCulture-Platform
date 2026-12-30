const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const routes=require('../src/modules/farm/staff.routes');

const farmId='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const ownerId='dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const staffId='eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

function fakeSupabase(responses={},rpcResponses={}){
 const calls=[];
 const client={
  from(table){
   const result=(responses[table]||[]).shift()||{data:null,error:null};
   const query={select(columns){calls.push({table,method:'select',columns});return this;},eq(column,value){calls.push({table,method:'eq',column,value});return this;},neq(){return this;},in(){return this;},like(){return this;},order(){return this;},limit(){return this;},insert(value){calls.push({table,method:'insert',value});return this;},maybeSingle(){return Promise.resolve(result);},then(resolve,reject){return Promise.resolve(result).then(resolve,reject);}};
   return query;
  },
  async rpc(name,args){calls.push({method:'rpc',name,args});return rpcResponses[name]||{data:null,error:null};},
 };
 return {client,calls};
}
async function withServer(router,run){
 const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.status?error.message:'Internal server error'}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}
function auth(client,role='OWNER') { return (req,_res,next)=>{req.auth={user:{id:role==='OWNER'?ownerId:staffId},supabase:client};next();}; }
const ownerMembership={data:{farm_id:farmId,role:'OWNER',is_active:true,farms:{status:'ACTIVE'}},error:null};

test('farm owner invitation carries a scoped recovery marker and configured callback URL',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{create_farm_staff_invitation:{data:'invite-id',error:null},attach_farm_invitation_user:{data:null,error:null}});
 const adminCalls=[];
 const admin={auth:{admin:{async inviteUserByEmail(email,options){adminCalls.push({email,options});return {data:{user:{id:staffId}},error:null};}}}};
 const router=routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin,getEnv:()=>({SUPABASE_INVITE_REDIRECT_URL:'https://farm.example.test/auth/callback'})});
 await withServer(router,async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:' Staff@Example.Test ',role:'WORKER',permissions:{'feeding.write':true}})});
  assert.equal(response.status,201);
 });
 assert.equal(adminCalls[0].email,'staff@example.test');
 assert.deepEqual(adminCalls[0].options,{redirectTo:'https://farm.example.test/auth/callback',data:{aquaculture_staff_invitation:'invite-id'}});
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='create_farm_staff_invitation').args.p_permissions['feeding.write'],true);
 assert.ok(calls.some(call=>call.method==='rpc'&&call.name==='attach_farm_invitation_user'));
});

test('manager cannot invite staff even with broad delegated permissions',async()=>{
 const manager={data:{farm_id:farmId,role:'MANAGER',is_active:true,farms:{status:'ACTIVE'}},error:null};
 const {client,calls}=fakeSupabase({farm_memberships:[manager]});
 await withServer(routes.createStaffRouter({authenticate:auth(client,'MANAGER')}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'worker@example.test',role:'WORKER',permissions:{'reports.read':true}})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.method==='rpc'),false);
});

test('invalid permission keys are rejected before invoking staff RPCs',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]});
 await withServer(routes.createStaffRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'worker@example.test',role:'WORKER',permissions:{'platform_admin':true}})});
  assert.equal(response.status,400);
 });
 assert.equal(calls.some(call=>call.method==='rpc'),false);
});

test('invitation acceptance is bound to the authenticated user by the database RPC',async()=>{
 const {client,calls}=fakeSupabase({}, {accept_farm_staff_invitation:{data:farmId,error:null}});
 const admin={auth:{admin:{getUserById:async userId=>({data:{user:{id:userId,app_metadata:{}}},error:null}),updateUserById:async()=>({data:{user:{id:staffId}},error:null})}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client,'WORKER'),getAdminClient:()=>admin}),async base=>{
  const response=await fetch(`${base}/invitations/accept`,{method:'POST'});
  assert.equal(response.status,200);assert.equal((await response.json()).farmId,farmId);
 });
 assert.equal(calls[0].method,'rpc');assert.equal(calls[0].name,'accept_farm_staff_invitation');
});

test('revoked invitation RPC failure never attaches membership',async()=>{
 const {client,calls}=fakeSupabase({}, {accept_farm_staff_invitation:{data:null,error:{code:'P0002',message:'No valid staff invitation found'}}});
 await withServer(routes.createStaffRouter({authenticate:auth(client,'WORKER'),getAdminClient:()=>{throw new Error('Admin Auth must not be called after the invite is rejected.')}}),async base=>{
  const response=await fetch(`${base}/invitations/accept`,{method:'POST'});
  assert.equal(response.status,404);
 });
 assert.equal(calls.filter(call=>call.method==='rpc').length,1);
});

test('only owner can revoke an invitation and the operation uses its database audit RPC',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{cancel_farm_staff_invitation:{data:null,error:null}});
 await withServer(routes.createStaffRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/invitations/ffffffff-ffff-4fff-8fff-ffffffffffff/revoke`,{method:'POST'});
  assert.equal(response.status,200);
 });
 assert.equal(calls.find(call=>call.method==='rpc').name,'cancel_farm_staff_invitation');
});

test('database refusal to revoke an in-flight pending invitation is returned as a conflict',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{cancel_farm_staff_invitation:{data:null,error:{code:'23514',message:'Only SENT invitations can be revoked'}}});
 await withServer(routes.createStaffRouter({authenticate:auth(client)}),async base=>{
  const response=await fetch(`${base}/invitations/ffffffff-ffff-4fff-8fff-ffffffffffff/revoke`,{method:'POST'});
  assert.equal(response.status,409);
 });
 assert.equal(calls.find(call=>call.method==='rpc').name,'cancel_farm_staff_invitation');
});

test('uncertain staff email delivery keeps its pending claim and never sends a duplicate',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{create_farm_staff_invitation:{data:'invite-id',error:null},cancel_farm_staff_invitation:{data:null,error:null}});
 const deleted=[];
 const admin={auth:{admin:{async inviteUserByEmail(){return {data:null,error:{message:'mail provider unavailable'}};},async listUsers(){return {data:{users:[]},error:null};},async deleteUser(id){deleted.push(id);return {error:null};}}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin,getEnv:()=>({})}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'staff@example.test',role:'WORKER',permissions:{}})});
  assert.equal(response.status,503);
 });
 assert.ok(calls.some(call=>call.method==='rpc'&&call.name==='create_farm_staff_invitation'));
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='cancel_farm_staff_invitation'),false);
 assert.deepEqual(deleted,[]);
});

test('staff invitation reconciles Auth user created before a thrown transport error',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{create_farm_staff_invitation:{data:'invite-id',error:null},attach_farm_invitation_user:{data:null,error:null}});
 const adminCalls=[];
 const admin={auth:{admin:{async inviteUserByEmail(){throw new Error('transport timed out after Auth accepted');},async listUsers(){adminCalls.push('listUsers');return {data:{users:[{id:staffId,email:'staff@example.test',user_metadata:{aquaculture_staff_invitation:'invite-id'}}]},error:null};}}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin,getEnv:()=>({})}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'staff@example.test',role:'WORKER',permissions:{}})});
  assert.equal(response.status,201);
 });
 assert.deepEqual(adminCalls,['listUsers']);
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='attach_farm_invitation_user').args.p_user_id,staffId);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='cancel_farm_staff_invitation'),false);
});

test('retry recovers a pending staff invitation by exact email and invitation marker without resending',async()=>{
 const invitationId='ffffffff-ffff-4fff-8fff-ffffffffffff';
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership],farm_staff_invitations:[{data:{id:invitationId,status:'PENDING',auth_user_id:null},error:null}]},{attach_farm_invitation_user:{data:null,error:null}});
 const adminCalls=[];
 const admin={auth:{admin:{async listUsers(options){adminCalls.push({method:'listUsers',options});return {data:{users:[{id:staffId,email:'staff@example.test',user_metadata:{aquaculture_staff_invitation:invitationId}}]},error:null};},async inviteUserByEmail(){adminCalls.push({method:'invite'});return {data:null,error:null};}}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin,getEnv:()=>({})}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'staff@example.test',role:'WORKER',permissions:{}})});
  assert.equal(response.status,200);assert.equal((await response.json()).recovered,true);
 });
 assert.equal(adminCalls.filter(call=>call.method==='invite').length,0);
 assert.equal(calls.find(call=>call.method==='rpc').name,'attach_farm_invitation_user');
 assert.equal(calls.find(call=>call.method==='rpc').args.p_invitation_id,invitationId);
});

test('unmatched pending staff invitation cannot be resent automatically',async()=>{
 const invitationId='ffffffff-ffff-4fff-8fff-ffffffffffff';
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership],farm_staff_invitations:[{data:{id:invitationId,status:'PENDING',auth_user_id:null},error:null}]});
 const admin={auth:{admin:{async listUsers(){return {data:{users:[]},error:null};},async inviteUserByEmail(){assert.fail('uncertain invitation must not be sent again');}}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin,getEnv:()=>({})}),async base=>{
  const response=await fetch(`${base}/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'staff@example.test',role:'WORKER',permissions:{}})});
  assert.equal(response.status,503);
 });
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='create_farm_staff_invitation'),false);
});

test('worker cannot edit permissions, including their own',async()=>{
 const worker={data:{farm_id:farmId,role:'WORKER',is_active:true,farms:{status:'ACTIVE'}},error:null};
 const {client,calls}=fakeSupabase({farm_memberships:[worker]});
 await withServer(routes.createStaffRouter({authenticate:auth(client,'WORKER')}),async base=>{
  const response=await fetch(`${base}/members/${staffId}/permissions`,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({permissions:{'financial_reports.read':true}})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.method==='rpc'),false);
});

test('deactivating staff bans the Supabase Auth account as well as the farm membership',async()=>{
 const {client,calls}=fakeSupabase({farm_memberships:[ownerMembership]},{set_farm_staff_status:{data:null,error:null}});
 const authCalls=[];
 const admin={auth:{admin:{async updateUserById(userId,attributes){authCalls.push({userId,attributes});return {data:{user:{id:userId}},error:null};}}}};
 await withServer(routes.createStaffRouter({authenticate:auth(client),getAdminClient:()=>admin}),async base=>{
  const response=await fetch(`${base}/members/${staffId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({isActive:false})});
  assert.equal(response.status,200);
 });
 assert.deepEqual(authCalls,[{userId:staffId,attributes:{ban_duration:'876000h'}}]);
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='set_farm_staff_status').args.p_is_active,false);
});
