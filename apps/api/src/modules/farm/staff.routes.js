const express=require('express');
const {requireIdentity}=require('../../middleware/auth.middleware');
const {getAdminSupabase}=require('../../config/supabase');

const router=express.Router();
router.post('/invitations/accept',requireIdentity,async(req,res,next)=>{
 try{
  const {data,error}=await req.auth.supabase.rpc('accept_farm_staff_invitation');
  if(error){const status=error.code==='42501'?403:error.code==='P0002'?404:error.code==='23505'?409:500;return res.status(status).json({success:false,message:status===403?'You are not authorized to accept this staff invitation.':status===404?'No active administrator invitation was found.':status===409?'This account already has a farm membership.':'Staff invitation could not be accepted.'});}
  const admin=getAdminSupabase();
  const {data:userResult,error:userError}=await admin.auth.admin.getUserById(req.auth.user.id);
  if(userError||!userResult?.user||userResult.user.app_metadata?.platform_role==='PLATFORM_ADMIN')return res.status(503).json({success:false,message:'Staff account authorization could not be confirmed.'});
  const {error:metadataError}=await admin.auth.admin.updateUserById(req.auth.user.id,{app_metadata:{...(userResult.user.app_metadata||{}),aquagambia_staff_authorized:true}});
  if(metadataError)return res.status(503).json({success:false,message:'Staff account authorization could not be confirmed.'});
  return res.json({success:true,farmId:data});
 }catch(error){return next(error);}
});
module.exports=router;
