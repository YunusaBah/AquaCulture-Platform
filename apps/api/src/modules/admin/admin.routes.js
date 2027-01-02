const express=require('express');
const {rateLimit}=require('express-rate-limit');
const {createClient}=require('@supabase/supabase-js');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {requirePlatformAdmin}=require('../../middleware/platform-admin.middleware');
const {getAdminSupabase}=require('../../config/supabase');
const {readEnv}=require('../../config/env');

const permissionKeys=['ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write','assets.read','assets.write','capital_recovery.manage','equipment.read','equipment.write','sales.read','sales.write','customers.manage'];
const permissionsSchema=z.record(z.string(),z.boolean()).refine(value=>Object.keys(value).every(key=>permissionKeys.includes(key)),'Unknown permission key');
const staffInviteSchema=z.object({email:z.string().trim().toLowerCase().email().max(254),fullName:z.string().trim().min(2).max(120),role:z.enum(['MANAGER','WORKER']),permissions:permissionsSchema.default({})}).strict();
const uuidSchema=z.string().uuid();
function createAdminRouter({getAdminClient=getAdminSupabase,authenticate=requireAuth,authorizeAdmin=requirePlatformAdmin,getEnv=readEnv}={}){
 const router=express.Router();
 const mutationLimit=rateLimit({windowMs:15*60_000,limit:25,standardHeaders:'draft-8',legacyHeaders:false});
 const resetLimit=rateLimit({windowMs:15*60_000,limit:5,standardHeaders:'draft-8',legacyHeaders:false});
 router.use(authenticate,authorizeAdmin);
 router.get('/session',(req,res)=>res.json({success:true,user:{id:req.auth.user.id,email:req.auth.user.email,role:'PLATFORM_ADMIN'}}));

 router.post('/workspace/initialize',async(req,res,next)=>{
  const body=z.object({}).strict().safeParse(req.body??{});
  if(!body.success)return res.status(400).json({success:false,message:'Workspace initialization does not accept custom farm data.'});
  const admin=getAdminClient();
  try{
   const {data:farms,error}=await admin.from('farms').select('id,name,location,status').order('created_at',{ascending:true}).limit(2);
   if(error)throw error;
   if((farms||[]).length===1)return res.json({success:true,farm:farms[0],created:false});
   if((farms||[]).length>1)return res.status(409).json({success:false,message:'Multiple farm records exist. Reconcile them before initializing the single-farm workspace.'});
   const initialized=await req.auth.supabase.rpc('admin_initialize_aqua_gambia_farm');
   if(initialized.error){const status=initialized.error.code==='42501'?403:initialized.error.code==='23514'?409:['PGRST202','42883'].includes(initialized.error.code)?503:500;return res.status(status).json({success:false,message:status===403?'Platform administrator access is required.':status===409?'Multiple farm records require manual reconciliation.':status===503?'Workspace initialization is unavailable until its database migration is present.':'The Aqua Gambia workspace could not be initialized.'});}
   const {data:farm,error:farmError}=await admin.from('farms').select('id,name,location,status').eq('id',initialized.data).maybeSingle();
   if(farmError)throw farmError;
   if(!farm)return res.status(503).json({success:false,message:'The initialized farm record could not be confirmed.'});
   console.info('Aqua Gambia farm workspace initialized',{actorUserId:req.auth.user.id,farmId:farm.id});
   return res.status(201).json({success:true,farm,created:true});
  }catch(error){return next(error);}
 });

 async function getFarm(){
  const {data,error}=await getAdminClient().from('farms').select('id,name,location,status').eq('status','ACTIVE').order('created_at',{ascending:true}).limit(2);
  if(error)throw error;
  if((data||[]).length>1)throw Object.assign(new Error('Aqua Gambia must have one active farm record before staff can be managed.'),{status:409,expose:true});
  return data?.[0]||null;
 }
 async function listAuthUsers(client){
  const {data,error}=await client.auth.admin.listUsers({page:1,perPage:1000});
  if(error)throw error;
  return data?.users||[];
 }
 router.get('/staff',async(_req,res,next)=>{
  try{
   const farm=await getFarm();
   if(!farm)return res.json({success:true,farm:null,members:[],invitations:[]});
   const client=getAdminClient();
   const [members,invitations,users]=await Promise.all([
    client.from('farm_memberships').select('id,farm_id,user_id,email,role,is_active,permissions,created_at').eq('farm_id',farm.id).in('role',['MANAGER','WORKER']).order('created_at',{ascending:false}).limit(500),
    client.from('farm_staff_invitations').select('id,farm_id,email,role,permissions,status,expires_at,created_at').eq('farm_id',farm.id).in('status',['PENDING','SENT','REVOKED','CANCELLED','EXPIRED']).order('created_at',{ascending:false}).limit(500),
    listAuthUsers(client),
   ]);
   for(const result of [members,invitations])if(result.error)throw result.error;
   const names=new Map(users.map(user=>[user.id,user.user_metadata?.full_name||'']));
   return res.json({success:true,farm,members:(members.data||[]).map(member=>({...member,full_name:names.get(member.user_id)||''})),invitations:invitations.data||[]});
  }catch(error){return next(error);}
 });

 router.post('/staff/invitations',mutationLimit,async(req,res,next)=>{
  const body=staffInviteSchema.safeParse(req.body);
  if(!body.success)return res.status(400).json({success:false,message:'Enter a valid staff name, email, role and permission set.'});
  try{
   const farm=await getFarm();
   if(!farm)return res.status(409).json({success:false,message:'Set up the Aqua Gambia farm record before inviting staff.'});
   const admin=getAdminClient();
   const {data:userList,error:listError}=await admin.auth.admin.listUsers({page:1,perPage:1000});
   if(listError)throw listError;
   const matches=(userList?.users||[]).filter(user=>user.email?.trim().toLowerCase()===body.data.email);
   if(matches.length>1)return res.status(409).json({success:false,message:'Duplicate Auth accounts use this email. Resolve the duplicate records before granting access.'});
   if(matches.length===1){
    const existing=matches[0];
    if(existing.app_metadata?.platform_role==='PLATFORM_ADMIN')return res.status(409).json({success:false,message:'The administrator account cannot be registered as staff.'});
    const {data:member,error}=await req.auth.supabase.rpc('admin_authorize_existing_farm_staff',{p_farm_id:farm.id,p_user_id:existing.id,p_role:body.data.role,p_permissions:body.data.permissions});
    if(error)throw error;
    const {error:metadataError}=await admin.auth.admin.updateUserById(existing.id,{user_metadata:{...(existing.user_metadata||{}),full_name:body.data.fullName},app_metadata:{...(existing.app_metadata||{}),aquagambia_staff_authorized:true}});
    if(metadataError)throw metadataError;
    return res.status(201).json({success:true,membershipId:member,email:body.data.email,role:body.data.role,status:'ACTIVE',existingAccount:true});
   }
   const {data:invitationId,error:inviteError}=await req.auth.supabase.rpc('admin_create_farm_staff_invitation',{p_farm_id:farm.id,p_email:body.data.email,p_role:body.data.role,p_permissions:body.data.permissions});
   if(inviteError)throw inviteError;
   const env=getEnv();
   const {data:invitation,error:sendError}=await admin.auth.admin.inviteUserByEmail(body.data.email,{...(env.SUPABASE_INVITE_REDIRECT_URL?{redirectTo:env.SUPABASE_INVITE_REDIRECT_URL}:{}),data:{aquagambia_staff_invitation:invitationId,full_name:body.data.fullName}});
   if(sendError)throw sendError;
   const userId=invitation?.user?.id;
   if(!userId)throw Object.assign(new Error('The invitation was created but its account could not be confirmed.'),{status:503,expose:true});
   const {data:attached,error:attachError}=await admin.from('farm_staff_invitations').update({auth_user_id:userId,status:'SENT'}).eq('id',invitationId).eq('farm_id',farm.id).eq('status','PENDING').select('id').maybeSingle();
   if(attachError)throw attachError;
   if(!attached)throw Object.assign(new Error('The staff invitation was sent but its farm record could not be confirmed.'),{status:503,expose:true});
   return res.status(201).json({success:true,invitationId,email:body.data.email,role:body.data.role,status:'SENT'});
  }catch(error){return next(error);}
 });

 router.patch('/staff/members/:userId/permissions',mutationLimit,async(req,res,next)=>{
  const id=uuidSchema.safeParse(req.params.userId),body=z.object({permissions:permissionsSchema}).strict().safeParse(req.body);
  if(!id.success||!body.success||id.data===req.auth.user.id)return res.status(400).json({success:false,message:'Invalid staff permission update.'});
  try{const farm=await getFarm();if(!farm)return res.status(404).json({success:false,message:'Aqua Gambia farm record not found.'});const {data,error}=await getAdminClient().from('farm_memberships').update({permissions:body.data.permissions}).eq('farm_id',farm.id).eq('user_id',id.data).in('role',['MANAGER','WORKER']).select('id').maybeSingle();if(error)throw error;if(!data)return res.status(404).json({success:false,message:'Staff member not found.'});return res.json({success:true});}catch(error){return next(error);}
 });
 router.patch('/staff/members/:userId/status',mutationLimit,async(req,res,next)=>{
  const id=uuidSchema.safeParse(req.params.userId),body=z.object({isActive:z.boolean()}).strict().safeParse(req.body);
  if(!id.success||!body.success||id.data===req.auth.user.id)return res.status(400).json({success:false,message:'Invalid staff status update.'});
  try{const farm=await getFarm();if(!farm)return res.status(404).json({success:false,message:'Aqua Gambia farm record not found.'});const admin=getAdminClient();const {data,error}=await admin.from('farm_memberships').update({is_active:body.data.isActive}).eq('farm_id',farm.id).eq('user_id',id.data).in('role',['MANAGER','WORKER']).select('id').maybeSingle();if(error)throw error;if(!data)return res.status(404).json({success:false,message:'Staff member not found.'});const authUpdate=await admin.auth.admin.updateUserById(id.data,{ban_duration:body.data.isActive?'none':'876000h'});if(authUpdate.error)throw Object.assign(new Error('Staff status was saved, but sign-in status could not be synchronized.'),{status:503,expose:true});return res.json({success:true});}catch(error){return next(error);}
 });
 router.patch('/staff/members/:userId/profile',mutationLimit,async(req,res,next)=>{
  const id=uuidSchema.safeParse(req.params.userId),body=z.object({fullName:z.string().trim().min(2).max(120),role:z.enum(['MANAGER','WORKER'])}).strict().safeParse(req.body);
  if(!id.success||!body.success||id.data===req.auth.user.id)return res.status(400).json({success:false,message:'Invalid staff profile update.'});
  try{const farm=await getFarm();if(!farm)return res.status(404).json({success:false,message:'Aqua Gambia farm record not found.'});const admin=getAdminClient();const {data:user,error:userError}=await admin.auth.admin.getUserById(id.data);if(userError||!user?.user)return res.status(404).json({success:false,message:'Staff account not found.'});if(user.user.app_metadata?.platform_role==='PLATFORM_ADMIN')return res.status(403).json({success:false,message:'Administrator account details cannot be changed here.'});const {error:updateError}=await admin.auth.admin.updateUserById(id.data,{user_metadata:{...(user.user.user_metadata||{}),full_name:body.data.fullName}});if(updateError)throw updateError;const {data,error}=await admin.from('farm_memberships').update({role:body.data.role}).eq('farm_id',farm.id).eq('user_id',id.data).in('role',['MANAGER','WORKER']).select('id').maybeSingle();if(error)throw error;if(!data)return res.status(404).json({success:false,message:'Staff membership not found.'});return res.json({success:true});}catch(error){return next(error);}
 });
 router.post('/staff/members/:userId/password-reset',resetLimit,async(req,res,next)=>{
  const id=uuidSchema.safeParse(req.params.userId);if(!id.success||id.data===req.auth.user.id)return res.status(400).json({success:false,message:'Invalid staff password reset request.'});
  try{const farm=await getFarm();if(!farm)return res.status(404).json({success:false,message:'Aqua Gambia farm record not found.'});const {data:member,error}=await getAdminClient().from('farm_memberships').select('email').eq('farm_id',farm.id).eq('user_id',id.data).in('role',['MANAGER','WORKER']).maybeSingle();if(error)throw error;if(!member?.email)return res.status(404).json({success:false,message:'Staff member not found.'});const env=getEnv();const client=createClient(env.SUPABASE_URL,env.SUPABASE_PUBLISHABLE_KEY,{auth:{autoRefreshToken:false,persistSession:false,detectSessionInUrl:false}});const {error:resetError}=await client.auth.resetPasswordForEmail(member.email,{redirectTo:env.SUPABASE_INVITE_REDIRECT_URL});if(resetError)throw resetError;return res.json({success:true});}catch(error){return next(error);}
 });
 return router;
}

const router=createAdminRouter();router.createAdminRouter=createAdminRouter;module.exports=router;
