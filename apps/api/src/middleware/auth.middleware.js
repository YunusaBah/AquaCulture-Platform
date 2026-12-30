const {createUserSupabase}=require('../config/supabase');
const {getAdminSupabase}=require('../config/supabase');
const {readEnv}=require('../config/env');

function authError(status,message,code){return {success:false,message,code};}

function createAuthMiddleware({createSupabase=createUserSupabase,getAdminClient=getAdminSupabase,getEnv=readEnv}={}){
 async function requireIdentity(req,res,next){
  const match=(req.get('authorization')||'').match(/^Bearer\s+(.+)$/i);
  if(!match)return res.status(401).json(authError(401,'Authentication required.','AUTH_REQUIRED'));
  try{
   // getUser calls Supabase Auth to validate the token and retrieve its identity;
   // the untrusted JWT payload is never used as the source of user fields.
   const supabase=createSupabase(match[1]);
   const {data,error}=await supabase.auth.getUser(match[1]);
   if(error||!data?.user)return res.status(401).json(authError(401,'Invalid, expired or revoked session.','AUTH_INVALID'));
   let allowedAdminEmail='';
   try{allowedAdminEmail=getEnv().AQUAGAMBIA_ADMIN_EMAIL?.trim().toLowerCase()||'';}catch{}
   const user=data.user;
   const email=typeof user.email==='string'?user.email.trim().toLowerCase():'';
   const isPlatformAdmin=Boolean(allowedAdminEmail&&email===allowedAdminEmail&&user.app_metadata?.platform_role==='PLATFORM_ADMIN');
   req.auth={user,supabase,isPlatformAdmin,isAuthorizedStaff:false};
   return next();
  }catch(error){return next(error);}
 }

 async function requireAuth(req,res,next){
  return requireIdentity(req,res,async error=>{
   if(error)return next(error);
   if(req.auth.isPlatformAdmin)return next();
   const staffMarker=req.auth.user.app_metadata?.aquagambia_staff_authorized===true;
   if(!staffMarker)return res.status(403).json(authError(403,'This account has not been authorized by AquaGambia.','ACCOUNT_UNAUTHORIZED'));
   try{
    const {data,error:membershipError}=await getAdminClient().from('farm_memberships')
     .select('id,farm_id,role,is_active,farms!inner(status)')
     .eq('user_id',req.auth.user.id).eq('is_active',true).in('role',['MANAGER','WORKER'])
     .eq('farms.status','ACTIVE').limit(1).maybeSingle();
    if(membershipError)throw membershipError;
    if(!data)return res.status(403).json(authError(403,'This account has no active administrator-authorized staff membership.','ACCOUNT_UNAUTHORIZED'));
    req.auth.isAuthorizedStaff=true;
    req.auth.staffMembership=data;
    return next();
   }catch(error){return next(error);}
  });
 }
 return {requireIdentity,requireAuth};
}

const middleware=createAuthMiddleware();
module.exports={...middleware,createAuthMiddleware};
