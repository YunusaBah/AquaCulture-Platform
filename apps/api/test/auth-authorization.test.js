const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const {createAuthMiddleware}=require('../src/middleware/auth.middleware');

const adminId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const staffId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

async function withServer(middleware,run){
 const app=express();app.use(express.json());app.get('/protected',middleware.requireAuth,(req,res)=>res.json({userId:req.auth.user.id,admin:req.auth.isPlatformAdmin,staff:req.auth.isAuthorizedStaff}));
 app.post('/identity',middleware.requireIdentity,(req,res)=>res.json({userId:req.auth.user.id}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}
}

function createMiddleware(user,{membership=null,authError=null}={}){
 const seenTokens=[];
 const supabase={auth:{async getUser(token){seenTokens.push(token);return authError?{data:{user:null},error:authError}:{data:{user},error:null}}}};
 const membershipClient={from(table){assert.equal(table,'farm_memberships');const query={select(){return this},eq(){return this},in(){return this},limit(){return this},maybeSingle:async()=>({data:membership,error:null})};return query}};
 return {middleware:createAuthMiddleware({createSupabase:()=>supabase,getAdminClient:()=>membershipClient,getEnv:()=>({AQUAGAMBIA_ADMIN_EMAIL:'aquagambia761@gmail.com'})}),seenTokens};
}

test('missing bearer token is rejected before identity lookup',async()=>{
 const {middleware,seenTokens}=createMiddleware({id:staffId,email:'staff@example.test'});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`);assert.equal(response.status,401);assert.equal((await response.json()).code,'AUTH_REQUIRED')});
 assert.deepEqual(seenTokens,[]);
});

test('invalid or expired Supabase token is rejected',async()=>{
 const {middleware}=createMiddleware(null,{authError:new Error('expired')});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer expired-token'}});assert.equal(response.status,401);assert.equal((await response.json()).code,'AUTH_INVALID')});
});

test('valid existing Auth user without admin authorization or active staff membership is denied',async()=>{
 const {middleware}=createMiddleware({id:staffId,email:'old-owner@example.test',app_metadata:{platform_role:'OWNER'}});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer verified-token'}});assert.equal(response.status,403);assert.equal((await response.json()).code,'ACCOUNT_UNAUTHORIZED')});
});

test('administrator identity requires both the configured email and trusted role',async()=>{
 const {middleware}=createMiddleware({id:adminId,email:'aquagambia761@gmail.com',app_metadata:{platform_role:'PLATFORM_ADMIN'}});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer admin-token'}});assert.equal(response.status,200);assert.deepEqual(await response.json(),{userId:adminId,admin:true,staff:false})});
 const denied=createMiddleware({id:staffId,email:'impostor@example.test',app_metadata:{platform_role:'PLATFORM_ADMIN'}}).middleware;
 await withServer(denied,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer impostor-token'}});assert.equal(response.status,403)});
});

test('administrator-authorized active staff can sign in through protected APIs',async()=>{
 const {middleware,seenTokens}=createMiddleware({id:staffId,email:'staff@example.test',app_metadata:{aquagambia_staff_authorized:true}}, {membership:{id:'member-id',farm_id:'farm-id',role:'WORKER',is_active:true,farms:{status:'ACTIVE'}}});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer staff-token'}});assert.equal(response.status,200);assert.deepEqual(await response.json(),{userId:staffId,admin:false,staff:true})});
 assert.deepEqual(seenTokens,['staff-token']);
});

test('inactive staff with a valid token and trusted marker is denied',async()=>{
 const {middleware}=createMiddleware({id:staffId,email:'staff@example.test',app_metadata:{aquagambia_staff_authorized:true}},{membership:null});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{headers:{Authorization:'Bearer staff-token'}});assert.equal(response.status,403);assert.equal((await response.json()).code,'ACCOUNT_UNAUTHORIZED')});
});

test('frontend-supplied identity fields are ignored in favor of the verified Supabase user',async()=>{
 const {middleware}=createMiddleware({id:staffId,email:'staff@example.test',app_metadata:{aquagambia_staff_authorized:true}},{membership:{id:'member-id',farm_id:'farm-id',role:'MANAGER',is_active:true,farms:{status:'ACTIVE'}}});
 await withServer(middleware,async base=>{const response=await fetch(`${base}/protected`,{method:'GET',headers:{Authorization:'Bearer signed-token','X-User-Id':adminId,'X-User-Role':'PLATFORM_ADMIN'}});assert.equal(response.status,200);assert.equal((await response.json()).userId,staffId)});
});
