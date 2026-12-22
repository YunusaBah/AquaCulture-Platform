const test=require('node:test');
const assert=require('node:assert/strict');
const express=require('express');
const marketplaceRoutes=require('../src/modules/marketplace/marketplace.routes');

async function withServer(router,run){const app=express();app.use(express.json());app.use(router);app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message||'Internal error'}));const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));try{return await run(`http://127.0.0.1:${server.address().port}`)}finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}}
function routerFor(role='CUSTOMER',options={}){return marketplaceRoutes.createMarketplaceRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:'user-id',app_metadata:{platform_role:role},user_metadata:{platform_role:'PLATFORM_ADMIN'}},supabase:{rpc:async()=>{options.rpcCalled=true;return {data:{},error:null}}}};next()},getAdminClient:()=>{options.adminCalled=true;return {from(){throw new Error('unexpected database access')}}}})}

const farmId='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const listingId='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const uploadPath=`${farmId}/${listingId}/cccccccc-cccc-4ccc-8ccc-cccccccccccc.jpg`;
function uploadRouter({role='OWNER',permission=false,active=true,listingFarmId=farmId,missingMembership=false,missingListing=false,storageFile=true,fileMetadata={size:1024,mimetype:'image/jpeg'}}={},state={}){
 const membership={farm_id:farmId,role,is_active:active,permissions:{'marketplace.manage':permission}};
 const supabase={from(table){const query={filters:{},select(){return this},eq(key,value){this.filters[key]=value;return this},maybeSingle:async()=>{
  if(table==='farm_memberships')return {data:missingMembership?null:membership,error:null};
  if(table==='marketplace_listings')return {data:missingListing||query.filters.farm_id!==listingFarmId?null:{id:listingId,farm_id:listingFarmId},error:null};
  return {data:null,error:null};
 },insert(value){state.inserted=value;return this},single:async()=>({data:{id:'image-id',...state.inserted,sort_order:0},error:null})};return query},rpc:async()=>({data:{},error:null})};
 return marketplaceRoutes.createMarketplaceRouter({
  authenticate:(req,_res,next)=>{req.auth={user:{id:'actor-id'},supabase};next()},
  getAdminClient:()=>({storage:{from(bucket){
   assert.equal(bucket,'marketplace-products');
   return {
    createSignedUploadUrl:async(path)=>{state.adminCalled=true;state.uploadPath=path;return {data:{token:'upload-token',signedUrl:'https://storage.invalid/upload'},error:null}},
    list:async(folder,options)=>{state.adminCalled=true;state.listFolder=folder;state.search=options.search;return {data:storageFile?[{name:options.search,metadata:fileMetadata}]:[],error:null}}
   }
  }}})
 })
}
const imageBody={contentType:'image/jpeg',size:1024,altText:'Fresh tilapia'};
async function uploadIntent(base,id=listingId,body=imageBody){return fetch(`${base}/farm/listings/${id}/images/upload-intent`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})}
async function completeUpload(base,id=listingId,path=uploadPath){return fetch(`${base}/farm/listings/${id}/images/complete`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({path,altText:'Fresh tilapia'})})}

test('invalid marketplace checkout is rejected before calling the order RPC',async()=>{const state={};await withServer(routerFor('CUSTOMER',state),async base=>{const response=await fetch(`${base}/orders`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({items:[]})});assert.equal(response.status,400);assert.equal(state.rpcCalled,undefined)})});
test('guest checkout is rejected by backend authentication before request validation or database access',async()=>{let adminCalled=false;const router=marketplaceRoutes.createMarketplaceRouter({getAdminClient:()=>{adminCalled=true;throw new Error('database must not be called')}});await withServer(router,async base=>{const response=await fetch(`${base}/orders`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({items:[]})});assert.equal(response.status,401);assert.equal(adminCalled,false)})});
test('marketplace administrator APIs reject a customer even when user metadata claims admin',async()=>{const state={};await withServer(routerFor('CUSTOMER',state),async base=>{const response=await fetch(`${base}/admin/summary`);assert.equal(response.status,403);assert.equal(state.adminCalled,undefined)})});
test('marketplace administrator APIs accept only the trusted app metadata role',async()=>{const state={};const admin=marketplaceRoutes.createMarketplaceRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:'admin-id',app_metadata:{platform_role:'PLATFORM_ADMIN'}}};next()},getAdminClient:()=>({from(){return {select(){return this},eq(){return this},then(resolve){resolve({count:0,error:null})}}}})});await withServer(admin,async base=>{const response=await fetch(`${base}/admin/summary`);assert.notEqual(response.status,403)})});
test('malformed product ids do not reach the database',async()=>{const state={};await withServer(routerFor('CUSTOMER',state),async base=>{const response=await fetch(`${base}/listings/not-a-uuid`);assert.equal(response.status,400);assert.equal(state.adminCalled,undefined)})});
test('marketplace managers receive no private farm contact settings',async()=>{const options={};const router=marketplaceRoutes.createMarketplaceRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:'manager-id'},supabase:{from(table){assert.equal(table,'farm_memberships');return {select(){return this},eq(){return this},maybeSingle:async()=>({data:{farm_id:'farm-id',role:'MANAGER',is_active:true,permissions:{'marketplace.manage':true}},error:null})}}}};next()},getAdminClient:()=>{options.adminCalled=true;throw new Error('unexpected admin client access')}});await withServer(router,async base=>{const response=await fetch(`${base}/farm/contact-settings`);assert.equal(response.status,200);const body=await response.json();assert.equal(body.canManage,false);assert.equal(body.settings.public_phone,null);assert.equal(options.adminCalled,undefined)})});

test('anonymous users cannot request marketplace image upload intents',async()=>{let adminCalled=false;const router=marketplaceRoutes.createMarketplaceRouter({getAdminClient:()=>{adminCalled=true;throw new Error('admin storage must not be called')}});await withServer(router,async base=>{const response=await uploadIntent(base);assert.equal(response.status,401);assert.equal(adminCalled,false)})});
for(const scenario of [
 ['unrelated customer',{role:'CUSTOMER'}],['worker',{role:'WORKER'}],['inactive owner',{role:'OWNER',active:false}],['manager without marketplace.manage',{role:'MANAGER',permission:false}],['missing membership',{missingMembership:true}],
])test(`image upload intent rejects ${scenario[0]} before privileged storage access`,async()=>{const state={};await withServer(uploadRouter(scenario[1],state),async base=>{const response=await uploadIntent(base);assert.equal(response.status,403);assert.equal(state.adminCalled,undefined)})});
for(const scenario of [['farm owner',{role:'OWNER'}],['delegated marketplace manager',{role:'MANAGER',permission:true}]])test(`${scenario[0]} can request a server-generated image upload`,async()=>{const state={};await withServer(uploadRouter(scenario[1],state),async base=>{const response=await uploadIntent(base);assert.equal(response.status,201);const body=await response.json();assert.match(body.path,new RegExp(`^${farmId}/${listingId}/[0-9a-f-]+\\.jpg$`));assert.equal(state.adminCalled,true);assert.equal(state.uploadPath,body.path)})});
test('cross-farm listing access is rejected before privileged storage access',async()=>{const state={};await withServer(uploadRouter({role:'OWNER',listingFarmId:'dddddddd-dddd-4ddd-8ddd-dddddddddddd'},state),async base=>{const response=await uploadIntent(base);assert.equal(response.status,403);assert.equal(state.adminCalled,undefined)})});
test('unauthorized image completion is rejected before privileged storage access',async()=>{const state={};await withServer(uploadRouter({role:'WORKER'},state),async base=>{const response=await completeUpload(base);assert.equal(response.status,403);assert.equal(state.adminCalled,undefined)})});
test('image completion rejects arbitrary and cross-listing storage paths before privileged access',async()=>{for(const path of [`${farmId}/${listingId}/nested/other.jpg`,`eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee/${listingId}/cccccccc-cccc-4ccc-8ccc-cccccccccccc.jpg`,`${farmId}/dddddddd-dddd-4ddd-8ddd-dddddddddddd/cccccccc-cccc-4ccc-8ccc-cccccccccccc.jpg`]){const state={};await withServer(uploadRouter({},state),async base=>{const response=await completeUpload(base,listingId,path);assert.equal(response.status,403);assert.equal(state.adminCalled,undefined)})}});
test('authorized image completion verifies the uploaded object then creates its image record',async()=>{const state={};await withServer(uploadRouter({},state),async base=>{const response=await completeUpload(base);assert.equal(response.status,201);const body=await response.json();assert.equal(body.image.storage_path,uploadPath);assert.equal(state.listFolder,`${farmId}/${listingId}`);assert.equal(state.search,uploadPath.split('/')[2]);assert.equal(state.inserted.listing_id,listingId)})});
test('image completion rejects missing objects and disallowed uploaded metadata',async()=>{for(const options of [{storageFile:false},{fileMetadata:{size:5*1024*1024+1,mimetype:'image/jpeg'}},{fileMetadata:{size:1024,mimetype:'image/png'}}]){const state={};await withServer(uploadRouter(options,state),async base=>{const response=await completeUpload(base);assert.equal(response.status,400);assert.equal(state.inserted,undefined)})}});
