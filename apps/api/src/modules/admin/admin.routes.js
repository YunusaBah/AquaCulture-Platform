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
 amount:z.number().positive().max(100000000).multipleOf(0.01),
 currency:z.string().trim().regex(/^[A-Za-z]{3}$/).default('GMD'),
 paymentMethod:z.string().trim().min(2).max(40),
 paymentReference:z.string().trim().min(3).max(160),
 evidenceUrl:z.url().optional()
}).strict();
const approvalClaimMarker='aquaculture_approval_claim';

async function findAuthUsersByEmail(client,email){
 const matches=[];const perPage=1000;let page=1;
 while(true){
  const {data,error}=await client.auth.admin.listUsers({page,perPage});
  if(error)throw Object.assign(new Error('Auth invitation reconciliation is unavailable.'),{status:503,operation:'admin_owner_invitation_reconcile',expose:true});
  const users=Array.isArray(data?.users)?data.users:[];
  matches.push(...users.filter(user=>typeof user.email==='string'&&user.email.trim().toLowerCase()===email));
  if(users.length<perPage||data?.nextPage===null||data?.nextPage===undefined&&users.length===0)break;
  page++;
 }
 return matches;
}

function approvalConflict(message='The approval claim conflicts with the current account state.'){
 return Object.assign(new Error(message),{status:409,operation:'admin_owner_invitation_reconcile'});
}

async function resolveClaimedAuthUser(client,email,claimToken,expectedUserId=null){
 const users=await findAuthUsersByEmail(client,email);
 const correlated=users.filter(user=>user.user_metadata?.[approvalClaimMarker]===claimToken);
 if(correlated.length===1&&(!expectedUserId||correlated[0].id===expectedUserId))return correlated[0].id;
 if(correlated.length>1||expectedUserId&&correlated.length===1)return Object.assign(new Error('The Auth invitation result is ambiguous; manual reconciliation is required.'),{status:503,operation:'admin_owner_invitation_reconcile',expose:true});
 if(users.length)throw approvalConflict();
 throw Object.assign(new Error('Invitation outcome is uncertain. Reconcile the Auth user before retrying; no duplicate invitation was sent.'),{status:503,operation:'admin_owner_invitation_reconcile',expose:true});
}

router.use(authenticate,authorizeAdmin);

function workflowError(error,operation){
 const code=typeof error?.code==='string'?error.code:'INTERNAL';
 const status=code==='P0002'?404:code==='23505'||code==='23514'?409:code==='22023'?400:code==='PGRST202'||code==='42883'?503:500;
 const missing=operation==='admin_payment_review'?'Application or payment not found.':'Application not found.';
 const conflict=operation==='admin_owner_invitation_claim'&&code==='23505'
  ?'An owner invitation claim already exists for this application or email. Reconcile the existing claim before retrying.'
  :'The requested administrative operation conflicts with the current record state.';
 const invalid='The requested administrative operation is invalid.';
 const unavailable={
  admin_application_status_update:'Application status review is unavailable. The application-review RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_payment_submission:'Payment recording is unavailable. The payment-submission RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_payment_review:'Payment review is unavailable. The payment-review RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_owner_invitation_claim:'Owner approval is unavailable. The approval-claim RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_owner_invitation_dispatch:'Owner invitation dispatch is unavailable. The invitation workflow is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_owner_invitation_record:'Owner invitation recording is unavailable. The invitation workflow is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_owner_invitation_release:'Owner claim recovery is unavailable. The release RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
  admin_farm_provisioning:'Farm provisioning is unavailable. The token-bound provisioning RPC is missing or not visible to PostgREST; ask an administrator to complete the database migration and schema-cache refresh.',
 }[operation]||'The administrative database workflow is unavailable. Ask an administrator to verify its migration and PostgREST schema-cache state.';
 const message=status===404?missing:status===409?conflict:status===400?invalid:status===503?unavailable:'The administrative operation could not be completed.';
 return Object.assign(new Error(message),{status,code,operation,expose:status===503});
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
  if(error)throw workflowError(error,'admin_farm_status_update');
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
  if(error)throw workflowError(error,'admin_application_status_update');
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
  if(error)throw workflowError(error,'admin_payment_submission');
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
  if(error)throw workflowError(error,'admin_payment_review');
  return res.json({success:true,payment:data});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/approve',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId);
 const body=z.object({ownerEmail:z.string().trim().email().max(254)}).strict().safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'A valid owner email is required'});
 try{
  const client=getAdminClient();
  const inviteRedirect=getEnv().SUPABASE_INVITE_REDIRECT_URL;
  const {data:claim,error:claimError}=await client.rpc('claim_application_approval',{
   target_application_id:id.data,target_actor_user_id:req.auth.user.id,p_owner_email:body.data.ownerEmail.trim().toLowerCase(),
  });
  if(claimError)throw workflowError(claimError,'admin_owner_invitation_claim');
  if(!claim?.claim_token||!claim?.state||typeof claim?.farm_name!=='string')throw Object.assign(new Error('Approval claim response was incomplete.'),{status:503,operation:'admin_owner_invitation_claim',expose:true});
  if(claim.state==='COMPLETED')return res.json({success:true,message:'Farm approval was already completed.',farmId:claim.farm_id,ownerUserId:claim.invited_user_id});
  if(claim.state==='RELEASED')throw Object.assign(new Error('This claim was released. Retry approval to start a new claim generation.'),{status:409,operation:'admin_owner_invitation_claim'});
  if(!['CLAIMED','INVITING','INVITED'].includes(claim.state))throw Object.assign(new Error('Approval claim has an unsupported state.'),{status:409,operation:'admin_owner_invitation_claim'});
  let invitedUserId=claim.invited_user_id||null;
  let invitationCallCompleted=false;
  if(claim.state==='CLAIMED'){
   const existing=await findAuthUsersByEmail(client,claim.owner_email);
   if(existing.length)throw approvalConflict('An account already uses this email. Reconcile the existing owner claim before retrying.');
   const {data:dispatch,error:dispatchError}=await client.rpc('begin_application_owner_invitation',{
    target_application_id:id.data,target_claim_token:claim.claim_token,target_actor_user_id:req.auth.user.id,
   });
   if(dispatchError)throw workflowError(dispatchError,'admin_owner_invitation_dispatch');
   if(dispatch?.dispatch_allowed){
    let responseUserId=null;
    try{
     const inviteOptions={data:{[approvalClaimMarker]:claim.claim_token}};
     if(inviteRedirect)inviteOptions.redirectTo=inviteRedirect;
     const {data:invitation,error}=await client.auth.admin.inviteUserByEmail(claim.owner_email,inviteOptions);
     if(!error&&invitation?.user?.id){responseUserId=invitation.user.id;invitationCallCompleted=true;}
    }catch(_error){/* Auth may have accepted the invite before a transport failure. */}
    invitedUserId=await resolveClaimedAuthUser(client,claim.owner_email,claim.claim_token,responseUserId);
   }else{
    invitedUserId=await resolveClaimedAuthUser(client,claim.owner_email,claim.claim_token);
   }
   if(invitedUserId){
    const {error:recordError}=await client.rpc('record_application_owner_invitation',{
     target_application_id:id.data,target_claim_token:claim.claim_token,target_owner_user_id:invitedUserId,
     target_actor_user_id:req.auth.user.id,p_invitation_call_completed:invitationCallCompleted,
    });
    if(recordError)throw workflowError(recordError,'admin_owner_invitation_record');
   }
  }else if(claim.state==='INVITING'){
   invitedUserId=await resolveClaimedAuthUser(client,claim.owner_email,claim.claim_token);
   const {error:recordError}=await client.rpc('record_application_owner_invitation',{
    target_application_id:id.data,target_claim_token:claim.claim_token,target_owner_user_id:invitedUserId,
    target_actor_user_id:req.auth.user.id,p_invitation_call_completed:false,
   });
   if(recordError)throw workflowError(recordError,'admin_owner_invitation_record');
  }else if(claim.state==='INVITED'){
   if(!invitedUserId)throw Object.assign(new Error('The recorded invitation has no Auth user.'),{status:503,operation:'admin_owner_invitation_record',expose:true});
  }
  if(!invitedUserId)throw Object.assign(new Error('The recorded invitation has no Auth user.'),{status:503,operation:'admin_owner_invitation_record',expose:true});
  const slugBase=claim.farm_name.toLowerCase().normalize('NFKD').replace(/[\u0300-\u036f]/g,'').replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,45)||'farm';
  const slug=slugBase+'-'+id.data.slice(0,8);
  const {data:farmId,error:provisionError}=await client.rpc('provision_approved_farm',{
   target_application_id:id.data,target_claim_token:claim.claim_token,target_owner_user_id:invitedUserId,
   target_actor_user_id:req.auth.user.id,target_slug:slug,
  });
  if(provisionError)throw workflowError(provisionError,'admin_farm_provisioning');
  return res.status(201).json({success:true,message:'Farm and owner membership created. The owner invitation was recorded.',farmId,ownerUserId:invitedUserId});
 }catch(error){return next(error);}
});

router.post('/applications/:applicationId/approval-claim/release',async(req,res,next)=>{
 const id=idSchema.safeParse(req.params.applicationId);
 const body=z.object({reason:z.string().trim().min(10).max(500)}).strict().safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'A recovery reason between 10 and 500 characters is required.'});
 try{
  const {data,error}=await getAdminClient().rpc('release_application_approval_claim',{
   target_application_id:id.data,target_actor_user_id:req.auth.user.id,p_reason:body.data.reason,
  });
  if(error)throw workflowError(error,'admin_owner_invitation_release');
  return res.json({success:true,claim:data});
 }catch(error){return next(error);}
});

return router;
}
const router=createAdminRouter();
router.createAdminRouter=createAdminRouter;
module.exports=router;
