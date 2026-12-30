const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const {createApp}=require('../src/app');
const applicationRoutes=require('../src/modules/applications/application.routes');
const adminRoutes=require('../src/modules/admin/admin.routes');
const {requirePlatformAdmin}=require('../src/middleware/platform-admin.middleware');
process.env.AQUAGAMBIA_ADMIN_EMAIL='aquagambia761@gmail.com';

const applicationId='11111111-1111-4111-8111-111111111111';
const paymentId='22222222-2222-4222-8222-222222222222';
const userId='33333333-3333-4333-8333-333333333333';
const empty={data:null,error:null};

function fakeClient(responses={},options={}){
 const calls=[];
 const authUsers=[...(options.authUsers||[])];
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
   async listUsers(args){calls.push({method:'listUsers',args});return options.listUsersResult||{data:{users:authUsers},error:null};},
   async inviteUserByEmail(email,inviteOptions){calls.push({method:'invite',email,options:inviteOptions});const result=options.inviteResult||{data:{user:{id:userId}},error:null};if(!result.error&&result.data?.user?.id)authUsers.push({id:result.data.user.id,email,user_metadata:inviteOptions?.data||{}});return result;},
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
    claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',claim_generation:1,owner_email:'owner@example.test',state:'CLAIMED',farm_name:'River Farm'},error:null},
    begin_application_owner_invitation:{data:{state:'INVITING',dispatch_allowed:true},error:null},
    record_application_owner_invitation:{data:null,error:null},
    provision_approved_farm:{data:'farm-id',error:null},
    admin_set_farm_status:{data:{id:args.target_farm_id,status:args.p_status},error:null},
   };
   return defaults[name]||{data:null,error:null};
  },
 };
 return {client,calls,authUsers};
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

test('unexposed parser errors are sanitized by the shared API error handler',async()=>{
 const app=createApp(),server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{
  const response=await fetch(`http://127.0.0.1:${server.address().port}/api/v1/applications`,{method:'POST',headers:{'Content-Type':'application/json'},body:'{"private":"do-not-return-this"'});
  const payload=await response.json();
  assert.equal(response.status,400);
  assert.equal(payload.message,'Request is invalid.');
  assert.doesNotMatch(JSON.stringify(payload),/do-not-return-this|Unexpected end/i);
 }finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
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

test('platform admin updates an allowed application status through the atomic RPC',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{review_farm_application:{data:{id:applicationId,status:'AWAITING_PAYMENT'},error:null}}});
 const router=adminRoutes.createAdminRouter({getAdminClient:()=>client,authenticate:(req,_res,next)=>{req.auth={user:{id:userId,email:'aquagambia761@gmail.com',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next();}});
 await withServer(router,async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,200);assert.deepEqual((await response.json()).application,{id:applicationId,status:'AWAITING_PAYMENT'});
 });
 const call=calls.find(item=>item.method==='rpc'&&item.name==='review_farm_application');
 assert.deepEqual(call.args,{target_application_id:applicationId,target_actor_user_id:userId,p_status:'AWAITING_PAYMENT',p_admin_notes:null});
});

test('unauthenticated application status update is rejected before database access',async()=>{
 const {client,calls}=fakeClient();
 await withServer(adminRoutes.createAdminRouter({getAdminClient:()=>client}),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,401);
 });
 assert.equal(calls.length,0);
});

for(const role of ['OWNER','WORKER'])test(`${role} cannot access platform application administration`,async()=>{
 const {client,calls}=fakeClient();
 await withServer(adminRoutes.createAdminRouter({getAdminClient:()=>client,authenticate:(req,_res,next)=>{req.auth={user:{id:userId,app_metadata:{farm_role:role}}};next();},authorizeAdmin:requirePlatformAdmin}),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.length,0);
});

test('user metadata cannot impersonate a platform administrator',async()=>{
 const {client,calls}=fakeClient();
 const router=adminRoutes.createAdminRouter({getAdminClient:()=>client,authenticate:(req,_res,next)=>{req.auth={user:{id:userId,user_metadata:{platform_role:'PLATFORM_ADMIN'}}};next();},authorizeAdmin:requirePlatformAdmin});
 await withServer(router,async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.length,0);
});

test('unknown application statuses are rejected before database access',async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'APPROVED'})});
  assert.equal(response.status,400);
 });
 assert.equal(calls.length,0);
});

test('missing application returned by the atomic RPC maps to 404',async()=>{
 const {client}=fakeClient({}, {rpcResults:{review_farm_application:{data:null,error:{code:'P0002',message:'private database detail'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,404);assert.deepEqual(await response.json(),{success:false,message:'Application not found.'});
 });
});

test('missing status RPC returns a migration readiness error instead of a misleading 500',async()=>{
 const {client}=fakeClient({}, {rpcResults:{review_farm_application:{data:null,error:{code:'PGRST202',message:'private schema-cache details'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,503);assert.match((await response.json()).message,/application-review RPC is missing or not visible to PostgREST/i);
 });
});

test('unexpected status RPC failure is not returned as a success',async()=>{
 const {client}=fakeClient({}, {rpcResults:{review_farm_application:{data:{id:applicationId,status:'AWAITING_PAYMENT'},error:{code:'08006',message:'credential-like database details'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'AWAITING_PAYMENT'})});
  assert.equal(response.status,500);assert.deepEqual(await response.json(),{success:false,message:'The administrative operation could not be completed.'});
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

test('non-admin farm users cannot submit an application payment',async()=>{
 const {client,calls}=fakeClient();
 const router=adminRoutes.createAdminRouter({getAdminClient:()=>client,authenticate:(req,_res,next)=>{req.auth={user:{id:userId,app_metadata:{farm_role:'OWNER'}}};next();},authorizeAdmin:requirePlatformAdmin});
 await withServer(router,async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:25,currency:'GMD',paymentMethod:'Cash',paymentReference:'REF-UNAUTHORIZED'})});
  assert.equal(response.status,403);
 });
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='submit_application_payment'),false);
});

test('duplicate payment reference is surfaced as a conflict without leaking database details',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{submit_application_payment:{data:null,error:{code:'23505',message:'duplicate key value contains private payment details'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:25,currency:'GMD',paymentMethod:'Cash',paymentReference:'REF-DUPLICATE'})});
  assert.equal(response.status,409);
  assert.doesNotMatch(JSON.stringify(await response.json()),/private payment details|REF-DUPLICATE/);
 });
 assert.equal(calls.filter(call=>call.method==='rpc'&&call.name==='submit_application_payment').length,1);
});

test('payment amount precision and currency are validated before database access',async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const invalidAmount=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:1.001,currency:'GMD',paymentMethod:'Cash',paymentReference:'REF-FRACTION'})});
  assert.equal(invalidAmount.status,400);
  const invalidCurrency=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:1,currency:'1MD',paymentMethod:'Cash',paymentReference:'REF-CURRENCY'})});
  assert.equal(invalidCurrency.status,400);
 });
 assert.equal(calls.length,0);
});

for(const decision of ['VERIFIED','REJECTED'])test(`payment can be reviewed as ${decision}`,async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments/${paymentId}/review`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({decision})});
  assert.equal(response.status,200);assert.equal((await response.json()).payment.status,decision);
 });
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='review_application_payment').args.p_decision,decision);
});

test('invalid payment decision is rejected before database access',async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments/${paymentId}/review`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({decision:'PENDING'})});
  assert.equal(response.status,400);
 });
 assert.equal(calls.length,0);
});

test('missing payment-review RPC returns a migration readiness response',async()=>{
 const {client}=fakeClient({}, {rpcResults:{review_application_payment:{data:null,error:{code:'PGRST202',message:'schema cache internals'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments/${paymentId}/review`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({decision:'VERIFIED'})});
  assert.equal(response.status,503);assert.match((await response.json()).message,/payment-review RPC is missing or not visible to PostgREST/i);
 });
});

test('approval without verified payment does not create an owner invitation',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{rpcResults:{claim_application_approval:{data:null,error:{code:'23514',message:'verified payment required'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);assert.match((await response.json()).message,/conflicts with the current record state/i);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('verified payment approval uses a correlated invitation claim and atomic provisioning',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]});
 await withServer(authorizedRouter(client,{getEnv:()=>({SUPABASE_INVITE_REDIRECT_URL:'https://aquaculture.example.test/auth/callback'})}),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,201);assert.equal((await response.json()).farmId,'farm-id');
 });
 assert.deepEqual(calls.filter(call=>call.method==='rpc').map(call=>call.name),['claim_application_approval','begin_application_owner_invitation','record_application_owner_invitation','provision_approved_farm']);
 const inviteCall=calls.find(call=>call.method==='invite');
 assert.equal(inviteCall.email,'owner@example.test');
 assert.deepEqual(inviteCall.options,{data:{aquaculture_approval_claim:'44444444-4444-4444-8444-444444444444'},redirectTo:'https://aquaculture.example.test/auth/callback'});
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation').args.target_actor_user_id,'admin-id');
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation').args.p_invitation_call_completed,true);
 for(const rpcName of ['claim_application_approval','begin_application_owner_invitation','record_application_owner_invitation','provision_approved_farm']){
  assert.equal(calls.find(call=>call.method==='rpc'&&call.name===rpcName).args.target_actor_user_id,'admin-id',`${rpcName} uses the authenticated admin actor`);
 }
 assert.deepEqual(calls.find(call=>call.method==='rpc'&&call.name==='provision_approved_farm').args,{
  target_application_id:applicationId,target_claim_token:'44444444-4444-4444-8444-444444444444',target_owner_user_id:userId,
  target_actor_user_id:'admin-id',target_slug:`river-farm-${applicationId.slice(0,8)}`,
 });
 assert.equal(calls.some(call=>call.method==='deleteUser'),false);
});

test('retry from CLAIMED continues after dispatch reservation failed before Auth call',async()=>{
 let starts=0;
 const {client,calls}=fakeClient({}, {rpcHandler:async(name,args)=>{
  if(name==='claim_application_approval')return {data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'CLAIMED',farm_name:'River Farm'},error:null};
  if(name==='begin_application_owner_invitation'&&++starts===1)return {data:null,error:{code:'08006'}};
  if(name==='begin_application_owner_invitation')return {data:{state:'INVITING',dispatch_allowed:true},error:null};
  if(name==='record_application_owner_invitation')return {data:null,error:null};
  if(name==='provision_approved_farm')return {data:'farm-id',error:null};
  return {data:null,error:null};
 }});
 await withServer(authorizedRouter(client),async base=>{
  const payload={method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})};
  const first=await fetch(`${base}/applications/${applicationId}/approve`,payload);assert.equal(first.status,500);
  const second=await fetch(`${base}/applications/${applicationId}/approve`,payload);assert.equal(second.status,201);
 });
 assert.equal(calls.filter(call=>call.method==='invite').length,1);
});

test('Auth invitation failure leaves claim recoverable and does not provision',async()=>{
 const {client,calls}=fakeClient({}, {inviteResult:{data:null,error:{message:'delivery failed'}},listUsersResult:{data:{users:[]},error:null}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,503);
 });
 assert.equal(calls.filter(call=>call.method==='invite').length,1);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('separate API router instances rely on the durable claim to suppress duplicate invitations',async()=>{
 let releaseInvite;
 const inviteGate=new Promise(resolve=>{releaseInvite=resolve;});
 let claimTaken=false;
 const {client,calls,authUsers}=fakeClient({farm_applications:[
  {data:{id:applicationId,farm_name:'River Farm'},error:null},
  {data:{id:applicationId,farm_name:'River Farm'},error:null},
 ]},{rpcHandler:async(name)=>{
  if(name==='claim_application_approval')return {data:{claim_token:'44444444-4444-4444-8444-444444444444',claim_generation:1,owner_email:'owner@example.test',state:claimTaken?'INVITING':'CLAIMED',farm_name:'River Farm'},error:null};
  if(name==='begin_application_owner_invitation'){
   const dispatch_allowed=!claimTaken;claimTaken=true;
   return {data:{state:'INVITING',dispatch_allowed},error:null};
  }
  if(name==='record_application_owner_invitation')return {data:null,error:null};
  if(name==='provision_approved_farm')return {data:'farm-id',error:null};
  return {data:null,error:null};
 }});
 client.auth.admin.inviteUserByEmail=async(email,options)=>{calls.push({method:'invite',email,options});await inviteGate;authUsers.push({id:userId,email,user_metadata:options.data});return {data:{user:{id:userId}},error:null};};
 const replicaA=authorizedRouter(client),replicaB=authorizedRouter(client);
 await withServer([replicaA,replicaB],async base=>{
  const payload={method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})};
  const first=fetch(`${base}/replica-a/applications/${applicationId}/approve`,payload);
  await new Promise(resolve=>setImmediate(resolve));
  const second=await fetch(`${base}/replica-b/applications/${applicationId}/approve`,payload);
  assert.equal(second.status,503);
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

test('an INVITING retry reconciles the matching Auth marker without sending a second invitation',async()=>{
 const claimToken='44444444-4444-4444-8444-444444444444';
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{
  rpcResults:{claim_application_approval:{data:{claim_token:claimToken,owner_email:'owner@example.test',state:'INVITING',farm_name:'River Farm'},error:null}},
  listUsersResult:{data:{users:[{id:userId,email:'owner@example.test',user_metadata:{aquaculture_approval_claim:claimToken}}]},error:null},
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,201);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.ok(calls.some(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation'));
 assert.equal(calls.find(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation').args.p_invitation_call_completed,false);
});

test('an unrelated existing Auth account blocks approval without invitation or attachment',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{
  rpcResults:{claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'INVITING',farm_name:'River Farm'},error:null}},
  listUsersResult:{data:{users:[{id:userId,email:'owner@example.test',user_metadata:{}}]},error:null},
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation'),false);
});

test('INVITED retry resumes provisioning without Auth lookup or a second record call',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'INVITED',invited_user_id:userId,farm_name:'River Farm'},error:null}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,201);
 });
 assert.equal(calls.some(call=>call.method==='invite'||call.method==='listUsers'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),true);
});

test('recording failure is recoverable by matching the marker on an INVITING retry',async()=>{
 const claimToken='44444444-4444-4444-8444-444444444444';let recordCount=0;
 const {client,calls}=fakeClient({}, {
  rpcResults:{claim_application_approval:{data:{claim_token:claimToken,owner_email:'owner@example.test',state:'INVITING',farm_name:'River Farm'},error:null}},
  listUsersResult:{data:{users:[{id:userId,email:'owner@example.test',user_metadata:{aquaculture_approval_claim:claimToken}}]},error:null},
  rpcHandler:async(name,args)=>{
   if(name==='claim_application_approval')return {data:{claim_token:claimToken,owner_email:'owner@example.test',state:'INVITING',farm_name:'River Farm'},error:null};
   if(name==='record_application_owner_invitation'&&++recordCount===1)return {data:null,error:{code:'23514'}};
   if(name==='record_application_owner_invitation')return {data:{state:'INVITED',invited_user_id:userId},error:null};
   if(name==='provision_approved_farm')return {data:'farm-id',error:null};
   return {data:null,error:null};
  },
 });
 await withServer(authorizedRouter(client),async base=>{
  const payload={method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})};
  const first=await fetch(`${base}/applications/${applicationId}/approve`,payload);assert.equal(first.status,409);
  const second=await fetch(`${base}/applications/${applicationId}/approve`,payload);assert.equal(second.status,201);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.equal(calls.filter(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation').length,2);
});

test('Auth lookup failure preserves INVITING and never sends another invitation',async()=>{
 const {client,calls}=fakeClient({}, {
  rpcResults:{claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'INVITING',farm_name:'River Farm'},error:null}},
  listUsersResult:{data:null,error:{message:'Auth lookup unavailable'}},
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,503);
 });
 assert.equal(calls.some(call=>call.method==='invite'||call.method==='rpc'&&call.name==='record_application_owner_invitation'),false);
});

test('owner already belonging to a farm is rejected by claim RPC before Auth invitation',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{claim_application_approval:{data:null,error:{code:'23505',message:'membership conflict'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);
 });
 assert.equal(calls.some(call=>call.method==='invite'||call.method==='listUsers'),false);
});

test('non-admin cannot start or release an owner approval claim',async()=>{
 const {client,calls}=fakeClient();
 const router=adminRoutes.createAdminRouter({getAdminClient:()=>client,authenticate:(req,_res,next)=>{req.auth={user:{id:userId,app_metadata:{farm_role:'OWNER'}}};next();},authorizeAdmin:requirePlatformAdmin});
 await withServer(router,async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,403);
  const release=await fetch(`${base}/applications/${applicationId}/approval-claim/release`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({reason:'Owner invitation recovery requested.'})});
  assert.equal(release.status,403);
 });
 assert.equal(calls.length,0);
});

test('approval does not trust an Auth invite response without a persisted claim marker',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{
  listUsersResult:{data:{users:[]},error:null},
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,503);
 });
 assert.equal(calls.filter(call=>call.method==='invite').length,1);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='record_application_owner_invitation'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('completed approval replay returns the existing farm without Auth or provisioning side effects',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm'},error:null}]},{
  rpcResults:{claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'COMPLETED',farm_id:'farm-id',invited_user_id:userId,farm_name:'River Farm'},error:null}},
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,200);assert.equal((await response.json()).farmId,'farm-id');
 });
 assert.equal(calls.some(call=>call.method==='invite'||call.method==='listUsers'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('released claim is surfaced without attempting invitation',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{claim_application_approval:{data:{claim_token:'44444444-4444-4444-8444-444444444444',owner_email:'owner@example.test',state:'RELEASED',farm_name:'River Farm'},error:null}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);
 });
 assert.equal(calls.some(call=>call.method==='invite'||call.method==='listUsers'),false);
});

test('platform admin can explicitly release an abandoned owner claim with an audit reason',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{release_application_approval_claim:{data:{state:'RELEASED'},error:null}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approval-claim/release`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({reason:'Invite expired and owner confirmed a new email.'})});
  assert.equal(response.status,200);
 });
 const call=calls.find(item=>item.method==='rpc'&&item.name==='release_application_approval_claim');
 assert.deepEqual(call.args,{target_application_id:applicationId,target_actor_user_id:'admin-id',p_reason:'Invite expired and owner confirmed a new email.'});
});

test('release rejection for an invited owner is surfaced without replacing its claim',async()=>{
 const {client,calls}=fakeClient({}, {rpcResults:{release_application_approval_claim:{data:null,error:{code:'23514',message:'INVITED claims cannot be released'}}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approval-claim/release`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({reason:'Owner invite must remain associated.'})});
  assert.equal(response.status,409);
 });
 assert.equal(calls.filter(call=>call.method==='rpc'&&call.name==='release_application_approval_claim').length,1);
});

test('invalid owner claim release reason is rejected before database access',async()=>{
 const {client,calls}=fakeClient();
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approval-claim/release`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({reason:'short'})});
  assert.equal(response.status,400);
 });
 assert.equal(calls.length,0);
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
