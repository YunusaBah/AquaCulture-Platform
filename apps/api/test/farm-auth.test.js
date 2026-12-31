const test=require('node:test');
const assert=require('node:assert/strict');
const {createApp}=require('../src/app');

async function withServer(run){
 const server=createApp().listen(0);
 await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

test('farm workspace requires authentication',async()=>{
 await withServer(async base=>{
  const response=await fetch(`${base}/api/v1/farm/workspace`);
  assert.equal(response.status,401);
  assert.equal((await response.json()).success,false);
 });
});

test('pond listing and creation require authentication',async()=>{
 await withServer(async base=>{
  const list=await fetch(`${base}/api/v1/farm/ponds`);
  assert.equal(list.status,401);
  const create=await fetch(`${base}/api/v1/farm/ponds`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'Pond A'})});
  assert.equal(create.status,401);
 });
});

test('farm profile updates require authentication',async()=>{
 await withServer(async base=>{
  const response=await fetch(`${base}/api/v1/farm/profile`,{method:'PATCH',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'Farm A',location:'Banjul'})});
  assert.equal(response.status,401);
 });
});

test('staff, water management and dashboard routes require authentication',async()=>{
 await withServer(async base=>{
  const paths=['/staff','/staff/invitations','/staff/invitations/accept','/water/management','/water/change-schedules','/water/changes','/dashboard','/pond-management/overview','/weight-monitoring','/weight-monitoring/batches/00000000-0000-4000-8000-000000000000'];
  for(const path of paths){
   const response=await fetch(`${base}/api/v1/farm${path}`);
   assert.equal(response.status,401,`${path} should require a bearer token`);
  }
  for(const [path,method] of [['/staff/invitations','POST'],['/staff/invitations/accept','POST'],['/staff/invitations/00000000-0000-4000-8000-000000000000/revoke','POST'],['/staff/members/00000000-0000-4000-8000-000000000000/permissions','PUT'],['/staff/members/00000000-0000-4000-8000-000000000000/status','PATCH'],['/water/change-schedules','PUT'],['/water/changes','POST']]){
   const response=await fetch(`${base}/api/v1/farm${path}`,{method,headers:{'Content-Type':'application/json'},body:'{}'});
   assert.equal(response.status,401,`${method} ${path} should require a bearer token`);
  }
 });
});
