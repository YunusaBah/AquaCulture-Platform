const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {getAdminSupabase}=require('../../config/supabase');

const profileSchema=z.object({
 name:z.string().trim().min(2).max(120),
 location:z.string().trim().min(2).max(160),
 contactEmail:z.email().max(254).nullable().optional(),
 contactPhone:z.string().trim().min(6).max(30).nullable().optional(),
}).strict();
const pondSchema=z.object({
 name:z.string().trim().min(1).max(100),
 establishedOn:z.iso.date().optional(),
 pondType:z.string().trim().max(60).nullable().optional(),
 areaM2:z.number().positive().max(100000000).nullable().optional(),
 capacity:z.number().int().positive().max(1000000000).nullable().optional(),
 waterSource:z.string().trim().max(100).nullable().optional(),
 notes:z.string().trim().max(2000).nullable().optional(),
}).strict();
const pondUpdateSchema=pondSchema.partial().refine(v=>Object.keys(v).length>0,'At least one field is required');

async function getMembership(req){
 const {data,error}=await req.auth.supabase.from('farm_memberships')
  .select('id,farm_id,user_id,role,is_active,permissions')
  .eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
 if(error)throw error;
 if(!data&&req.auth.isPlatformAdmin){
  const {data:farm,error:farmError}=await req.auth.supabase.from('farms').select('id,name,slug,location,contact_email,contact_phone,logo_path,status,created_at').eq('status','ACTIVE').order('created_at',{ascending:true}).limit(1).maybeSingle();
  if(farmError)throw farmError;
  if(!farm)return null;
  return {id:null,farm_id:farm.id,user_id:req.auth.user.id,role:'OWNER',is_active:true,permissions:{},farm};
 }
 if(!data)return null;
 const {data:farm,error:farmError}=await req.auth.supabase.from('farms')
  .select('id,name,slug,location,contact_email,contact_phone,logo_path,status,created_at')
  .eq('id',data.farm_id).maybeSingle();
 if(farmError)throw farmError;
 if(!farm)return null;
 return {...data,farm};
}
function rejectInactiveFarm(res){return res.status(403).json({success:false,code:'FARM_INACTIVE',message:'This farm is suspended or inactive. Contact the Aqua Gambia administrator for assistance.'});}
function toPond(row){return {id:row.id,pondCode:row.pond_code,name:row.name,establishedOn:row.established_on,pondType:row.pond_type,areaM2:row.area_m2===null?null:Number(row.area_m2),capacity:row.capacity===null?null:Number(row.capacity),waterSource:row.water_source,status:row.status,notes:row.notes,createdAt:row.created_at};}
function createFarmRouter({authenticate=requireAuth,getAdminClient=getAdminSupabase}={}){
const router=express.Router();
router.use(authenticate);

router.get('/workspace',async(req,res,next)=>{
 try{
  const membership=await getMembership(req);
  if(!membership&&req.auth.isPlatformAdmin)return res.json({success:true,membership:{role:'OWNER',permissions:{}},farm:null,setup:{profileComplete:false,pondCount:0,complete:false}});
  if(!membership)return res.status(403).json({success:false,code:'FARM_MEMBERSHIP_REQUIRED',message:'Your account is not linked to an active farm. Contact the Aqua Gambia administrator.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  const {count:pondCount,error:pondError}=await req.auth.supabase.from('ponds').select('id',{count:'exact',head:true}).eq('farm_id',membership.farm_id);
  if(pondError)throw pondError;
  return res.json({success:true,membership:{role:membership.role,permissions:membership.permissions},farm:membership.farm,setup:{profileComplete:Boolean(membership.farm.name&&membership.farm.location),pondCount:pondCount||0,complete:Boolean(pondCount>0)}});
 }catch(error){return next(error);}
});

router.patch('/profile',async(req,res,next)=>{
 const body=profileSchema.safeParse(req.body);
 if(!body.success)return res.status(400).json({success:false,message:'Enter a valid farm name, location and contact details.'});
 try{
  const membership=await getMembership(req);
  if(!membership)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  if(membership.role!=='OWNER')return res.status(403).json({success:false,message:'Only the Aqua Gambia administrator can update the farm profile.'});
  const update={name:body.data.name,location:body.data.location};
  if(body.data.contactEmail!==undefined)update.contact_email=body.data.contactEmail;
  if(body.data.contactPhone!==undefined)update.contact_phone=body.data.contactPhone;
  const {data,error}=await req.auth.supabase.from('farms').update(update).eq('id',membership.farm_id)
   .select('id,name,slug,location,contact_email,contact_phone,logo_path,status').single();
  if(error)throw error;
  return res.json({success:true,farm:{id:data.id,name:data.name,slug:data.slug,location:data.location,contactEmail:data.contact_email,contactPhone:data.contact_phone,logoPath:data.logo_path,status:data.status}});
 }catch(error){return next(error);}
});

router.get('/ponds',async(req,res,next)=>{
 try{
  const membership=await getMembership(req);
  if(!membership)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  const {data,error}=await req.auth.supabase.from('ponds').select('id,pond_code,name,established_on,pond_type,area_m2,capacity,water_source,status,notes,created_at').eq('farm_id',membership.farm_id).order('created_at',{ascending:false}).limit(200);
  if(error)throw error;
  return res.json({success:true,ponds:(data||[]).map(toPond)});
 }catch(error){return next(error);}
});

router.post('/ponds',async(req,res,next)=>{
 const body=pondSchema.safeParse(req.body);
 if(!body.success)return res.status(400).json({success:false,message:'Invalid pond details.'});
 try{
  const membership=await getMembership(req);
  if(!membership)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  if(membership.role!=='OWNER'&&membership.permissions?.['ponds.manage']!==true)return res.status(403).json({success:false,message:'Your farm role cannot manage ponds.'});
  const b=body.data;
  const {data,error}=await req.auth.supabase.from('ponds').insert({farm_id:membership.farm_id,name:b.name,established_on:b.establishedOn,pond_type:b.pondType??null,area_m2:b.areaM2??null,capacity:b.capacity??null,water_source:b.waterSource??null,notes:b.notes??null,created_by:req.auth.user.id}).select('id,pond_code,name,established_on,pond_type,area_m2,capacity,water_source,status,notes,created_at').single();
  if(error){if(error.code==='23505')return res.status(409).json({success:false,message:'A pond with this name already exists in your farm.'});throw error;}
  const {error:auditError}=await getAdminClient().from('audit_logs').insert({farm_id:membership.farm_id,actor_user_id:req.auth.user.id,action:'POND_CREATED',entity_type:'pond',entity_id:data.id,metadata:{name:data.name}});
  if(auditError)console.error('Pond audit log could not be recorded:',auditError.message);
  return res.status(201).json({success:true,pond:toPond(data)});
 }catch(error){return next(error);}
});

router.patch('/ponds/:pondId',async(req,res,next)=>{
 const id=z.string().uuid().safeParse(req.params.pondId),body=pondUpdateSchema.safeParse(req.body);
 if(!id.success||!body.success)return res.status(400).json({success:false,message:'Invalid pond update.'});
 try{
  const membership=await getMembership(req);
  if(!membership)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  if(membership.role!=='OWNER'&&membership.permissions?.['ponds.manage']!==true)return res.status(403).json({success:false,message:'Your farm role cannot manage ponds.'});
  const fields={name:'name',establishedOn:'established_on',pondType:'pond_type',areaM2:'area_m2',capacity:'capacity',waterSource:'water_source',notes:'notes'};
  const update={};for(const [key,value] of Object.entries(body.data))update[fields[key]]=value;
  const {data,error}=await req.auth.supabase.from('ponds').update(update).eq('id',id.data).eq('farm_id',membership.farm_id)
   .select('id,pond_code,name,established_on,pond_type,area_m2,capacity,water_source,status,notes,created_at').maybeSingle();
  if(error){if(error.code==='23505')return res.status(409).json({success:false,message:'A pond with this name already exists.'});if(error.code==='23514')return res.status(400).json({success:false,message:'Pond capacity cannot be lower than its current fish population.'});throw error;}
  if(!data)return res.status(404).json({success:false,message:'Pond not found in this farm.'});
  return res.json({success:true,pond:toPond(data)});
 }catch(error){return next(error);}
});

router.delete('/ponds/:pondId',async(req,res,next)=>{
 const id=z.string().uuid().safeParse(req.params.pondId);if(!id.success)return res.status(400).json({success:false,message:'Invalid pond ID.'});
 try{
  const membership=await getMembership(req);if(!membership)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(membership.farm.status!=='ACTIVE')return rejectInactiveFarm(res);
  if(membership.role!=='OWNER'&&membership.permissions?.['ponds.manage']!==true)return res.status(403).json({success:false,message:'Your farm role cannot manage ponds.'});
  const {data,error}=await req.auth.supabase.from('ponds').delete().eq('id',id.data).eq('farm_id',membership.farm_id).select('id').maybeSingle();
  if(error){if(error.code==='23503')return res.status(409).json({success:false,message:'This pond has production or historical records and cannot be deleted.'});throw error;}
  if(!data)return res.status(404).json({success:false,message:'Pond not found in this farm.'});
  return res.json({success:true});
 }catch(error){return next(error);}
});

return router;
}
const router=createFarmRouter();
router.createFarmRouter=createFarmRouter;
module.exports=router;
