const express=require('express');
const {z}=require('zod');
const {requireAuth,requireIdentity}=require('../../middleware/auth.middleware');
const {getAdminSupabase}=require('../../config/supabase');
const {readEnv}=require('../../config/env');

const id=z.string().uuid();
const staffInvitationMarker='aquaculture_staff_invitation';
const permissionKeys=['ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write','marketplace.manage'];
const permissionsSchema=z.record(z.string(),z.boolean()).refine(value=>Object.keys(value).every(key=>permissionKeys.includes(key)),'Unknown permission key');
const inviteSchema=z.object({email:z.string().trim().toLowerCase().email().max(254),role:z.enum(['MANAGER','WORKER']),permissions:permissionsSchema.default({})}).strict();
async function owner(req,res){
 const {data,error}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,is_active,farms!inner(status)').eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
 if(error)throw error;
 if(!data||data.role!=='OWNER') { res.status(403).json({success:false,message:'Only the active farm owner can manage staff.'}); return null; }
 if(data.farms?.status!=='ACTIVE') { res.status(403).json({success:false,code:'FARM_INACTIVE',message:'This farm is suspended or inactive. Contact the platform team for assistance.'}); return null; }
 return data;
}
function databaseError(error){
 const status=error.code==='42501'?403:error.code==='P0002'?404:error.code==='23505'||error.code==='23514'?409:error.code==='22023'?400:500;
 const message=status===403?'You do not have permission for this staff operation.':status===404?'The staff invitation or member was not found.':status===409?'The email or staff record already has an active invitation or membership.':status===400?'The staff operation was rejected because its values or state are invalid.':'Staff operation could not be completed.';
 return Object.assign(new Error(message),{status,expose:true});
}

async function findStaffInvitationUser(admin,email,invitationId){
 const matches=[];let page=1;const perPage=1000;
 while(true){
  let result;
  try{result=await admin.auth.admin.listUsers({page,perPage});}
  catch{throw Object.assign(new Error('Staff invitation outcome is uncertain. Reconcile the invitation before retrying.'),{status:503,expose:true});}
  if(!result||result.error)throw Object.assign(new Error('Staff invitation outcome could not be checked. Reconcile it before retrying.'),{status:503,expose:true});
  const users=Array.isArray(result.data?.users)?result.data.users:[];
  matches.push(...users.filter(user=>typeof user.email==='string'&&user.email.trim().toLowerCase()===email&&user.user_metadata?.[staffInvitationMarker]===invitationId));
  if(users.length<perPage||result.data?.nextPage===null||result.data?.nextPage===undefined&&users.length===0)break;
  page++;
 }
 if(matches.length>1)throw Object.assign(new Error('The staff invitation matches multiple Auth users. Manual reconciliation is required.'),{status:503,expose:true});
 return matches[0]||null;
}

async function attachStaffInvitation(req,invitationId,userId){
 const {error}=await req.auth.supabase.rpc('attach_farm_invitation_user',{p_invitation_id:invitationId,p_user_id:userId});
 if(error)throw databaseError(error);
}

function createStaffRouter(options={}){
const authenticate=options.authenticate||requireAuth;
const identify=options.identify||(options.authenticate||requireIdentity);
const getAdminClient=options.getAdminClient||getAdminSupabase;
const getEnv=options.getEnv||readEnv;
const router=express.Router();

// A valid invitee can reach only this identity-verified route before a staff
// membership is active. The database binds acceptance to the invitee's Auth ID.
router.post('/invitations/accept',identify,async(req,res,next)=>{
 try{
  const {data,error}=await req.auth.supabase.rpc('accept_farm_staff_invitation');if(error)throw databaseError(error);
  const admin=getAdminClient();
  const {data:userResult,error:userError}=await admin.auth.admin.getUserById(req.auth.user.id);
  if(userError||!userResult?.user)throw Object.assign(new Error('Staff membership was accepted, but account authorization could not be synchronized. Retry this request.'),{status:503,expose:true});
  if(userResult.user.app_metadata?.platform_role==='PLATFORM_ADMIN')throw Object.assign(new Error('Administrator accounts cannot be registered as staff.'),{status:403,expose:true});
  const update=await admin.auth.admin.updateUserById(req.auth.user.id,{app_metadata:{...(userResult.user.app_metadata||{}),aquagambia_staff_authorized:true}});
  if(update.error)throw Object.assign(new Error('Staff membership was accepted, but account authorization could not be synchronized. Retry this request.'),{status:503,expose:true});
  res.json({success:true,farmId:data});
 }
 catch(error){next(error.code?databaseError(error):error);}
});

router.use(authenticate);

router.get('/',async(req,res,next)=>{
 try{
  const farm=await owner(req,res);if(!farm)return;
  const [members,invites,activity]=await Promise.all([
   req.auth.supabase.from('farm_memberships').select('id,user_id,email,role,is_active,permissions,created_at').eq('farm_id',farm.farm_id).neq('role','OWNER').order('created_at',{ascending:false}).limit(200),
   req.auth.supabase.from('farm_staff_invitations').select('id,email,role,permissions,status,expires_at,created_at').eq('farm_id',farm.farm_id).in('status',['PENDING','SENT','REVOKED','CANCELLED','EXPIRED']).order('created_at',{ascending:false}).limit(200),
   req.auth.supabase.from('audit_logs').select('action,entity_type,entity_id,metadata,created_at,actor_user_id').eq('farm_id',farm.farm_id).like('action','STAFF_%').order('created_at',{ascending:false}).limit(100)
  ]);
  for(const result of [members,invites,activity])if(result.error)throw result.error;
  res.json({success:true,members:members.data||[],invitations:invites.data||[],activity:activity.data||[]});
 }catch(error){next(error);}
});

router.post('/invitations',async(req,res,next)=>{
 const parsed=inviteSchema.safeParse(req.body);if(!parsed.success)return res.status(400).json({success:false,message:'Enter a valid email, staff role and permission set.'});
 try{
  const farm=await owner(req,res);if(!farm)return;
  // Check server secret before creating a database invitation record.
  const admin=getAdminClient();
  const redirectTo=getEnv().SUPABASE_INVITE_REDIRECT_URL;
  const {data:existing,error:existingError}=await req.auth.supabase.from('farm_staff_invitations')
   .select('id,status,auth_user_id').eq('farm_id',farm.farm_id).eq('email',parsed.data.email).in('status',['PENDING','SENT']).maybeSingle();
  if(existingError)throw existingError;
  if(existing?.status==='SENT')throw Object.assign(new Error('This staff invitation has already been sent. Revoke it before creating another.'),{status:409,expose:true});
  if(existing?.status==='PENDING'){
   const recovered=await findStaffInvitationUser(admin,parsed.data.email,existing.id);
   if(!recovered)throw Object.assign(new Error('Staff invitation outcome is uncertain. No second invitation was sent; reconcile the pending invitation before retrying.'),{status:503,expose:true});
   await attachStaffInvitation(req,existing.id,recovered.id);
   return res.json({success:true,invitationId:existing.id,email:parsed.data.email,role:parsed.data.role,status:'SENT',recovered:true});
  }
  const created=await req.auth.supabase.rpc('create_farm_staff_invitation',{p_email:parsed.data.email,p_role:parsed.data.role,p_permissions:parsed.data.permissions});
  if(created.error)throw databaseError(created.error);
  let inviteUserId=null;
  try{
   const invite=await admin.auth.admin.inviteUserByEmail(parsed.data.email,{...(redirectTo?{redirectTo}:{}),data:{[staffInvitationMarker]:created.data}});
   if(!invite.error&&invite.data?.user?.id)inviteUserId=invite.data.user.id;
  }catch{/* Auth may create the user before a transport failure reaches this process. */}
  if(!inviteUserId){
   const recovered=await findStaffInvitationUser(admin,parsed.data.email,created.data);
   if(!recovered)throw Object.assign(new Error('Staff invitation outcome is uncertain. No second invitation was sent; reconcile the pending invitation before retrying.'),{status:503,expose:true});
   inviteUserId=recovered.id;
  }
  await attachStaffInvitation(req,created.data,inviteUserId);
  res.status(201).json({success:true,invitationId:created.data,email:parsed.data.email,role:parsed.data.role,status:'SENT'});
 }catch(error){next(error.code?databaseError(error):error);}
});

router.post('/invitations/:invitationId/revoke',async(req,res,next)=>{
 const invitationId=id.safeParse(req.params.invitationId);if(!invitationId.success)return res.status(400).json({success:false,message:'Invalid invitation id.'});
 try{if(!await owner(req,res))return;const {error}=await req.auth.supabase.rpc('cancel_farm_staff_invitation',{p_invitation_id:invitationId.data,p_reason:'REVOKED'});if(error)throw databaseError(error);res.json({success:true});}
 catch(error){next(error.code?databaseError(error):error);}
});

router.put('/members/:userId/permissions',async(req,res,next)=>{
 const userId=id.safeParse(req.params.userId),parsed=z.object({permissions:permissionsSchema}).strict().safeParse(req.body);
 if(!userId.success||!parsed.success)return res.status(400).json({success:false,message:'Invalid staff permission update.'});
 try{if(!await owner(req,res))return;const {error}=await req.auth.supabase.rpc('set_farm_staff_permissions',{p_user_id:userId.data,p_permissions:parsed.data.permissions});if(error)throw databaseError(error);res.json({success:true});}
 catch(error){next(error.code?databaseError(error):error);}
});

router.patch('/members/:userId/status',async(req,res,next)=>{
 const userId=id.safeParse(req.params.userId),parsed=z.object({isActive:z.boolean()}).strict().safeParse(req.body);
 if(!userId.success||!parsed.success)return res.status(400).json({success:false,message:'Invalid staff status update.'});
 try{if(!await owner(req,res))return;const {error}=await req.auth.supabase.rpc('set_farm_staff_status',{p_user_id:userId.data,p_is_active:parsed.data.isActive});if(error)throw databaseError(error);const authUpdate=await getAdminClient().auth.admin.updateUserById(userId.data,{ban_duration:parsed.data.isActive?'none':'876000h'});if(authUpdate.error)throw Object.assign(new Error('Staff status was saved but sign-in access could not be synchronized. Retry this status action.'),{status:503,expose:true});res.json({success:true});}
 catch(error){next(error.code?databaseError(error):error);}
});

return router;
}
const router=createStaffRouter();
router.createStaffRouter=createStaffRouter;
module.exports=router;
