const test=require('node:test');
const assert=require('node:assert/strict');
const {requirePlatformAdmin}=require('../src/middleware/platform-admin.middleware');

function response(){
 return {statusCode:200,body:null,status(code){this.statusCode=code;return this;},json(value){this.body=value;return this;}};
}

test('platform admin middleware rejects missing identity',()=>{
 const res=response();let continued=false;
 requirePlatformAdmin({},res,()=>{continued=true;});
 assert.equal(res.statusCode,403);
 assert.equal(res.body.success,false);
 assert.equal(continued,false);
});

test('platform admin middleware rejects ordinary farm roles',()=>{
 const res=response();let continued=false;
 requirePlatformAdmin({auth:{user:{app_metadata:{role:'OWNER'}}}},res,()=>{continued=true;});
 assert.equal(res.statusCode,403);
 assert.equal(continued,false);
});

test('platform admin middleware accepts only trusted platform_role claim',()=>{
 const res=response();let continued=false;
 requirePlatformAdmin({auth:{user:{app_metadata:{platform_role:'PLATFORM_ADMIN'}}}},res,()=>{continued=true;});
 assert.equal(continued,true);
 assert.equal(res.statusCode,200);
});
