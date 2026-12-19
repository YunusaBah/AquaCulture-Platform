const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {requirePlatformAdmin}=require('../../middleware/platform-admin.middleware');
const {getAdminSupabase}=require('../../config/supabase');

const router=express.Router();
router.use(requireAuth,requirePlatformAdmin);

// Payment evidence is private to platform administrators. Never expose it through
// the public application response or farm-facing APIs.
router.get('/applications/:applicationId/payments',async(req,res,next)=>{
 const parsed=z.string().uuid().safeParse(req.params.applicationId);
 if(!parsed.success)return res.status(400).json({success:false,message:'Invalid application ID'});
 try{
  const client=getAdminSupabase();
  const {data:application,error:applicationError}=await client.from('farm_applications')
   .select('id').eq('id',parsed.data).maybeSingle();
  if(applicationError)throw applicationError;
  if(!application)return res.status(404).json({success:false,message:'Application not found'});
  const {data,error}=await client.from('application_payments')
   .select('id,application_id,amount,currency,payment_method,payment_reference,evidence_url,status,admin_notes,submitted_at,verified_by,verified_at')
   .eq('application_id',parsed.data).order('submitted_at',{ascending:false}).limit(100);
  if(error)throw error;
  return res.json({success:true,payments:data});
 }catch(error){return next(error);}
});

module.exports=router;
