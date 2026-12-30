const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');

const router=express.Router(),uuid=z.string().uuid(),dateTime=z.string().datetime({offset:true});
router.use(requireAuth);
async function membership(req,res,permission){
 const {data,error}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,permissions').eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
 if(error)throw error;
 let member=data;
 if(!member&&req.auth.isPlatformAdmin){const {data:farm,error:farmError}=await req.auth.supabase.from('farms').select('id,status').eq('status','ACTIVE').order('created_at',{ascending:true}).limit(1).maybeSingle();if(farmError)throw farmError;if(farm)member={farm_id:farm.id,role:'OWNER',permissions:{},farm};}
 if(!member){res.status(403).json({success:false,message:'An active farm membership is required.'});return null;}
 if(member.role!=='OWNER'&&member.permissions?.[permission]!==true){res.status(403).json({success:false,message:'Your farm role does not have permission for this operation.'});return null;}
 const {data:farm,error:farmError}=await req.auth.supabase.from('farms').select('status').eq('id',member.farm_id).maybeSingle();
 if(farmError)throw farmError;
 if(farm?.status!=='ACTIVE'){res.status(403).json({success:false,message:'The farm is not active.'});return null;}
 return member;
}
function handle(next,error){
 if(error.code==='42501')return next(Object.assign(new Error('You do not have permission for this operation.'),{status:403}));
 if(error.code==='P0002')return next(Object.assign(new Error('The requested farm record was not found.'),{status:404}));
 if(['22023','23514'].includes(error.code))return next(Object.assign(new Error('The water management details are invalid.'),{status:400}));
 next(error);
}

router.get('/management',async(req,res,next)=>{
 try{if(!await membership(req,res,'water_quality.read'))return;const {data,error}=await req.auth.supabase.rpc('get_water_management_summary');if(error)throw error;res.json({success:true,...(data||{schedules:[],critical_readings:[]})});}
 catch(error){handle(next,error);}
});

router.put('/change-schedules',async(req,res,next)=>{
 const parsed=z.object({pondId:uuid,intervalDays:z.number().int().min(1).max(365),lastChangeAt:dateTime.nullable().optional()}).strict().safeParse(req.body);
 if(!parsed.success)return res.status(400).json({success:false,message:'Provide a pond, interval from 1 to 365 days and valid last-change date if known.'});
 try{if(!await membership(req,res,'water_quality.manage'))return;const {data,error}=await req.auth.supabase.rpc('save_water_change_schedule',{p_pond_id:parsed.data.pondId,p_interval_days:parsed.data.intervalDays,p_last_change_at:parsed.data.lastChangeAt??null});if(error)throw error;res.json({success:true,scheduleId:data});}
 catch(error){handle(next,error);}
});

router.get('/changes',async(req,res,next)=>{
 const pond=req.query.pondId?uuid.safeParse(req.query.pondId):null,from=req.query.from?dateTime.safeParse(req.query.from):null,to=req.query.to?dateTime.safeParse(req.query.to):null;
 if((pond&&!pond.success)||(from&&!from.success)||(to&&!to.success))return res.status(400).json({success:false,message:'Invalid water-change filters.'});
 const page=Math.max(1,Math.min(10000,Number(req.query.page)||1)),limit=Math.max(1,Math.min(100,Number(req.query.limit)||50));
 try{const m=await membership(req,res,'water_quality.read');if(!m)return;let query=req.auth.supabase.from('water_change_events').select('id,pond_id,schedule_id,changed_at,volume_l,percent_changed,observations,recorded_by,created_at,ponds(name)',{count:'exact'}).eq('farm_id',m.farm_id).order('changed_at',{ascending:false}).range((page-1)*limit,page*limit-1);if(pond?.success)query=query.eq('pond_id',pond.data);if(from?.success)query=query.gte('changed_at',from.data);if(to?.success)query=query.lte('changed_at',to.data);const {data,error,count}=await query;if(error)throw error;res.json({success:true,records:data||[],page,limit,total:count||0});}
 catch(error){handle(next,error);}
});

router.post('/changes',async(req,res,next)=>{
 const parsed=z.object({pondId:uuid,changedAt:dateTime,volumeL:z.number().finite().positive().max(100000000).nullable().optional(),percentChanged:z.number().finite().positive().max(100).nullable().optional(),observations:z.string().max(2000).optional().default('')}).strict().refine(v=>v.volumeL!=null||v.percentChanged!=null,'Enter volume or percentage changed').safeParse(req.body);
 if(!parsed.success)return res.status(400).json({success:false,message:'Enter a valid pond, date and volume or percentage changed.'});
 try{if(!await membership(req,res,'water_quality.write'))return;const b=parsed.data;const {data,error}=await req.auth.supabase.rpc('record_water_change',{p_pond_id:b.pondId,p_changed_at:b.changedAt,p_volume_l:b.volumeL??null,p_percent_changed:b.percentChanged??null,p_observations:b.observations});if(error)throw error;res.status(201).json({success:true,id:data});}
 catch(error){handle(next,error);}
});

module.exports=router;
