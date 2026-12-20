const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const applicationRoutes=require('../src/modules/applications/application.routes');
const adminRoutes=require('../src/modules/admin/admin.routes');

const applicationId='11111111-1111-4111-8111-111111111111';
const paymentId='22222222-2222-4222-8222-222222222222';
const userId='33333333-3333-4333-8333-333333333333';
const empty={data:null,error:null};

function fakeClient(responses={},options={}){
 const calls=[];
 const client={
  from(table){
   const result=(responses[table]||[]).shift()||empty;
   const query={
    select(value){calls.push({table,method:'select',value});return this;},
    order(){return this;},limit(){return this;},range(){return this;},eq(){return this;},in(){return this;},gte(){return this;},lte(){return this;},
    insert(value){calls.push({table,method:'insert',value});return this;},
    update(value){calls.push({table,method:'update',value});return this;},
    maybeSingle(){return Promise.resolve(result);},single(){return Promise.resolve(result);},
    then(resolve,reject){return Promise.resolve(result).then(resolve,reject);},
   };
   return query;
  },
  auth:{admin:{
   async inviteUserByEmail(email){calls.push({method:'invite',email});return options.inviteResult||{data:{user:{id:userId}},error:null};},
   async deleteUser(id){calls.push({method:'deleteUser',id});return options.deleteResult||{error:null};},
  }},
  async rpc(name,args){
   calls.push({method:'rpc',name,args});
   if(options.rpcHandler)return options.rpcHandler(name,args);
   if(options.rpcResults?.[name])return options.rpcResults[name];
   const defaults={
    review_farm_application:{data:{id:applicationId,status:args.p_status},error:null},
    submit_application_payment:{data:{id:paymentId,application_id:args.target_application_id,status:'SUBMITTED',currency:args.p_currency},error:null},
    review_application_payment:{data:{id:paymentId,status:args.p_decision},error:null},
    claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',farm_name:'River Farm'},error:null},
    record_application_owner_invitation:{data:null,error:null},
    provision_approved_farm:{data:'farm-id',error:null},
    admin_set_farm_status:{data:{id:args.target_farm_id,status:args.p_status},error:null},
   };
   return defaults[name]||{data:null,error:null};
  },
 };
 return {client,calls};
}

async function withServer(router,run){
 const app=express();app.use(express.json());
 if(Array.isArray(router)){app.use('/replica-a',router[0]);app.use('/replica-b',router[1]);}else app.use(router);
 app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.status?error.message:'Internal server error'}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

const authorizedRouter=(client,options={})=>adminRoutes.createAdminRouter({
 getAdminClient:()=>client,
 authenticate:(req,_res,next)=>{req.auth={user:{id:'admin-id',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next();},
 authorizeAdmin:(_req,_res,next)=>next(),
 ...options,
});

test('valid application submission is stored with PENDING status and normalized email',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,status:'PENDING',created_at:'2026-12-20T00:00:00.000Z'},error:null}]});
 await withServer(applicationRoutes.createApplicationRouter({getAdminClient:()=>client,limiter:(_req,_res,next)=>next()}),async base=>{
  const response=await fetch(`${base}/`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({farmName:' River Farm ',applicantName:'Amina Bah',email:'AMINA@example.test',phone:'12345678',location:'Banjul'})});
  assert.equal(response.status,201);assert.equal((await response.json()).application.status,'PENDING');
 });
 const stored=calls.find(call=>call.method==='insert');
 assert.equal(stored.value.email,'amina@example.test');assert.equal(stored.value.status,'PENDING');
});

test('invalid application submission does not write a row',async()=>{
 const {client,calls}=fakeClient();
 await withServer(applicationRoutes.createApplicationRouter({getAdminClient:()=>client,limiter:(_req,_res,next)=>next()}),async base=>{
  const response=await fetch(`${base}/`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({farmName:'x'})});
  assert.equal(response.status,400);assert.equal((await response.json()).success,false);
 });
 assert.equal(calls.length,0);
});

test('application status transition rejects an invalid state change',async()=>{
 const {client}=fakeClient({}, {rpcResults:{review_farm_application:{data:null,error:{code:'23514',message:'invalid transition'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'REJECTED'})});
  assert.equal(response.status,409);
 });
});

test('payment submission stores a reference and advances an eligible application to review',async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:25,currency:'gmd',paymentMethod:'Cash',paymentReference:'REF-2026-001'})});
  assert.equal(response.status,201);assert.equal((await response.json()).payment.status,'SUBMITTED');
 });
 const payment=calls.find(call=>call.method==='rpc'&&call.name==='submit_application_payment');
 assert.equal(payment.args.p_currency,'GMD');assert.equal(payment.args.p_payment_reference,'REF-2026-001');
});

for(const decision of ['VERIFIED','REJECTED'])test(`payment can be reviewed as ${decision}`,async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments/${paymentId}/review`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({decision})});
  assert.equal(response.status,200);assert.equal((await response.json()).payment.status,decision);
 });
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='review_application_payment').args.p_decision,decision);
});

test('approval without verified payment does not create an owner invitation',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{rpcResults:{claim_application_approval:{data:null,error:{code:'23514',message:'verified payment required'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);assert.match((await response.json()).message,/verified payment/i);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('verified payment approval records its claim, invitation and atomic provisioning',async()=>{
 const inviteCalls=[];
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]});
 client.auth.admin.inviteUserByEmail=async(email,options)=>{inviteCalls.push({email,options});calls.push({method:'invite',email,options});return {data:{user:{id:userId}},error:null};};
 await withServer(authorizedRouter(client,{getEnv:()=>({SUPABASE_INVITE_REDIRECT_URL:'https://aquaculture.example.test/auth/callback'})}),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,201);assert.equal((await response.json()).farmId,'farm-id');
 });
 assert.deepEqual(calls.filter(call=>call.method==='rpc').map(call=>call.name),['claim_application_approval','record_application_owner_invitation','provision_approved_farm']);
 assert.equal(inviteCalls[0].email,'owner@example.test');
 assert.deepEqual(inviteCalls[0].options,{redirectTo:'https://aquaculture.example.test/auth/callback'});
 assert.equal(calls.some(call=>call.method==='deleteUser'),false);
});

test('separate API router instances rely on the durable claim to suppress duplicate invitations',async()=>{
 let releaseInvite;
 const inviteGate=new Promise(resolve=>{releaseInvite=resolve;});
 let claimTaken=false;
 const {client,calls}=fakeClient({farm_applications:[
  {data:{id:applicationId,farm_name:'River Farm'},error:null},
  {data:{id:applicationId,farm_name:'River Farm'},error:null},
 ]},{rpcHandler:async(name)=>{
  if(name==='claim_application_approval'){
   if(claimTaken)return {data:null,error:{code:'23505',message:'unique claim'}};
   claimTaken=true;return {data:{claim_token:'44444444-4444-4444-8444-444444444444',farm_name:'River Farm'},error:null};
  }
  if(name==='record_application_owner_invitation')return {data:null,error:null};
  if(name==='provision_approved_farm')return {data:'farm-id',error:null};
  return {data:null,error:null};
 }});
 client.auth.admin.inviteUserByEmail=async email=>{calls.push({method:'invite',email});await inviteGate;return {data:{user:{id:userId}},error:null};};
 const replicaA=authorizedRouter(client),replicaB=authorizedRouter(client);
 await withServer([replicaA,replicaB],async base=>{
  const payload={method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})};
  const first=fetch(`${base}/replica-a/applications/${applicationId}/approve`,payload);
  await new Promise(resolve=>setImmediate(resolve));
  const second=await fetch(`${base}/replica-b/applications/${applicationId}/approve`,payload);
  assert.equal(second.status,409);
  releaseInvite();
  const response=await first;assert.equal(response.status,201);
 });
 assert.equal(calls.filter(call=>call.method==='invite').length,1);
});

test('failed provisioning retains the invitation account and durable claim for safe reconciliation',async()=>{
 const {client,calls}=fakeClient({
  farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}],
 },{rpcResults:{provision_approved_farm:{data:null,error:{code:'23514',message:'provisioning failed'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);
 });
 assert.equal(calls.some(call=>call.method==='deleteUser'),false);
 assert.ok(calls.some(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation'));
});

test('farm status administration lists tenants, validates IDs and records reasoned transitions',async()=>{
 const farm={id:'55555555-5555-4555-8555-555555555555',name:'River Farm',status:'SUSPENDED'};
 const {client,calls}=fakeClient({farms:[{data:[farm],error:null}]});
 await withServer(authorizedRouter(client),async base=>{
  const listed=await fetch(`${base}/farms`);assert.equal(listed.status,200);assert.deepEqual((await listed.json()).farms,[farm]);
  const invalid=await fetch(`${base}/farms/not-a-uuid/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'ACTIVE',reason:'review complete'})});
  assert.equal(invalid.status,400);
  const noReason=await fetch(`${base}/farms/${farm.id}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'ACTIVE',reason:' '})});
  assert.equal(noReason.status,400);
  const updated=await fetch(`${base}/farms/${farm.id}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'ACTIVE',reason:'Review complete'})});
  assert.equal(updated.status,200);assert.equal((await updated.json()).farm.status,'ACTIVE');
 });
 const call=calls.find(item=>item.method==='rpc'&&item.name==='admin_set_farm_status');
 assert.equal(call.args.target_actor_user_id,'admin-id');assert.equal(call.args.p_reason,'Review complete');
});
