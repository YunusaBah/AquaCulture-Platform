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
});
function readEnv(source=process.env){
 const parsed=schema.safeParse(source);
 if(!parsed.success){const error=new Error('Invalid environment configuration');error.details=parsed.error.issues.map(({path,message})=>({path:path.join('.'),message}));throw error;}
 return parsed.data;
}
function getSecret(env=readEnv()){return env.SUPABASE_SECRET_KEY||env.SUPABASE_SERVICE_ROLE_KEY||null;}
module.exports={readEnv,getSecret};
