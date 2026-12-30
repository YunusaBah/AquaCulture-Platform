const test=require('node:test');
const assert=require('node:assert/strict');
const app=require('../src/app');
const fs=require('node:fs');
const path=require('node:path');

test('local Supabase Auth disables public signup',()=>{
 const config=fs.readFileSync(path.join(__dirname,'../../../supabase/config.toml'),'utf8');
 assert.match(config,/\[auth\][\s\S]*?enable_signup\s*=\s*false/);
});

test('API identifies the Aqua Gambia single-farm product',async t=>{
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));t.after(()=>new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve())));
 const base=`http://127.0.0.1:${server.address().port}`;
 const root=await fetch(base);assert.equal(root.status,200);assert.equal((await root.json()).message,'Aqua Gambia API');
 const health=await fetch(`${base}/api/v1/health/live`);assert.equal(health.status,200);
});

test('obsolete public marketplace and onboarding API paths return 404',async t=>{
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));t.after(()=>new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve())));
 const base=`http://127.0.0.1:${server.address().port}`;
 for(const path of ['/api/v1/marketplace/listings','/api/v1/marketplace/customer-register','/api/v1/applications']){const response=await fetch(`${base}${path}`);assert.equal(response.status,404,path)}
});

test('private farm workspace and administrator APIs reject anonymous access',async t=>{
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve));t.after(()=>new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve())));
 const base=`http://127.0.0.1:${server.address().port}`;
 assert.equal((await fetch(`${base}/api/v1/farm/workspace`)).status,401);
 assert.equal((await fetch(`${base}/api/v1/admin/session`)).status,401);
});
