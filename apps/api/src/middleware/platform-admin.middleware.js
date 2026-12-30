const {requireAuth}=require('./auth.middleware');
const {readEnv}=require('../config/env');

function requirePlatformAdmin(req,res,next,getEnv=readEnv){
 const role=req.auth?.user?.app_metadata?.platform_role;
 let allowedEmail;
 try{allowedEmail=getEnv().AQUAGAMBIA_ADMIN_EMAIL?.trim().toLowerCase();}catch{return res.status(503).json({success:false,message:'Administrator authentication is not configured'});}
 const email=typeof req.auth?.user?.email==='string'?req.auth.user.email.trim().toLowerCase():'';
 if(!allowedEmail)return res.status(503).json({success:false,message:'Administrator authentication is not configured'});
 if(role!=='PLATFORM_ADMIN'||email!==allowedEmail)return res.status(403).json({success:false,message:'Platform administrator access required'});
 return next();
}

module.exports={requirePlatformAdmin};
