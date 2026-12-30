const test=require('node:test');
const assert=require('node:assert/strict');
const {readEnv,getSecret}=require('../src/config/env');

const production={
 NODE_ENV:'production',PORT:'5000',CORS_ORIGIN:'https://farm.example.test,https://admin.example.test',
 SUPABASE_URL:'https://project.supabase.co',SUPABASE_PUBLISHABLE_KEY:'public-placeholder',SUPABASE_SECRET_KEY:'server-placeholder',
 SUPABASE_INVITE_REDIRECT_URL:'https://farm.example.test/auth/callback',
 AQUAGAMBIA_ADMIN_EMAIL:'aquagambia761@gmail.com',
};

test('production configuration accepts exact HTTPS origins and server-only keys',()=>{
 const env=readEnv(production);
 assert.equal(env.CORS_ORIGIN,production.CORS_ORIGIN);
 assert.equal(getSecret(env),'server-placeholder');
});

test('production configuration rejects missing server credentials and localhost origins',()=>{
 assert.throws(()=>readEnv({...production,SUPABASE_SECRET_KEY:'',SUPABASE_SERVICE_ROLE_KEY:''}),error=>error.details.some(issue=>issue.path==='SUPABASE_SECRET_KEY'));
 assert.throws(()=>readEnv({...production,CORS_ORIGIN:'http://localhost:5173'}),error=>error.details.some(issue=>issue.path==='CORS_ORIGIN'));
 assert.throws(()=>readEnv({...production,SUPABASE_INVITE_REDIRECT_URL:''}),error=>error.details.some(issue=>issue.path==='SUPABASE_INVITE_REDIRECT_URL'));
 assert.throws(()=>readEnv({...production,SUPABASE_INVITE_REDIRECT_URL:'http://localhost:5173/auth/callback'}),error=>error.details.some(issue=>issue.path==='SUPABASE_INVITE_REDIRECT_URL'));
});

test('development configuration keeps local origins and optional keys',()=>{
 const env=readEnv({NODE_ENV:'development',CORS_ORIGIN:'http://localhost:5173'});
 assert.equal(env.CORS_ORIGIN,'http://localhost:5173');
 assert.equal(getSecret(env),null);
});
