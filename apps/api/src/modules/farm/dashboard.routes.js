const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');

const router=express.Router(),dateTime=z.string().datetime({offset:true}),uuid=z.string().uuid();
router.use(requireAuth);
router.get('/',async(req,res,next)=>{
 const to=req.query.to?dateTime.safeParse(req.query.to):{success:true,data:new Date().toISOString()};
 const from=req.query.from?dateTime.safeParse(req.query.from):{success:true,data:new Date(Date.now()-29*86400000).toISOString()};
 const pond=req.query.pondId?uuid.safeParse(req.query.pondId):null;
 if(!from.success||!to.success||(pond&&!pond.success))return res.status(400).json({success:false,message:'Choose a valid dashboard date range and pond.'});
 try{
  const {data:member,error:memberError}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,permissions,farms!inner(status)').eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
  if(memberError)throw memberError;
  if(!member){return res.status(403).json({success:false,message:'An active farm membership is required.'});}
  if(member.farms?.status!=='ACTIVE')return res.status(403).json({success:false,code:'FARM_INACTIVE',message:'This farm is suspended or inactive. Contact the platform team for assistance.'});
  if(member.role!=='OWNER'&&member.permissions?.['reports.read']!==true)return res.status(403).json({success:false,message:'Your farm role cannot view production reports.'});
  const {data,error}=await req.auth.supabase.rpc('get_farm_dashboard',{p_from:from.data,p_to:to.data,p_pond_id:pond?.success?pond.data:null});
  if(error){const status=error.code==='42501'?403:error.code==='P0002'?404:error.code==='22023'?400:500;return next(Object.assign(new Error(status===500?'Dashboard could not be loaded.':error.message),{status}));}
  res.json({success:true,from:from.data,to:to.data,...data});
 }catch(error){next(error);}
});
module.exports=router;
