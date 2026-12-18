const test=require('node:test');
const assert=require('node:assert/strict');
const {applicationSchema}=require('../src/modules/applications/application.schema');
test('valid farm application passes validation',()=>{
 const result=applicationSchema.safeParse({farmName:'River Farm',applicantName:'Awa Jallow',email:'awa@example.com',phone:'+220 123 4567',location:'Brikama'});
 assert.equal(result.success,true);
});
test('invalid email and client-supplied status are rejected',()=>{
 const result=applicationSchema.safeParse({farmName:'River Farm',applicantName:'Awa Jallow',email:'bad-email',phone:'+220 123 4567',location:'Brikama',status:'APPROVED'});
 assert.equal(result.success,false);
});
