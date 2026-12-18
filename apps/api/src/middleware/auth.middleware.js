const {createUserSupabase}=require('../config/supabase');
async function requireAuth(req,res,next){
 const match=(req.get('authorization')||'').match(/^Bearer\\s+(.+)$/i);
 if(!match)return res.status(401).json({success:false,message:'Authentication required'});
 try{
  const supabase=createUserSupabase(match[1]);
  const {data,error}=await supabase.auth.getUser(match[1]);
  if(error||!data.user)return res.status(401).json({success:false,message:'Invalid or expired access token'});
  req.auth={user:data.user,supabase};return next();
 }catch(error){return next(error);}
}
module.exports={requireAuth};
