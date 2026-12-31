const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {estimateBatchGrowth,addObservationComparison,predictionChange,calculateAverageWeight}=require('./growth-estimate');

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
function can(member,permission){return member?.role==='OWNER'||member?.permissions?.[permission]===true;}
function errorReply(error,res,next){
 if(error.code==='42501')return res.status(403).json({success:false,message:'Your farm role cannot access weight monitoring.'});
 if(error.code==='P0002')return res.status(404).json({success:false,message:'The selected pond or batch was not found.'});
 if(error.code==='22023'||error.code==='23514')return res.status(400).json({success:false,message:error.message||'The weight record is invalid.'});
 if(error.code==='23505')return res.status(409).json({success:false,message:'A matching weight record already exists.'});
 return next(error);
}
async function getRecords(client,filters){
 const all=[];let offset=0;
 for(;;){
  const {data,error}=await client.rpc('get_farm_weight_records',{p_pond_id:filters.pondId||null,p_batch_id:filters.batchId||null,p_from:filters.from||null,p_to:filters.to||null,p_limit:500,p_offset:offset});
  if(error)throw error;
  const rows=data||[];all.push(...rows);if(rows.length<500)return all;
  offset+=rows.length;if(offset>=10000)throw Object.assign(new Error('Weight history exceeds the supported report window. Narrow the pond or date filters.'),{status:503,expose:true});
 }
}
function buildGrowth(records,baseBatches=[]){
 const batches=new Map();
 for(const row of baseBatches)batches.set(row.batch_id,{batchId:row.batch_id,batchCode:row.batch_code,fishName:row.fish_name,pondId:row.pond_id,pondName:row.pond_name,stockedAt:row.stocked_at,initialWeightG:Number(row.initial_weight_g||0),targetWeightG:Number(row.target_weight_g||0),liveQuantity:Number(row.live_quantity||0),isClosed:row.is_closed===true,observations:[]});
 for(const row of records){if(!batches.has(row.batch_id))batches.set(row.batch_id,{batchId:row.batch_id,batchCode:row.batch_code,fishName:row.fish_name,pondId:row.pond_id,pondName:row.pond_name,stockedAt:row.stocked_at,initialWeightG:Number(row.initial_weight_g||0),targetWeightG:Number(row.target_weight_g||0),liveQuantity:Number(row.batch_live_quantity||0),isClosed:row.batch_is_closed===true,observations:[]});batches.get(row.batch_id).observations.push(row);}
 const growth=[];for(const batch of batches.values()){const observations=batch.observations.slice();if(batch.initialWeightG>0&&!observations.some(row=>row.method==='INITIAL'))observations.push({observation_id:`initial-${batch.batchId}`,batch_id:batch.batchId,measured_at:batch.stockedAt,average_weight_g:batch.initialWeightG,method:'INITIAL'});batch.observations=observations.sort((a,b)=>Date.parse(b.measured_at)-Date.parse(a.measured_at));growth.push({...batch,growth:estimateBatchGrowth(batch.observations,batch.targetWeightG)});}
 return growth;
}
async function getActiveBatches(client,filters={}){const {data,error}=await client.rpc('get_farm_active_weight_batches',{p_pond_id:filters.pondId||null,p_batch_id:filters.batchId||null});if(error)throw error;return data||[];}

router.get('/',async(req,res,next)=>{
 const pondId=req.query.pondId?uuid.safeParse(req.query.pondId):null,batchId=req.query.batchId?uuid.safeParse(req.query.batchId):null;
 const from=req.query.from?dateTime.safeParse(req.query.from):null,to=req.query.to?dateTime.safeParse(req.query.to):null;
 const page=Number(req.query.page||1),limit=Number(req.query.limit||10),search=String(req.query.search||'').trim().slice(0,100),method=req.query.method?z.enum(['INITIAL','TOTAL_SAMPLE','INDIVIDUAL']).safeParse(req.query.method):null;
 if((pondId&&!pondId.success)||(batchId&&!batchId.success)||(from&&!from.success)||(to&&!to.success)||(method&&!method.success)||!Number.isInteger(page)||page<1||!Number.isInteger(limit)||limit<1||limit>10||(from&&to&&Date.parse(from.data)>Date.parse(to.data)))return res.status(400).json({success:false,message:'Choose valid weight monitoring filters.'});
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!can(member,'reports.read'))return res.status(403).json({success:false,message:'Reports permission is required to view weight records.'});
  const filters={pondId:pondId?.data,batchId:batchId?.data};
  const [records,activeBatches]=await Promise.all([getRecords(req.auth.supabase,filters),getActiveBatches(req.auth.supabase,filters)]),comparisons=addObservationComparison(records).filter(row=>(!from||Date.parse(row.measured_at)>=Date.parse(from.data))&&(!to||Date.parse(row.measured_at)<=Date.parse(to.data)));
  const filtered=comparisons.filter(row=>(!method||row.method===method.data)&&(!search||[row.pond_name,row.batch_code,row.fish_name,row.observation,row.method].some(value=>String(value||'').toLowerCase().includes(search.toLowerCase()))));
  const growth=buildGrowth(records,activeBatches),active=growth.filter(batch=>!batch.isClosed&&batch.liveQuantity>0);
  const currentWeights=active.map(batch=>batch.growth.latestAverageWeightG).filter(Number.isFinite);
  const dailyRates=active.map(batch=>batch.growth.averageDailyGrowthG).filter(Number.isFinite);
  const nearTarget=active.filter(batch=>batch.targetWeightG>0&&batch.growth.latestAverageWeightG>=batch.targetWeightG*.8).length;
  return res.json({success:true,records:filtered.slice((page-1)*limit,page*limit),page,limit,total:filtered.length,
   summary:{activeBatches:active.length,latestAverageWeightG:currentWeights.length?currentWeights.reduce((sum,n)=>sum+n,0)/currentWeights.length:null,averageDailyGrowthG:dailyRates.length?dailyRates.reduce((sum,n)=>sum+n,0)/dailyRates.length:null,batchesNearTarget:nearTarget},batches:growth});
 }catch(error){return errorReply(error,res,next);}
});

router.get('/batches/:batchId',async(req,res,next)=>{
 const id=uuid.safeParse(req.params.batchId);if(!id.success)return res.status(400).json({success:false,message:'Invalid batch ID.'});
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!can(member,'reports.read'))return res.status(403).json({success:false,message:'Reports permission is required to view weight records.'});
  const [records,activeBatches]=await Promise.all([getRecords(req.auth.supabase,{batchId:id.data}),getActiveBatches(req.auth.supabase,{batchId:id.data})]),batch=buildGrowth(records,activeBatches)[0];
  if(!batch)return res.status(404).json({success:false,message:'Batch not found.'});
  return res.json({success:true,batch});
 }catch(error){return errorReply(error,res,next);}
});

const weightSchema=z.object({pondId:uuid,batchId:uuid,measuredAt:dateTime,method:z.enum(['TOTAL_SAMPLE_WEIGHT','INDIVIDUAL_FISH_WEIGHTS']),sampleCount:z.number().int().positive().max(10000).optional(),combinedWeightG:z.number().finite().positive().max(1000000000).optional(),individualWeights:z.array(z.number().finite().positive().max(10000000)).max(10000).optional(),observation:z.enum(['NORMAL','LOW','HIGH','STRESSED','OTHER']).default('NORMAL'),notes:z.string().trim().max(2000).default('')}).strict().superRefine((value,ctx)=>{
 if(value.method==='TOTAL_SAMPLE_WEIGHT'&&(!value.sampleCount||!value.combinedWeightG||value.individualWeights?.length))ctx.addIssue({code:'custom',path:['combinedWeightG'],message:'Enter fish count and combined sample weight only.'});
 if(value.method==='INDIVIDUAL_FISH_WEIGHTS'&&(!value.individualWeights?.length||value.sampleCount!==undefined&&value.sampleCount!==value.individualWeights.length))ctx.addIssue({code:'custom',path:['individualWeights'],message:'Enter valid individual weights; sample count is their number.'});
});
router.post('/',async(req,res,next)=>{
 const parsed=weightSchema.safeParse(req.body);if(!parsed.success)return res.status(400).json({success:false,message:'Invalid weight observation.',errors:parsed.error.issues.map(issue=>({field:issue.path.join('.'),message:issue.message}))});
 try{
  const member=await context(req);if(!member)return res.status(403).json({success:false,message:'An active farm membership is required.'});
  if(!can(member,'stocking.write'))return res.status(403).json({success:false,message:'Stocking permission is required to record batch weights.'});
  const b=parsed.data,[prior,priorBatches]=await Promise.all([getRecords(req.auth.supabase,{batchId:b.batchId}),getActiveBatches(req.auth.supabase,{pondId:b.pondId,batchId:b.batchId})]);
  if(prior.some(row=>row.pond_id!==b.pondId)||priorBatches.some(row=>row.pond_id!==b.pondId))return res.status(400).json({success:false,message:'The selected batch does not belong to this pond.'});
  const priorGrowth=buildGrowth(prior,priorBatches)[0]?.growth;
  const averageWeightG=calculateAverageWeight(b.method,b);
  const {data,error}=await req.auth.supabase.rpc('record_batch_weight_observation',{p_batch_id:b.batchId,p_measured_at:b.measuredAt,p_method:b.method==='TOTAL_SAMPLE_WEIGHT'?'TOTAL_SAMPLE':'INDIVIDUAL',p_sample_count:b.method==='TOTAL_SAMPLE_WEIGHT'?b.sampleCount:b.individualWeights.length,p_combined_weight_g:b.method==='TOTAL_SAMPLE_WEIGHT'?b.combinedWeightG:null,p_individual_weights:b.method==='INDIVIDUAL_FISH_WEIGHTS'?b.individualWeights:[],p_observation:b.observation,p_notes:b.notes});
  if(error)throw error;
  const [records,batches]=await Promise.all([getRecords(req.auth.supabase,{batchId:b.batchId}),getActiveBatches(req.auth.supabase,{batchId:b.batchId})]),batch=buildGrowth(records,batches)[0],change=predictionChange(priorGrowth?.estimatedHarvestDate,batch?.growth.estimatedHarvestDate);
  return res.status(201).json({success:true,observationId:data,averageWeightG,batch,predictionChange:change});
 }catch(error){return errorReply(error,res,next);}
});

module.exports=router;
