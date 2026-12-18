const express=require('express');
const {rateLimit}=require('express-rate-limit');
const {applicationSchema}=require('./application.schema');
const {getAdminSupabase}=require('../../config/supabase');
const router=express.Router();
const intakeLimit=rateLimit({windowMs:60*60*1000,limit:5,standardHeaders:'draft-8',legacyHeaders:false});
router.post('/',intakeLimit,async(req,res,next)=>{
 const parsed=applicationSchema.safeParse(req.body);
 if(!parsed.success)return res.status(400).json({success:false,message:'Please check the application details.',errors:parsed.error.issues.map(({path,message})=>({field:path.join('.'),message}))});
 try{
  const {data,error}=await getAdminSupabase().from('farm_applications').insert({
   farm_name:parsed.data.farmName,applicant_name:parsed.data.applicantName,email:parsed.data.email.toLowerCase(),
   phone:parsed.data.phone,location:parsed.data.location,farm_description:parsed.data.farmDescription,status:'PENDING',
  }).select('id,status,created_at').single();
  if(error)throw error;
  return res.status(201).json({success:true,message:'Your farm application has been received. Our team will contact you about the next steps.',application:data});
 }catch(error){return next(error);}
});
module.exports=router;
