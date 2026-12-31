const express=require('express');
const {z}=require('zod');
const {requireAuth}=require('../../middleware/auth.middleware');
const {groupedPopulationTrend,inclusiveCashEnd,cashPerformance,completedBatchSurvival}=require('./dashboard-aggregates');

const router=express.Router(),dateTime=z.string().datetime({offset:true}),uuid=z.string().uuid();
router.use(requireAuth);
async function boundedRows(query){
 const {data,error}=await query.range(0,9999);
 if(error)throw error;
 if((data||[]).length===10000)throw Object.assign(new Error('Dashboard history exceeds the supported aggregation window.'),{status:503,expose:true});
 return data||[];
}
router.get('/',async(req,res,next)=>{
 const to=req.query.to?dateTime.safeParse(req.query.to):{success:true,data:new Date().toISOString()};
 const from=req.query.from?dateTime.safeParse(req.query.from):{success:true,data:new Date(Date.now()-29*86400000).toISOString()};
 const pond=req.query.pondId?uuid.safeParse(req.query.pondId):null;
 if(!from.success||!to.success||(pond&&!pond.success))return res.status(400).json({success:false,message:'Choose a valid dashboard date range and pond.'});
 try{
  const {data:member,error:memberError}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,permissions,farms!inner(status)').eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle();
  if(memberError)throw memberError;
  let effectiveMember=member;
  if(!effectiveMember&&req.auth.isPlatformAdmin){const {data:farm,error}=await req.auth.supabase.from('farms').select('id,status').eq('status','ACTIVE').order('created_at',{ascending:true}).limit(1).maybeSingle();if(error)throw error;if(farm)effectiveMember={farm_id:farm.id,role:'OWNER',permissions:{},farms:{status:farm.status}};}
  if(!effectiveMember){return res.status(403).json({success:false,message:'An active farm membership is required.'});}
  if(effectiveMember.farms?.status!=='ACTIVE')return res.status(403).json({success:false,code:'FARM_INACTIVE',message:'This farm is suspended or inactive. Contact the Aqua Gambia administrator for assistance.'});
  if(effectiveMember.role!=='OWNER'&&effectiveMember.permissions?.['reports.read']!==true)return res.status(403).json({success:false,message:'Your farm role cannot view production reports.'});
  const {data,error}=await req.auth.supabase.rpc('get_farm_dashboard',{p_from:from.data,p_to:to.data,p_pond_id:pond?.success?pond.data:null});
  if(error){const status=error.code==='42501'?403:error.code==='P0002'?404:error.code==='22023'?400:500;return next(Object.assign(new Error(status===500?'Dashboard could not be loaded.':error.message),{status}));}
  const client=req.auth.supabase,farmId=effectiveMember.farm_id,pondId=pond?.success?pond.data:null,now=new Date().toISOString();
  const dateQueries=[
   boundedRows(client.from('stocking_events').select('pond_id,quantity,stocked_at').eq('farm_id',farmId).gte('stocked_at',from.data).lte('stocked_at',now)),
   boundedRows(client.from('mortality_events').select('pond_id,quantity,occurred_at').eq('farm_id',farmId).gte('occurred_at',from.data).lte('occurred_at',now)),
   boundedRows(client.from('harvest_events').select('pond_id,quantity,harvested_at').eq('farm_id',farmId).gte('harvested_at',from.data).lte('harvested_at',now)),
  boundedRows(client.from('fish_transfers').select('source_pond_id,destination_pond_id,quantity_sent,quantity_received,transferred_at').eq('farm_id',farmId).gte('transferred_at',from.data).lte('transferred_at',now)),
   boundedRows(client.from('population_adjustments').select('pond_id,quantity_delta,created_at').eq('farm_id',farmId).gte('created_at',from.data).lte('created_at',now)),
  ];
  const batchScoped=effectiveMember.role==='OWNER'||effectiveMember.permissions?.['reports.read']===true;
  const cashScoped=effectiveMember.role==='OWNER'||effectiveMember.permissions?.['cash_transactions.read']===true;
  const extraQueries=[...dateQueries];
  if(batchScoped){let batches=client.from('production_batches').select('id,batch_number,pond_id,initial_quantity,stocked_at,is_closed').eq('farm_id',farmId).eq('is_closed',true).gte('stocked_at',from.data).lt('stocked_at',to.data).order('stocked_at',{ascending:false}).limit(100);if(pondId)batches=batches.eq('pond_id',pondId);extraQueries.push(boundedRows(batches));}
  if(cashScoped)extraQueries.push(boundedRows(client.from('farm_cash_transactions').select('id,transaction_type,transaction_date,amount,reversal_of').eq('farm_id',farmId).gte('transaction_date',from.data.slice(0,10)).lt('transaction_date',to.data.slice(0,10))));
  const extras=await Promise.all(extraQueries),[stockings,mortalities,harvests,transfers,populationAdjustments]=extras;
  const events=[...stockings.map(row=>({pondId:row.pond_id,at:row.stocked_at,delta:Number(row.quantity)})),...mortalities.map(row=>({pondId:row.pond_id,at:row.occurred_at,delta:-Number(row.quantity)})),...harvests.map(row=>({pondId:row.pond_id,at:row.harvested_at,delta:-Number(row.quantity)})),...transfers.flatMap(row=>[{pondId:row.source_pond_id,at:row.transferred_at,delta:-Number(row.quantity_sent)},{pondId:row.destination_pond_id,at:row.transferred_at,delta:Number(row.quantity_received)}]),...populationAdjustments.map(row=>({pondId:row.pond_id,at:row.created_at,delta:Number(row.quantity_delta)}))];
  const populationTrend=groupedPopulationTrend({currentPopulation:data.metrics?.live_fish,events,from:from.data.slice(0,10),to:inclusiveCashEnd(to.data),pondId});
  let cash=[],cashSummary=null,batchSurvival=[];
  if(batchScoped){
   const batches=extras[5]||[],batchIds=batches.map(row=>row.id);
   const [linkedMortalities,linkedHarvests,linkedTransfers,adjustments]=batchIds.length?await Promise.all([
    boundedRows(client.from('production_event_allocations').select('batch_id,quantity').eq('farm_id',farmId).eq('event_type','MORTALITY').in('batch_id',batchIds)),
    boundedRows(client.from('production_event_allocations').select('batch_id,quantity').eq('farm_id',farmId).eq('event_type','HARVEST').in('batch_id',batchIds)),
    boundedRows(client.from('fish_transfers').select('source_batch_id').eq('farm_id',farmId).in('source_batch_id',batchIds)),
    boundedRows(client.from('production_population_allocations').select('batch_id,allocation_method').in('batch_id',batchIds).eq('allocation_method','UNRESOLVED_ADJUSTMENT')),
   ]):[[],[],[],[]];
   batchSurvival=completedBatchSurvival(batches,linkedMortalities,linkedHarvests,linkedTransfers,adjustments);
  }
  if(cashScoped){const transactions=extras[batchScoped?6:5]||[],reversalIds=transactions.filter(row=>row.transaction_type==='REVERSAL').map(row=>row.reversal_of).filter(Boolean),originals=reversalIds.length?await boundedRows(client.from('farm_cash_transactions').select('id,transaction_type').eq('farm_id',farmId).in('id',reversalIds)):[];const cashFrom=from.data.slice(0,10),cashTo=inclusiveCashEnd(to.data);cash=cashPerformance(transactions,originals,cashFrom,cashTo);const [{data:summary,error:summaryError},{data:balance,error:balanceError}]=await Promise.all([client.rpc('get_farm_cash_summary',{p_from:cashFrom,p_to:cashTo}),client.rpc('get_farm_cash_summary',{p_from:null,p_to:null})]);if(summaryError)throw summaryError;if(balanceError)throw balanceError;const period=Array.isArray(summary)?summary[0]||{}:summary||{},lifetime=Array.isArray(balance)?balance[0]||{}:balance||{};cashSummary={cash_received:period.cash_received,cash_spent:period.cash_spent,net_cash_movement:lifetime.net_cash_movement};}
  res.json({success:true,from:from.data,to:to.data,...data,cashSummary,charts:{...(data.charts||{}),population_trend:populationTrend,cash_performance:cash,batch_survival:batchSurvival}});
 }catch(error){next(error);}
});
module.exports=router;
