const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {requirePlatformAdmin}=require('../../middleware/platform-admin.middleware');
const {getAdminSupabase}=require('../../config/supabase');
const {readEnv}=require('../../config/env');

function createAdminRouter({getAdminClient=getAdminSupabase,authenticate=requireAuth,authorizeAdmin=requirePlatformAdmin,getEnv=readEnv}={}){
const router=express.Router();
const idSchema=z.string().uuid();
const statusSchema=z.object({status:z.enum(['AWAITING_PAYMENT','PAYMENT_REVIEW','REJECTED']),adminNotes:z.string().trim().max(2000).optional()}).strict();
const paymentSchema=z.object({
 amount:z.number().positive().max(100000000),
 currency:z.string().length(3).default('GMD'),
 paymentMethod:z.string().trim().min(2).max(40),
 paymentReference:z.string().trim().min(3).max(160),
 evidenceUrl:z.url().optional()
}).strict();

router.use(authenticate,authorizeAdmin);

function workflowError(error){
 const status=error.code==='P0002'?404:error.code==='23505'||error.code==='23514'?409:error.code==='22023'?400:500;
 return Object.assign(new Error(status===500?'The administrative operation could not be completed.':error.message),{status});
}

router.get('/farms',async(_req,res,next)=>{
 try{
  const {data,error}=await getAdminClient().from('farms')
   .select('id,application_id,name,slug,location,status,created_at,updated_at')
   .order('created_at',{ascending:false}).limit(200);
  if(error)throw error;
  return res.json({success:true,farms:data||[]});
 }catch(error){return next(error);}
});

router.get('/farms/:farmId/audit',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.farmId);
 if(!id.success)return res.status(400).json({success:false,message:'Invalid farm ID'});
 try{
  const client=getAdminClient();
  const {data:farm,error:farmError}=await client.from('farms').select('id').eq('id',id.data).maybeSingle();
  if(farmError)throw farmError;
  if(!farm)return res.status(404).json({success:false,message:'Farm not found'});
  const {data,error}=await client.from('audit_logs').select('id,actor_user_id,action,entity_type,entity_id,metadata,created_at')
   .eq('farm_id',id.data).order('created_at',{ascending:false}).limit(100);
  if(error)throw error;
  return res.json({success:true,audit:data||[]});
 }catch(error){return next(error);}
});

router.patch('/farms/:farmId/status',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.farmId);
 const body=z.object({status:z.enum(['ACTIVE','SUSPENDED']),reason:z.string().trim().min(3).max(500)}).strict().safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'Provide a valid farm status and administrative reason.'});
 try{
  const {data,error}=await getAdminClient().rpc('admin_set_farm_status',{
   target_farm_id:id.data,target_actor_user_id:req.auth.user.id,p_status:body.data.status,p_reason:body.data.reason,
  });
  if(error)throw workflowError(error);
  return res.json({success:true,farm:data});
 }catch(error){return next(error);}
});

router.get('/applications',async(req,res,next)=>{
 try{
  const status=req.query.status;
  const allowed=['PENDING','AWAITING_PAYMENT','PAYMENT_REVIEW','APPROVED','REJECTED'];
  if(status&&!allowed.includes(status))return res.status(400).json({success:false,message:'Invalid application status'});
  let query=getAdminClient().from('farm_applications')
   .select('id,farm_name,applicant_name,email,phone,location,farm_description,status,admin_notes,reviewed_at,created_at')
   .order('created_at',{ascending:false}).limit(100);
  if(status)query=query.eq('status',status);
  const {data,error}=await query;
  if(error)throw error;
  return res.json({success:true,applications:data});
 }catch(error){return next(error);}
});

router.patch('/applications/:applicationId/status',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId),body=statusSchema.safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'Invalid application update'});
 try{
  const {data,error}=await getAdminClient().rpc('review_farm_application',{
   target_application_id:id.data,target_actor_user_id:req.auth.user.id,p_status:body.data.status,p_admin_notes:body.data.adminNotes??null,
  });
  if(error)throw workflowError(error);
  return res.json({success:true,application:data});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/payments',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId),body=paymentSchema.safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'Invalid payment record'});
 try{
  const {data,error}=await getAdminClient().rpc('submit_application_payment',{
   target_application_id:id.data,target_actor_user_id:req.auth.user.id,p_amount:body.data.amount,
   p_currency:body.data.currency.toUpperCase(),p_payment_method:body.data.paymentMethod,
   p_payment_reference:body.data.paymentReference,p_evidence_url:body.data.evidenceUrl??null,
  });
  if(error)throw workflowError(error);
  return res.status(201).json({success:true,payment:data});
 }catch(error){return next(error);}
});

router.patch('/applications/:applicationId/payments/:paymentId/review',async(req,res,next)=>{
 const appId=idSchema.safeParse(req.params.applicationId),paymentId=idSchema.safeParse(req.params.paymentId);
 const body=z.object({decision:z.enum(['VERIFIED','REJECTED']),adminNotes:z.string().trim().max(2000).optional()}).strict().safeParse(req.body);
 if(!appId.success||!paymentId.success||!body.success)return res.status(400).json({success:false,message:'Invalid payment review'});
 try{
  const {data,error}=await getAdminClient().rpc('review_application_payment',{
   target_application_id:appId.data,target_payment_id:paymentId.data,target_actor_user_id:req.auth.user.id,
   p_decision:body.data.decision,p_admin_notes:body.data.adminNotes??null,
  });
  if(error)throw workflowError(error);
  return res.json({success:true,payment:data});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/approve',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId);
 const body=z.object({ownerEmail:z.string().trim().email().max(254)}).strict().safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'A valid owner email is required'});
 try{
  const client=getAdminClient();
  const {data:application,error:readError}=await client.from('farm_applications')
   .select('id,farm_name').eq('id',id.data).maybeSingle();
  if(readError)throw readError;
  if(!application)return res.status(404).json({success:false,message:'Application not found'});
  const inviteRedirect=getEnv().SUPABASE_INVITE_REDIRECT_URL;
  const {data:claim,error:claimError}=await client.rpc('claim_application_approval',{
   target_application_id:id.data,target_actor_user_id:req.auth.user.id,p_owner_email:body.data.ownerEmail.trim().toLowerCase(),
  });
  if(claimError)throw workflowError(claimError);
  const {data:invitation,error:inviteError}=await client.auth.admin.inviteUserByEmail(body.data.ownerEmail.trim().toLowerCase(),inviteRedirect?{redirectTo:inviteRedirect}:{});
  if(inviteError)throw inviteError;
  if(!invitation?.user?.id)throw new Error('Supabase did not return the invited user.');
  const invitedUserId=invitation.user.id;
  const {error:recordError}=await client.rpc('record_application_owner_invitation',{
   target_application_id:id.data,target_claim_token:claim.claim_token,target_owner_user_id:invitedUserId,
  });
  if(recordError)throw recordError;
  const slugBase=application.farm_name.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g,'').replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,45)||'farm';
  const slug=slugBase+'-'+id.data.slice(0,8);
  const {data:farmId,error:provisionError}=await client.rpc('provision_approved_farm',{
   target_application_id:id.data,target_owner_user_id:invitedUserId,target_slug:slug
  });
  if(provisionError)throw workflowError(provisionError);
  return res.status(201).json({success:true,message:'Farm and owner membership created. The owner invitation has been sent.',farmId,ownerUserId:invitedUserId});
 }catch(error){return next(error);}
});

return router;
}
const router=createAdminRouter();
router.createAdminRouter=createAdminRouter;
module.exports=router;
