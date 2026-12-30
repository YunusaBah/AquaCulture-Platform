const test=require('node:test');
const assert=require('node:assert/strict');
const {safeDiagnostic,apiErrorStatus}=require('../src/app');

test('database diagnostics preserve relation and schema-cache details',()=>{
 assert.equal(safeDiagnostic("Could not find the table 'public.farm_staff_invitations' in the schema cache"),"Could not find the table 'public.farm_staff_invitations' in the schema cache");
});

test('missing PostgREST tables are classified as database readiness errors',()=>{
 assert.equal(apiErrorStatus({code:'PGRST205'}),503);
 assert.equal(apiErrorStatus({code:'PGRST202'}),503);
 assert.equal(apiErrorStatus({status:401,code:'PGRST205'}),401);
});

test('database diagnostics redact credentials, URLs and email addresses',()=>{
 const value=safeDiagnostic('Bearer abcdefghijklmnop password=hidden service_role_key=secret https://project.supabase.co?token=abc staff@example.com');
 assert.match(value,/Bearer \[redacted\]/);
 assert.match(value,/password=\[redacted\]/);
 assert.match(value,/service_role_key=\[redacted\]/);
 assert.match(value,/\[url redacted\]/);
 assert.match(value,/\[email redacted\]/);
 assert.doesNotMatch(value,/abcdefghijklmnop|hidden|secret|staff@example.com/);
});

test('database diagnostics are bounded and ignore non-string values',()=>{
 assert.equal(safeDiagnostic({message:'private'}),undefined);
 assert.equal(safeDiagnostic('x'.repeat(700)).length,500);
});
