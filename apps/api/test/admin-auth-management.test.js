const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const express=require('express');
const adminRoutes=require('../src/modules/admin/admin.routes');
const marketplaceRoutes=require('../src/modules/marketplace/marketplace.routes');

const farmId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const adminId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

test('ordered admin migrations verify the exact admin identity and replace policies safely',()=>{
 const root=path.join(__dirname,'../../..');
 const first=fs.readFileSync(path.join(root,'supabase/migrations/202701050001_platform_admin_staff_management.sql'),'utf8');
 const second=fs.readFileSync(path.join(root,'supabase/migrations/202701060001_single_admin_authorized_accounts.sql'),'utf8');
 for(const sql of [first,second]){
  assert.match(sql,/app_metadata'->>'platform_role'='PLATFORM_ADMIN'/);
  assert.match(sql,/lower\(auth\.jwt\(\)->>'email'\)='aquagambia761@gmail\.com'/);
 }
 assert.match(second,/drop policy if exists memberships_self_read/);
 assert.match(second,/drop policy if exists customer_profiles_self_read/);
 assert.match(second,/drop policy if exists user_notifications_select_own/);
 assert.match(second,/to_regprocedure\('private\.set_farm_staff_status\(uuid,boolean\)'\)/);
 assert.match(second,/revoke all on function private\.accept_farm_staff_invitation\(\) from public,anon,authenticated/);
});

async function withServer(router,run){
 const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}));
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}
}

test('administrator session requires the configured email and trusted app metadata role',async()=>{
 const admin=adminRoutes.createAdminRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:adminId,email:'aquagambia761@gmail.com',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next()},authorizeAdmin:(req,res,next)=>require('../src/middleware/platform-admin.middleware').requirePlatformAdmin(req,res,next,()=>({AQUAGAMBIA_ADMIN_EMAIL:'aquagambia761@gmail.com'}))});
 await withServer(admin,async base=>{const good=await fetch(`${base}/session`);assert.equal(good.status,200);assert.equal((await good.json()).user.role,'PLATFORM_ADMIN')});
 const unauthorized=adminRoutes.createAdminRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:adminId,email:'attacker@example.test',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next()},authorizeAdmin:(req,res,next)=>require('../src/middleware/platform-admin.middleware').requirePlatformAdmin(req,res,next,()=>({AQUAGAMBIA_ADMIN_EMAIL:'aquagambia761@gmail.com'}))});
 await withServer(unauthorized,async base=>{const response=await fetch(`${base}/session`);assert.equal(response.status,403)});
});

test('staff invitation rejects administrator role escalation before database access',async()=>{
 let rpcCalled=false;
 const client={rpc:async()=>{rpcCalled=true;return {data:'invitation-id',error:null}}};
 const router=adminRoutes.createAdminRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:adminId,email:'aquagambia761@gmail.com'},supabase:client};next()},authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>({auth:{admin:{listUsers:async()=>({data:{users:[]},error:null})}}})});
 await withServer(router,async base=>{const response=await fetch(`${base}/staff/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({farmId,email:'worker@example.test',fullName:'Worker One',role:'PLATFORM_ADMIN',permissions:{}})});assert.equal(response.status,400)});
 assert.equal(rpcCalled,false);
});

test('public customer registration endpoint is forbidden',async()=>{
 const router=marketplaceRoutes.createMarketplaceRouter();
 await withServer(router,async base=>{const response=await fetch(`${base}/customer-register`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'new@example.test'})});assert.equal(response.status,403);assert.match((await response.json()).message,/disabled/i)});
});
