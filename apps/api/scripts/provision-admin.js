const path=require('node:path');
require('dotenv').config({path:path.join(__dirname,'..','.env')});
const readline=require('node:readline');
const {readEnv}=require('../src/config/env');
const {getAdminSupabase}=require('../src/config/supabase');

function readHidden(label){
 if(!process.stdin.isTTY||typeof process.stdin.setRawMode!=='function')throw new Error('Run this command in an interactive terminal so the password can stay hidden.');
 return new Promise((resolve,reject)=>{
  process.stdout.write(label);
  readline.emitKeypressEvents(process.stdin);
  process.stdin.setRawMode(true);process.stdin.resume();
  let value='';
  const cleanup=()=>{process.stdin.off('keypress',onKey);process.stdin.setRawMode(false);process.stdin.pause();process.stdout.write('\n');};
  const onKey=(text,key={})=>{
   if(key.ctrl&&key.name==='c'){cleanup();reject(new Error('Provisioning cancelled.'));return;}
   if(key.name==='return'||key.name==='enter'){cleanup();resolve(value);return;}
   if(key.name==='backspace'){value=value.slice(0,-1);return;}
   if(text&&!key.ctrl&&!key.meta)value+=text;
  };
  process.stdin.on('keypress',onKey);
 });
}

async function findUserByEmail(admin,email){
 let page=1;
 while(true){
  const {data,error}=await admin.auth.admin.listUsers({page,perPage:1000});
  if(error)throw new Error('Could not safely check for an existing Auth account.');
  const found=(data?.users||[]).find(user=>user.email?.trim().toLowerCase()===email);
  if(found)return found;
  if((data?.users||[]).length<1000||data?.nextPage===null) return null;
  page+=1;
 }
}

function validateAdminPassword(password){
 if(password.length<8)return 'Use at least 8 characters.';
 if(!/[A-Z]/.test(password))return 'Include at least one uppercase letter (A-Z).';
 if(!/[a-z]/.test(password))return 'Include at least one lowercase letter (a-z).';
 return null;
}

async function main(){
 const env=readEnv();
 const email=env.AQUAGAMBIA_ADMIN_EMAIL?.trim().toLowerCase();
 if(!email)throw new Error('Set AQUAGAMBIA_ADMIN_EMAIL in apps/api/.env first.');
 const admin=getAdminSupabase();
 const existing=await findUserByEmail(admin,email);
 if(process.argv.includes('--check')){
  console.log(existing?.app_metadata?.platform_role==='PLATFORM_ADMIN'?'Configured administrator exists.':'No configured administrator role was found.');return;
 }
 if(existing){
  if(existing.app_metadata?.platform_role==='PLATFORM_ADMIN'){
   console.log('The configured AquaGambia administrator is already provisioned. No Auth account was changed.');return;
  }
  throw new Error('An Auth account already uses the configured administrator email and is not an administrator. No existing Auth user was modified. Review it manually before proceeding.');
 }
 const password=await readHidden('New administrator password (hidden): ');
 const confirm=await readHidden('Confirm administrator password (hidden): ');
 if(password!==confirm)throw new Error('Passwords do not match. No account was created.');
 const passwordError=validateAdminPassword(password);
 if(passwordError)throw new Error(`${passwordError} No account was created.`);
 const {data,error}=await admin.auth.admin.createUser({email,password,email_confirm:true,app_metadata:{platform_role:'PLATFORM_ADMIN'},user_metadata:{full_name:'AquaGambia Administrator'}});
 if(error){
  const raced=await findUserByEmail(admin,email);
  if(raced?.app_metadata?.platform_role==='PLATFORM_ADMIN'){
   console.log('The configured AquaGambia administrator was provisioned concurrently. No additional account was created.');return;
  }
  throw new Error('Supabase could not create the administrator account. Check server configuration and Auth policy.');
 }
 if(!data?.user?.id)throw new Error('Supabase returned no administrator account. Verify Auth before retrying.');
 console.log('AquaGambia administrator provisioned. The password was not displayed or stored by this script.');
}

if(require.main===module)main().catch(error=>{console.error(error.message);process.exitCode=1;});
module.exports={validateAdminPassword};
