const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {validateAdminPassword}=require('../scripts/provision-admin');

test('administrator password accepts eight characters with uppercase and lowercase letters',()=>{
 assert.equal(validateAdminPassword('Abcdefg1'),null);
});

test('administrator password rejects fewer than eight characters',()=>{
 assert.match(validateAdminPassword('Abcdef1'),/at least 8 characters/);
});

test('administrator password requires an uppercase ASCII letter',()=>{
 assert.match(validateAdminPassword('abcdefgh1'),/uppercase letter \(A-Z\)/);
});

test('administrator password requires a lowercase ASCII letter',()=>{
 assert.match(validateAdminPassword('ABCDEFGH1'),/lowercase letter \(a-z\)/);
});

test('administrator password accepts longer mixed-case values without requiring digits or symbols',()=>{
 assert.equal(validateAdminPassword('Aabcdefgh'),null);
});

test('local Supabase Auth accepts eight-character passwords without extra character classes',()=>{
 const config=fs.readFileSync(path.join(__dirname,'../../..','supabase/config.toml'),'utf8');
 assert.match(config,/minimum_password_length = 8/);
 assert.match(config,/password_requirements = ""/);
});
