const {requireAuth}=require('./auth.middleware');

function requirePlatformAdmin(req,res,next){
 const role=req.auth?.user?.app_metadata?.platform_role;
 if(role!=='PLATFORM_ADMIN')return res.status(403).json({success:false,message:'Platform administrator access required'});
 return next();
}

module.exports={requirePlatformAdmin};
