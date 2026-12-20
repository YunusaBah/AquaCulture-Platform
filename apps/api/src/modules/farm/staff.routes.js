const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {getAdminSupabase}=require('../../config/supabase');
const {readEnv}=require('../../config/env');

const id=z.string().uuid();
const permissionKeys=['ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read'];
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
 const status=error.code==='42501'?403:error.code==='P0002'?404:error.code==='23505'?409:error.code==='22023'||error.code==='23514'?400:500;
 return Object.assign(new Error(status===500?'Staff operation could not be completed.':error.message),{status});
}

function createStaffRouter({authenticate=requireAuth,getAdminClient=getAdminSupabase,getEnv=readEnv}={}){
const router=express.Router();
router.use(authenticate);

// Invitation acceptance is available to an authenticated invitee without an
// existing farm membership; the database binds it to the invited auth user.
router.post('/invitations/accept',async(req,res,next)=>{
 try{const {data,error}=await req.auth.supabase.rpc('accept_farm_staff_invitation');if(error)throw databaseError(error);res.json({success:true,farmId:data});}
 catch(error){next(error.code?databaseError(error):error);}
});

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
  if(!await owner(req,res))return;
  // Check server secret before creating a database invitation record.
  const admin=getAdminClient();
  const redirectTo=getEnv().SUPABASE_INVITE_REDIRECT_URL;
  const created=await req.auth.supabase.rpc('create_farm_staff_invitation',{p_email:parsed.data.email,p_role:parsed.data.role,p_permissions:parsed.data.permissions});
  if(created.error)throw databaseError(created.error);
  const invite=await admin.auth.admin.inviteUserByEmail(parsed.data.email,redirectTo?{redirectTo}:{});
  if(invite.error){await req.auth.supabase.rpc('cancel_farm_staff_invitation',{p_invitation_id:created.data,p_reason:'INVITE_FAILED'});throw invite.error;}
  const attached=await req.auth.supabase.rpc('attach_farm_invitation_user',{p_invitation_id:created.data,p_user_id:invite.data.user.id});
  if(attached.error){await req.auth.supabase.rpc('cancel_farm_staff_invitation',{p_invitation_id:created.data,p_reason:'INVITE_FAILED'});throw databaseError(attached.error);}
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
 try{if(!await owner(req,res))return;const {error}=await req.auth.supabase.rpc('set_farm_staff_status',{p_user_id:userId.data,p_is_active:parsed.data.isActive});if(error)throw databaseError(error);res.json({success:true});}
 catch(error){next(error.code?databaseError(error):error);}
});

return router;
}
const router=createStaffRouter();
router.createStaffRouter=createStaffRouter;
module.exports=router;
