const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const express=require('express');
const adminRoutes=require('../src/modules/admin/admin.routes');
const {requirePlatformAdmin}=require('../src/middleware/platform-admin.middleware');

const adminId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const root=path.join(__dirname,'../../..');

test('ordered admin migrations bind PLATFORM_ADMIN to the one configured identity and remove old self-read policies',()=>{
 const first=fs.readFileSync(path.join(root,'supabase/migrations/202701050001_platform_admin_staff_management.sql'),'utf8');
 const second=fs.readFileSync(path.join(root,'supabase/migrations/202701060001_single_admin_authorized_accounts.sql'),'utf8');
 for(const sql of [first,second]){assert.match(sql,/app_metadata'->>'platform_role'='PLATFORM_ADMIN'/);assert.match(sql,/lower\(auth\.jwt\(\)->>'email'\)='aquagambia761@gmail\.com'/)}
 assert.match(second,/drop policy if exists memberships_self_read/);
 assert.match(second,/drop policy if exists customer_profiles_self_read/);
 assert.match(second,/drop policy if exists user_notifications_select_own/);
 assert.match(second,/to_regprocedure\('private\.set_farm_staff_status\(uuid,boolean\)'\)/);
 assert.match(second,/revoke all on function private\.accept_farm_staff_invitation\(\) from public,anon,authenticated/);
});

test('migration filenames are unique and ordered, and the new retirement migration references repository-defined farm objects',()=>{
 const directory=path.join(root,'supabase/migrations');
 const files=fs.readdirSync(directory).filter(file=>/^\d{12}(?:\d{2})?_.+\.sql$/.test(file)).sort();
 const versions=files.map(file=>file.slice(0,file.indexOf('_')));
 assert.equal(new Set(versions).size,versions.length,'migration timestamps must be unique');
 assert.deepEqual(versions,[...versions].sort(),'migration timestamps must be ordered');
 assert.equal(files.at(-1),'202701140001_fish_transfer_audit_and_idempotency.sql');
 const history=files.map(file=>fs.readFileSync(path.join(directory,file),'utf8')).join('\n');
 const latest=fs.readFileSync(path.join(directory,'202701090001_inventory_feeding_production_costs.sql'),'utf8');
 const pondWeight=fs.readFileSync(path.join(directory,'202701080001_pond_weight_monitoring.sql'),'utf8');
 for(const table of ['farms','farm_memberships','ponds','production_batches','batch_weight_observations','batch_weight_samples']){
  assert.match(history,new RegExp(`create table public\\.${table}\\b`),`${table} must exist in the local migration history`);
  assert.match(pondWeight,new RegExp(`public\\.${table}\\b`),`${table} is referenced by the pond and weight migration`);
 }
 for(const table of ['farm_inventory_items','farm_feeding_sessions','farm_production_expenses'])assert.match(latest,new RegExp(`create table public\\.${table}\\b`));
 assert.match(history,/create type public\.farm_member_role\b/);
 assert.match(latest,/private\.has_farm_permission\(/);
 assert.doesNotMatch(latest,/\b(drop table|truncate|delete from public\.farms|delete from auth\.users)\b/i);
 for(const table of ['farm_inventory_items','farm_inventory_purchases','farm_inventory_movements','farm_feeding_sessions','farm_feeding_session_items','farm_feeding_session_revisions','farm_production_expenses','farm_production_expense_allocations','farm_production_expense_reversals'])assert.match(latest,new RegExp(`alter table public\\.${table} enable row level security`));
 assert.match(latest,/revoke all on function public\.record_farm_feeding_session/);
 assert.match(latest,/grant execute on function public\.record_farm_feeding_session[^;]+to authenticated/);
});

async function withServer(router,run){const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}));const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}}

function adminRouter(email='aquagambia761@gmail.com',role='PLATFORM_ADMIN'){
 return adminRoutes.createAdminRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:adminId,email,app_metadata:{platform_role:role}}};next()},authorizeAdmin:(req,res,next)=>requirePlatformAdmin(req,res,next,()=>({AQUAGAMBIA_ADMIN_EMAIL:'aquagambia761@gmail.com'}))});
}

test('the configured administrator can enter Staff & Access while other metadata claims are denied',async()=>{
 await withServer(adminRouter(),async base=>{const response=await fetch(`${base}/session`);assert.equal(response.status,200);assert.equal((await response.json()).user.role,'PLATFORM_ADMIN')});
 await withServer(adminRouter('attacker@example.test'),async base=>{const response=await fetch(`${base}/session`);assert.equal(response.status,403)});
 await withServer(adminRouter('aquagambia761@gmail.com','STAFF'),async base=>{const response=await fetch(`${base}/session`);assert.equal(response.status,403)});
});

test('staff creation accepts only staff roles and no client-supplied farm identifier',async()=>{
 const router=adminRoutes.createAdminRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:adminId,email:'aquagambia761@gmail.com'},supabase:{rpc:async()=>{throw new Error('invalid input must not call database')}}};next()},authorizeAdmin:(_req,_res,next)=>next(),getAdminClient:()=>({from(){throw new Error('invalid input must not call database')}})});
 await withServer(router,async base=>{const response=await fetch(`${base}/staff/invitations`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({farmId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',email:'worker@example.test',fullName:'Worker One',role:'PLATFORM_ADMIN',permissions:{}})});assert.equal(response.status,400)});
});

test('obsolete marketplace, application and platform farm lifecycle routes are not mounted',()=>{
 const app=fs.readFileSync(path.join(root,'apps/api/src/app.js'),'utf8');
 assert.doesNotMatch(app,/applicationRoutes|adminPaymentRoutes|marketplaceRoutes|\/api\/v1\/applications|\/api\/v1\/marketplace/);
 const admin=fs.readFileSync(path.join(root,'apps/api/src/modules/admin/admin.routes.js'),'utf8');
 assert.doesNotMatch(admin,/applications|admin_set_farm_status|provision_approved_farm/);
});

test('foundation retirement migration is additive, revokes former client access, and initializes the farm atomically',()=>{
 const sql=fs.readFileSync(path.join(root,'supabase/migrations/202701070001_retire_platform_marketplace_access.sql'),'utf8');
 assert.match(sql,/revoke all on table public\.%I from anon, authenticated/i);
 assert.match(sql,/drop policy if exists %I on public\.%I/i);
 assert.match(sql,/admin_initialize_aqua_gambia_farm/);
 assert.match(sql,/private\.is_platform_admin\(\)/);
 assert.match(sql,/insert into public\.farm_memberships\(farm_id,user_id,role,is_active,permissions,created_by\)/i);
 assert.doesNotMatch(sql,/drop table|truncate\s|delete\s+from\s+public\.farms|delete\s+from\s+auth\.users/i);
});
