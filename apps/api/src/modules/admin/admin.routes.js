const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {requirePlatformAdmin}=require('../../middleware/platform-admin.middleware');
const {getAdminSupabase}=require('../../config/supabase');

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

router.use(requireAuth,requirePlatformAdmin);

router.get('/applications',async(req,res,next)=>{
 try{
  const status=req.query.status;
  const allowed=['PENDING','AWAITING_PAYMENT','PAYMENT_REVIEW','APPROVED','REJECTED'];
  if(status&&!allowed.includes(status))return res.status(400).json({success:false,message:'Invalid application status'});
  let query=getAdminSupabase().from('farm_applications')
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
  const client=getAdminSupabase();
  const {data:current,error:readError}=await client.from('farm_applications').select('id,status').eq('id',id.data).maybeSingle();
  if(readError)throw readError;
  if(!current)return res.status(404).json({success:false,message:'Application not found'});
  const transitions={PENDING:['AWAITING_PAYMENT','REJECTED'],AWAITING_PAYMENT:['PAYMENT_REVIEW','REJECTED'],PAYMENT_REVIEW:['REJECTED']};
  if(!transitions[current.status]?.includes(body.data.status))return res.status(409).json({success:false,message:'This application status transition is not allowed'});
  const {data,error}=await client.from('farm_applications').update({
   status:body.data.status,admin_notes:body.data.adminNotes??null,reviewed_by:req.auth.user.id,reviewed_at:new Date().toISOString()
  }).eq('id',id.data).eq('status',current.status).select('id,status,admin_notes,reviewed_at').maybeSingle();
  if(error)throw error;
  if(!data)return res.status(409).json({success:false,message:'Application changed concurrently; refresh and retry'});
  return res.json({success:true,application:data});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/payments',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId),body=paymentSchema.safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'Invalid payment record'});
 try{
  const client=getAdminSupabase();
  const {data:application,error:readError}=await client.from('farm_applications').select('id,status').eq('id',id.data).maybeSingle();
  if(readError)throw readError;
  if(!application)return res.status(404).json({success:false,message:'Application not found'});
  if(!['AWAITING_PAYMENT','PAYMENT_REVIEW'].includes(application.status))return res.status(409).json({success:false,message:'Application is not accepting payment records'});
  const {data,error}=await client.from('application_payments').insert({
   application_id:id.data,amount:body.data.amount,currency:body.data.currency.toUpperCase(),
   payment_method:body.data.paymentMethod,payment_reference:body.data.paymentReference,
   evidence_url:body.data.evidenceUrl??null,status:'SUBMITTED'
  }).select('id,application_id,amount,currency,payment_method,payment_reference,status,submitted_at').single();
  if(error)throw error;
  const {error:updateError}=await client.from('farm_applications').update({status:'PAYMENT_REVIEW'}).eq('id',id.data);
  if(updateError)throw updateError;
  return res.status(201).json({success:true,payment:data});
 }catch(error){return next(error);}
});

router.patch('/applications/:applicationId/payments/:paymentId/review',async(req,res,next)=>{
 const appId=idSchema.safeParse(req.params.applicationId),paymentId=idSchema.safeParse(req.params.paymentId);
 const body=z.object({decision:z.enum(['VERIFIED','REJECTED']),adminNotes:z.string().trim().max(2000).optional()}).strict().safeParse(req.body);
 if(!appId.success||!paymentId.success||!body.success)return res.status(400).json({success:false,message:'Invalid payment review'});
 try{
  const client=getAdminSupabase();
  const {data,error}=await client.from('application_payments').update({
   status:body.data.decision,admin_notes:body.data.adminNotes??null,
   verified_by:req.auth.user.id,verified_at:new Date().toISOString()
  }).eq('id',paymentId.data).eq('application_id',appId.data).eq('status','SUBMITTED')
   .select('id,status,verified_at').maybeSingle();
  if(error)throw error;
  if(!data)return res.status(409).json({success:false,message:'Payment not found or already reviewed'});
  return res.json({success:true,payment:data});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/approve',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId);
 const body=z.object({ownerEmail:z.email().max(254)}).strict().safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'A valid owner email is required'});
 let invitedUserId,provisioned=false;
 try{
  const client=getAdminSupabase();
  const {data:application,error:readError}=await client.from('farm_applications')
   .select('id,farm_name,email,status').eq('id',id.data).maybeSingle();
  if(readError)throw readError;
  if(!application)return res.status(404).json({success:false,message:'Application not found'});
  if(application.status!=='PAYMENT_REVIEW')return res.status(409).json({success:false,message:'Application must be under payment review'});
  const {data:invitation,error:inviteError}=await client.auth.admin.inviteUserByEmail(body.data.ownerEmail);
  if(inviteError)throw inviteError;
  invitedUserId=invitation.user.id;
  const slugBase=application.farm_name.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g,'').replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,45)||'farm';
  const slug=slugBase+'-'+id.data.slice(0,8);
  const {data:farmId,error:provisionError}=await client.rpc('provision_approved_farm',{
   target_application_id:id.data,target_owner_user_id:invitedUserId,target_slug:slug
  });
  if(provisionError)throw provisionError;
  provisioned=true;
  await client.from('audit_logs').insert({
   actor_user_id:req.auth.user.id, farm_id:farmId,action:'FARM_PROVISIONED',
   entity_type:'farm_application',entity_id:id.data,metadata:{owner_email:body.data.ownerEmail}
  });
  return res.status(201).json({success:true,message:'Farm and owner membership created. The owner invitation has been sent.',farmId,ownerUserId:invitedUserId});
 }catch(error){
  if(invitedUserId&&!provisioned){
   try{await getAdminSupabase().auth.admin.deleteUser(invitedUserId);}catch(cleanupError){console.error('Invitation cleanup failed:',cleanupError.message);}
  }
  return next(error);
 }
});

module.exports=router;
