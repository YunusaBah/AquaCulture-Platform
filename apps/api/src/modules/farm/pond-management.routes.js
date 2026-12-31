const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');

const router=express.Router(),uuid=z.string().uuid(),dateTime=z.string().datetime({offset:true});
router.use(requireAuth);

async function context(req){
 const {data:member,error}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,permissions,farms!inner(status)').eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
 if(error)throw error;
 if(member)return member.farms.status==='ACTIVE'?member:null;
 if(!req.auth.isPlatformAdmin)return null;
 const {data:farm,error:farmError}=await req.auth.supabase.from('farms').select('id,status').eq('status','ACTIVE').order('created_at',{ascending:true}).limit(1).maybeSingle();
 if(farmError)throw farmError;
 return farm?{farm_id:farm.id,role:'OWNER',permissions:{},farms:farm}:null;
}
function allowed(member,permission){return member?.role==='OWNER'||member?.permissions?.[permission]===true;}
function sendDbError(error,res,next){
 if(error.code==='42501')return res.status(403).json({success:false,message:'Your farm role cannot perform this operation.'});
 if(error.code==='P0002')return res.status(404).json({success:false,message:'The requested pond or batch was not found.'});
 if(error.code==='23514'||error.code==='22023')return res.status(400).json({success:false,message:error.message||'The farm record does not meet its required constraints.'});
 if(error.code==='23505')return res.status(409).json({success:false,message:'The request conflicts with an existing farm record.'});
 return next(error);
}

router.get('/overview',async(req,res,next)=>{
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!allowed(member,'ponds.manage')&&!allowed(member,'reports.read'))return res.status(403).json({success:false,message:'Pond management access is required.'});
  const {data,error}=await req.auth.supabase.rpc('get_pond_management_overview');if(error)throw error;
  return res.json({success:true,ponds:data||[]});
 }catch(error){return sendDbError(error,res,next);}
});

router.get('/:pondId/details',async(req,res,next)=>{
 const id=uuid.safeParse(req.params.pondId);if(!id.success)return res.status(400).json({success:false,message:'Invalid pond ID.'});
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!allowed(member,'ponds.manage')&&!allowed(member,'reports.read'))return res.status(403).json({success:false,message:'Pond management access is required.'});
  const {data,error}=await req.auth.supabase.rpc('get_pond_batch_details',{p_pond_id:id.data});if(error)throw error;
  return res.json({success:true,...data});
 }catch(error){return sendDbError(error,res,next);}
});

const stockingSchema=z.object({pondId:uuid,fishName:z.string().trim().min(1).max(100),quantity:z.number().int().positive().max(100000000),stockedAt:dateTime,costPerFish:z.number().finite().min(0).max(1000000000),initialAverageWeightG:z.number().finite().positive().max(10000000),targetHarvestWeightG:z.number().finite().positive().max(10000000)}).strict().refine(v=>v.targetHarvestWeightG>v.initialAverageWeightG,{path:['targetHarvestWeightG'],message:'Target weight must be greater than initial average weight.'});
router.post('/stock',async(req,res,next)=>{
 const parsed=stockingSchema.safeParse(req.body);if(!parsed.success)return res.status(400).json({success:false,message:'Invalid pond stocking details.',errors:parsed.error.issues.map(issue=>({field:issue.path.join('.'),message:issue.message}))});
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!allowed(member,'stocking.write'))return res.status(403).json({success:false,message:'Stocking permission is required.'});
  const b=parsed.data,{data,error}=await req.auth.supabase.rpc('record_pond_stocking',{p_pond_id:b.pondId,p_fish_name:b.fishName,p_quantity:b.quantity,p_stocked_at:b.stockedAt,p_cost_per_fish:b.costPerFish,p_initial_weight_g:b.initialAverageWeightG,p_target_weight_g:b.targetHarvestWeightG});
  if(error)throw error;
  return res.status(201).json({success:true,batchId:data});
 }catch(error){return sendDbError(error,res,next);}
});

module.exports=router;
