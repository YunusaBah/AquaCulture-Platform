const { z } = require('zod');
const schema = z.object({
 NODE_ENV:z.enum(['development','test','production']).default('development'),
 PORT:z.coerce.number().int().positive().max(65535).default(5000),
 CORS_ORIGIN:z.string().default('http://localhost:5173'),
 SUPABASE_URL:z.string().url().optional(),
 SUPABASE_PUBLISHABLE_KEY:z.string().optional(),
 SUPABASE_SECRET_KEY:z.string().optional(),
 SUPABASE_SERVICE_ROLE_KEY:z.string().optional(),
 SUPABASE_INVITE_REDIRECT_URL:z.string().url().optional(),
 AQUAGAMBIA_ADMIN_EMAIL:z.string().trim().toLowerCase().email().optional(),
}).superRefine((value,context)=>{
 if(value.NODE_ENV!=='production')return;
 for(const key of ['SUPABASE_URL','SUPABASE_PUBLISHABLE_KEY']){
  if(!value[key])context.addIssue({code:'custom',path:[key],message:'is required in production'});
 }
 if(!value.SUPABASE_SECRET_KEY&&!value.SUPABASE_SERVICE_ROLE_KEY){
  context.addIssue({code:'custom',path:['SUPABASE_SECRET_KEY'],message:'a server-only Supabase secret or service-role key is required in production'});
 }
 if(!value.SUPABASE_INVITE_REDIRECT_URL){
  context.addIssue({code:'custom',path:['SUPABASE_INVITE_REDIRECT_URL'],message:'is required in production so owner and staff invitations return to the application'});
 }
 if(!value.AQUAGAMBIA_ADMIN_EMAIL)context.addIssue({code:'custom',path:['AQUAGAMBIA_ADMIN_EMAIL'],message:'is required for administrator authentication'});
 for(const key of ['SUPABASE_URL','SUPABASE_INVITE_REDIRECT_URL']){
  if(!value[key])continue;
  let safe=false;
  try{
   const url=new URL(value[key]);
   const hostname=url.hostname.toLowerCase().replace(/^\[|\]$/g,'');
   safe=url.protocol==='https:'&&!['localhost','127.0.0.1','::1'].includes(hostname);
   if(safe&&key==='SUPABASE_INVITE_REDIRECT_URL'){
    const allowedOrigins=value.CORS_ORIGIN.split(',').map(origin=>origin.trim()).filter(Boolean);
    safe=allowedOrigins.includes(url.origin);
   }
  }catch{}
  if(!safe){
   context.addIssue({code:'custom',path:[key],message:key==='SUPABASE_INVITE_REDIRECT_URL'?'must use an HTTPS origin listed in CORS_ORIGIN':'must use HTTPS and cannot use localhost in production'});
  }
 }
 const origins=value.CORS_ORIGIN.split(',').map(origin=>origin.trim()).filter(Boolean);
 if(!origins.length){context.addIssue({code:'custom',path:['CORS_ORIGIN'],message:'at least one production web origin is required'});return;}
 for(const origin of origins){
  try{
   const url=new URL(origin);
   const hostname=url.hostname.toLowerCase().replace(/^\[|\]$/g,'');
   if(url.protocol!=='https:'||url.origin!==origin||['localhost','127.0.0.1','::1'].includes(hostname))throw new Error();
  }catch{
   context.addIssue({code:'custom',path:['CORS_ORIGIN'],message:'production origins must be valid HTTPS origins and cannot use localhost'});
   break;
  }
 }
});
function readEnv(source=process.env){
 const parsed=schema.safeParse(source);
 if(!parsed.success){const error=new Error('Invalid environment configuration');error.details=parsed.error.issues.map(({path,message})=>({path:path.join('.'),message}));throw error;}
 return parsed.data;
}
function getSecret(env=readEnv()){return env.SUPABASE_SECRET_KEY||env.SUPABASE_SERVICE_ROLE_KEY||null;}
module.exports={readEnv,getSecret};
