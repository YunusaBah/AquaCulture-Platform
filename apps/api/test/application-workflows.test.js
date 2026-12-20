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
  async rpc(name,args){calls.push({method:'rpc',name,args});return options.rpcResult||{data:'farm-id',error:null};},
 };
 return {client,calls};
}

async function withServer(router,run){
 const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.status?error.message:'Internal server error'}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

const authorizedRouter=client=>adminRoutes.createAdminRouter({
 getAdminClient:()=>client,
 authenticate:(req,_res,next)=>{req.auth={user:{id:'admin-id',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next();},
 authorizeAdmin:(_req,_res,next)=>next(),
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
 const {client}=fakeClient({farm_applications:[{data:{id:applicationId,status:'APPROVED'},error:null}]});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/status`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({status:'REJECTED'})});
  assert.equal(response.status,409);
 });
});

test('payment submission stores a reference and advances an eligible application to review',async()=>{
 const {client,calls}=fakeClient({farm_applications:[
  {data:{id:applicationId,status:'AWAITING_PAYMENT'},error:null},
  {data:{id:applicationId},error:null},
 ],application_payments:[{data:{id:paymentId,status:'SUBMITTED'},error:null}]});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:25,currency:'gmd',paymentMethod:'Cash',paymentReference:'REF-2026-001'})});
  assert.equal(response.status,201);assert.equal((await response.json()).payment.status,'SUBMITTED');
 });
 const payment=calls.find(call=>call.table==='application_payments'&&call.method==='insert');
 assert.equal(payment.value.currency,'GMD');assert.equal(payment.value.status,'SUBMITTED');
 assert.ok(calls.some(call=>call.table==='farm_applications'&&call.method==='update'&&call.value.status==='PAYMENT_REVIEW'));
});

for(const decision of ['VERIFIED','REJECTED'])test(`payment can be reviewed as ${decision}`,async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,status:'PAYMENT_REVIEW'},error:null}],application_payments:[{data:{id:paymentId,status:decision},error:null}]});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/payments/${paymentId}/review`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({decision})});
  assert.equal(response.status,200);assert.equal((await response.json()).payment.status,decision);
 });
 assert.equal(calls.find(call=>call.table==='application_payments'&&call.method==='update').value.status,decision);
});

test('approval without verified payment does not create an owner invitation',async()=>{
 const {client,calls}=fakeClient({farm_applications:[{data:{id:applicationId,farm_name:'River Farm',status:'PAYMENT_REVIEW'},error:null}],application_payments:[{data:null,error:null}]});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,409);assert.match((await response.json()).message,/verified payment/i);
 });
 assert.equal(calls.some(call=>call.method==='invite'),false);
 assert.equal(calls.some(call=>call.method==='rpc'&&call.name==='provision_approved_farm'),false);
});

test('verified payment approval invites then calls the transactional provisioning RPC',async()=>{
 const {client,calls}=fakeClient({
  farm_applications:[{data:{id:applicationId,farm_name:'River Farm',status:'PAYMENT_REVIEW'},error:null}],
  application_payments:[{data:{id:paymentId},error:null}],
  audit_logs:[{data:null,error:null}],
 });
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,201);assert.equal((await response.json()).farmId,'farm-id');
 });
 assert.deepEqual(calls.filter(call=>['invite','rpc'].includes(call.method)).map(call=>call.method),['invite','rpc']);
 assert.equal(calls.find(call=>call.method==='rpc').name,'provision_approved_farm');
 assert.equal(calls.some(call=>call.method==='deleteUser'),false);
});

test('a concurrent duplicate approval does not send a second invitation',async()=>{
 let releaseInvite;
 const inviteGate=new Promise(resolve=>{releaseInvite=resolve;});
 const {client,calls}=fakeClient({
  farm_applications:[{data:{id:applicationId,farm_name:'River Farm',status:'PAYMENT_REVIEW'},error:null}],
  application_payments:[{data:{id:paymentId},error:null}],
  audit_logs:[{data:null,error:null}],
 },{inviteResult:async()=>{await inviteGate;return {data:{user:{id:userId}},error:null};}});
 client.auth.admin.inviteUserByEmail=async email=>{calls.push({method:'invite',email});await inviteGate;return {data:{user:{id:userId}},error:null};};
 await withServer(authorizedRouter(client),async base=>{
  const payload={method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})};
  const first=fetch(`${base}/applications/${applicationId}/approve`,payload);
  await new Promise(resolve=>setImmediate(resolve));
  const second=await fetch(`${base}/applications/${applicationId}/approve`,payload);
  assert.equal(second.status,409);
  releaseInvite();
  const response=await first;assert.equal(response.status,201);
 });
 assert.equal(calls.filter(call=>call.method==='invite').length,1);
});

test('failed provisioning cleans up an unprovisioned invited user',async()=>{
 const {client,calls}=fakeClient({
  farm_applications:[
   {data:{id:applicationId,farm_name:'River Farm',status:'PAYMENT_REVIEW'},error:null},
   {data:{status:'PAYMENT_REVIEW'},error:null},
  ],
  application_payments:[{data:{id:paymentId},error:null}],
  farm_memberships:[{data:null,error:null}],
 },{rpcResult:{data:null,error:{code:'23514',message:'verified payment required'}}});
 await withServer(authorizedRouter(client),async base=>{
  const response=await fetch(`${base}/applications/${applicationId}/approve`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ownerEmail:'owner@example.test'})});
  assert.equal(response.status,500);
 });
 assert.ok(calls.some(call=>call.method==='deleteUser'&&call.id===userId));
});
