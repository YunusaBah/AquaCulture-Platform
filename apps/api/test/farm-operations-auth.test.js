const test=require('node:test');
const assert=require('node:assert/strict');
const {createApp}=require('../src/app');

async function withServer(run){
 const server=createApp().listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

test('all farm operations endpoints require authentication',async()=>{
 await withServer(async base=>{
  const paths=['/species','/stocking','/feeding','/feeding/manual','/feeding/00000000-0000-4000-8000-000000000000/lots','/inventory','/feed-lots','/pond-lifecycle','/production-costs','/production-costs/daily?day=2026-01-01','/production-costs/period','/production-costs/reconciliation','/production-costs/export.csv','/production-costs/mortality','/production-costs/harvest','/production-costs/expenses','/production-costs/expenses/export.csv','/production-costs/expenses/00000000-0000-4000-8000-000000000000','/water-quality','/water-quality/thresholds','/mortality','/harvest','/population','/population/movements','/reports','/activity'];
  for(const path of paths){
   const response=await fetch(`${base}/api/v1/farm/operations${path}`);
   assert.equal(response.status,401,`${path} should require a bearer token`);
   assert.equal((await response.json()).success,false);
  }
 });
});

test('farm operation writes require authentication before accepting payloads',async()=>{
 await withServer(async base=>{
  const paths=['/species','/stocking','/feeding','/feeding/daily','/feeding/00000000-0000-4000-8000-000000000000','/feeding/manual','/feed-lots','/production-batches/00000000-0000-4000-8000-000000000000/close','/production-costs/expenses','/production-costs/expenses/00000000-0000-4000-8000-000000000000/reversals','/inventory','/water-quality','/water-quality/thresholds','/mortality','/harvest','/population/adjustments'];
  for(const path of paths){
   const response=await fetch(`${base}/api/v1/farm/operations${path}`,{method:path.endsWith('thresholds')?'PUT':'POST',headers:{'Content-Type':'application/json'},body:'{}'});
   assert.equal(response.status,401,`${path} should reject unauthenticated writes`);
  }
 });
});

test('new inventory, feeding, and production cost endpoints require authentication',async()=>{
 await withServer(async base=>{
  for(const path of ['/inventory','/inventory/00000000-0000-4000-8000-000000000000','/feeding','/feeding/ponds','/feeding/feed-sizes','/production-costs']){
   const response=await fetch(`${base}/api/v1/farm/resources${path}`);
   assert.equal(response.status,401,`${path} should require an authenticated farm session`);
  }
  for(const [path,method] of [['/inventory','POST'],['/feeding','POST'],['/production-costs','POST']]){
   const response=await fetch(`${base}/api/v1/farm/resources${path}`,{method,headers:{'Content-Type':'application/json'},body:'{}'});
   assert.equal(response.status,401,`${method} ${path} must reject unauthenticated writes before processing input`);
  }
 });
});
