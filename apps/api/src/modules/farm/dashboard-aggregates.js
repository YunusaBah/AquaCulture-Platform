function dateKey(value){return new Date(value).toISOString().slice(0,10)}

function inclusiveCashEnd(value){
 const date=new Date(value);
 if(Number.isNaN(date.getTime()))return null;
 if(date.getUTCHours()===0&&date.getUTCMinutes()===0&&date.getUTCSeconds()===0&&date.getUTCMilliseconds()===0)date.setUTCDate(date.getUTCDate()-1);
 return date.toISOString().slice(0,10);
}

function groupedPopulationTrend({currentPopulation,events,from,to,pondId=null}){
 const start=new Date(`${from}T00:00:00.000Z`),end=new Date(`${to}T00:00:00.000Z`);
 const deltas=new Map();let afterRange=0;
 for(const event of events){
  if(pondId&&event.pondId!==pondId)continue;
  const at=new Date(event.at);if(Number.isNaN(at.getTime()))continue;
  const delta=Number(event.delta);if(!Number.isFinite(delta))continue;
  if(at>=new Date(end.getTime()+86400000)){afterRange+=delta;continue}
  if(at>=start){const key=dateKey(at);deltas.set(key,(deltas.get(key)||0)+delta)}
 }
 let population=Math.max(0,Number(currentPopulation||0)-afterRange);
 for(const value of deltas.values())population-=value;
 population=Math.max(0,population);
 const points=[];
 for(let cursor=new Date(start);cursor<=end;cursor.setUTCDate(cursor.getUTCDate()+1)){
  population+=deltas.get(dateKey(cursor))||0;
  points.push({date:dateKey(cursor),fish:Math.max(0,population)});
 }
 const span=points.length,step=span>180?30:span>60?7:1;
 if(step===1)return points;
 const grouped=new Map();
 for(let i=0;i<points.length;i+=step){const group=points.slice(i,i+step);grouped.set(group[0].date,group.at(-1).fish)}
 return [...grouped].map(([date,fish])=>({date,fish}));
}

function cashPerformance(rows,originals=[],from,to){
 const originalTypes=new Map(originals.map(row=>[row.id,row.transaction_type]));
 const totals=new Map();
 for(const row of rows){
  const date=String(row.transaction_date).slice(0,10),amount=Number(row.amount);
  if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||!Number.isFinite(amount))continue;
  const total=totals.get(date)||{date,income:0,expenses:0};
  if(row.transaction_type==='RECEIPT')total.income+=amount;
  else if(row.transaction_type==='EXPENSE')total.expenses+=amount;
  else if(row.transaction_type==='REVERSAL'){
   const original=originalTypes.get(row.reversal_of);
   if(original==='RECEIPT')total.income-=amount;
   if(original==='EXPENSE')total.expenses-=amount;
  }
  totals.set(date,total);
 }
 const daily=[...totals.values()].sort((a,b)=>a.date.localeCompare(b.date));
 const span=from&&to?Math.floor((new Date(`${to}T00:00:00Z`)-new Date(`${from}T00:00:00Z`))/86400000)+1:daily.length;
 const step=span>180?30:span>60?7:1;
 if(step===1)return daily;
 const grouped=new Map();
 daily.forEach(row=>{const date=new Date(`${row.date}T00:00:00Z`);if(step===30)date.setUTCDate(1);else if(step===7)date.setUTCDate(date.getUTCDate()-((date.getUTCDay()+6)%7));const key=date.toISOString().slice(0,10);const value=grouped.get(key)||{date:key,income:0,expenses:0};value.income+=row.income;value.expenses+=row.expenses;grouped.set(key,value)});
 return [...grouped.values()];
}

function completedBatchSurvival(batches,mortalityAllocations,harvestAllocations,transfers,adjustments){
 const mortalityByBatch=new Map(),harvestByBatch=new Map();
 for(const item of mortalityAllocations)mortalityByBatch.set(item.batch_id,(mortalityByBatch.get(item.batch_id)||0)+Number(item.quantity||0));
 for(const item of harvestAllocations)harvestByBatch.set(item.batch_id,(harvestByBatch.get(item.batch_id)||0)+Number(item.quantity||0));
 const excluded=new Set([...transfers.map(row=>row.source_batch_id),...adjustments.map(row=>row.batch_id)]);
 return batches.filter(batch=>batch.is_closed&&batch.initial_quantity>0&&!excluded.has(batch.id)).flatMap(batch=>{
  const deaths=mortalityByBatch.get(batch.id)||0,harvested=harvestByBatch.get(batch.id)||0,initial=Number(batch.initial_quantity);
  // A rate is only meaningful when recorded harvest and mortality account for
  // the full original cohort. Otherwise the chart would imply an outcome for
  // fish that may have been lost in an unrecorded adjustment.
  if(!Number.isFinite(initial)||deaths<0||harvested<0||deaths+harvested!==initial)return [];
  return [{batch_id:batch.id,batch_number:batch.batch_number??null,pond_id:batch.pond_id,stocked_at:batch.stocked_at,initial_quantity:initial,harvested_quantity:harvested,mortality_quantity:deaths,survival_rate:(harvested/initial)*100}];
 });
}

module.exports={groupedPopulationTrend,inclusiveCashEnd,cashPerformance,completedBatchSurvival};
