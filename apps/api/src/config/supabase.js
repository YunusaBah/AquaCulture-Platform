const {createClient}=require('@supabase/supabase-js');
const {readEnv,getSecret}=require('./env');
let adminClient;
function getAdminSupabase(){
 if(adminClient)return adminClient;
 const env=readEnv(),secret=getSecret(env);
 if(!env.SUPABASE_URL||!secret){const error=new Error('Supabase server configuration is incomplete');error.status=503;throw error;}
 adminClient=createClient(env.SUPABASE_URL,secret,{auth:{autoRefreshToken:false,persistSession:false,detectSessionInUrl:false}});
 return adminClient;
}
function createUserSupabase(token){
 const env=readEnv();
 if(!env.SUPABASE_URL||!env.SUPABASE_PUBLISHABLE_KEY){const error=new Error('Supabase public configuration is incomplete');error.status=503;throw error;}
 return createClient(env.SUPABASE_URL,env.SUPABASE_PUBLISHABLE_KEY,{global:{headers:{Authorization:`Bearer ${token}`}},auth:{autoRefreshToken:false,persistSession:false,detectSessionInUrl:false}});
}
module.exports={getAdminSupabase,createUserSupabase};
