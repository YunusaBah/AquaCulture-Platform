const test=require('node:test');
const assert=require('node:assert/strict');
const {createApp}=require('../src/app');
test('live health endpoint reports alive',async()=>{
 const server=createApp().listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{const response=await fetch(`http://127.0.0.1:${server.address().port}/api/v1/health/live`);const body=await response.json();assert.equal(response.status,200);assert.equal(body.status,'alive');}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
});
test('unknown API routes return 404',async()=>{
 const server=createApp().listen(0);await new Promise(resolve=>server.once('listening',resolve));
 try{const response=await fetch(`http://127.0.0.1:${server.address().port}/api/v1/unknown`);assert.equal(response.status,404);}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()));}
});
