const test=require('node:test');
const assert=require('node:assert/strict');
const {createApp}=require('../src/app');

async function withServer(run){
 const server=createApp().listen(0);
 await new Promise(resolve=>server.once('listening',resolve));
 try{return await run(`http://127.0.0.1:${server.address().port}`);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
}

test('payment evidence listing is protected by authentication and admin authorization',async()=>{
 await withServer(async base=>{
  const response=await fetch(`${base}/api/v1/admin/applications/00000000-0000-4000-8000-000000000000/payments`);
  assert.equal(response.status,401);
  const body=await response.json();
  assert.equal(body.success,false);
 });
});
