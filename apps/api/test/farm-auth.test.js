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
