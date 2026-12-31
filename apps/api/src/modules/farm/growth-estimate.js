function validObservations(rows){
 return (rows||[]).map(row=>({
  id:row.observation_id||row.id,
  measuredAt:row.measured_at||row.measuredAt,
  averageWeightG:Number(row.average_weight_g??row.averageWeightG),
  method:row.method||'TOTAL_SAMPLE',
 })).filter(row=>Number.isFinite(Date.parse(row.measuredAt))&&Number.isFinite(row.averageWeightG)&&row.averageWeightG>0)
  .sort((a,b)=>Date.parse(a.measuredAt)-Date.parse(b.measuredAt));
}

function calculateAverageWeight(method,{sampleCount,combinedWeightG,individualWeights}={}){
 if(method==='TOTAL_SAMPLE_WEIGHT'){
  if(!Number.isInteger(sampleCount)||sampleCount<1||!Number.isFinite(combinedWeightG)||combinedWeightG<=0)throw new TypeError('Enter a valid fish count and combined sample weight.');
  return Number((combinedWeightG/sampleCount).toFixed(3));
 }
 if(method==='INDIVIDUAL_FISH_WEIGHTS'){
  if(!Array.isArray(individualWeights)||individualWeights.length===0||individualWeights.some(weight=>!Number.isFinite(weight)||weight<=0))throw new TypeError('Enter positive individual fish weights.');
  return Number((individualWeights.reduce((sum,weight)=>sum+weight,0)/individualWeights.length).toFixed(3));
 }
 throw new TypeError('Choose a supported weight sampling method.');
}

function estimateBatchGrowth(rows,targetWeightG){
 const observations=validObservations(rows),target=Number(targetWeightG);
 if(!observations.length)return {status:'INSUFFICIENT',message:'Insufficient weighing records',observations:[]};
 const first=observations[0],latest=observations.at(-1),previous=observations.at(-2)||null;
 const totalGainG=latest.averageWeightG-first.averageWeightG;
 const result={status:'INSUFFICIENT',message:'Insufficient weighing records',observations,latestAverageWeightG:latest.averageWeightG,
  previousAverageWeightG:previous?.averageWeightG??null,totalWeightGainG:totalGainG,averageDailyGrowthG:null,growthTrend:'INSUFFICIENT',
  estimatedDaysRemaining:null,estimatedHarvestDate:null,predictionConfidence:null};
 if(Number.isFinite(target)&&target>0&&latest.averageWeightG>=target){return {...result,status:'TARGET_REACHED',message:'Target weight reached',growthTrend:'TARGET_REACHED'};}
 if(observations.length<3)return result;
 const origin=Date.parse(first.measuredAt),xs=observations.map(row=>(Date.parse(row.measuredAt)-origin)/86400000),ys=observations.map(row=>row.averageWeightG);
 const spanDays=xs.at(-1);if(spanDays<14)return result;
 const meanX=xs.reduce((sum,value)=>sum+value,0)/xs.length,meanY=ys.reduce((sum,value)=>sum+value,0)/ys.length;
 const denominator=xs.reduce((sum,value)=>sum+(value-meanX)**2,0);
 if(denominator<=0)return result;
 const slope=xs.reduce((sum,value,index)=>sum+(value-meanX)*(ys[index]-meanY),0)/denominator;
 const intercept=meanY-slope*meanX;
 const ssTotal=ys.reduce((sum,value)=>sum+(value-meanY)**2,0);
 const ssResidual=ys.reduce((sum,value,index)=>sum+(value-(intercept+slope*xs[index]))**2,0);
 const rSquared=ssTotal===0?0:Math.max(0,Math.min(1,1-ssResidual/ssTotal));
 const growthTrend=slope>0.05?'INCREASING':slope< -0.05?'DECREASING':'STABLE';
 const confidence=observations.length>=5&&spanDays>=42&&rSquared>=0.75?'HIGH':observations.length>=4&&spanDays>=28&&rSquared>=0.5?'MODERATE':'LOW';
 const estimatedDaysRemaining=growthTrend==='INCREASING'&&Number.isFinite(target)&&target>latest.averageWeightG?Math.ceil((target-latest.averageWeightG)/slope):null;
 const estimatedHarvestDate=estimatedDaysRemaining===null?null:new Date(Date.parse(latest.measuredAt)+estimatedDaysRemaining*86400000).toISOString().slice(0,10);
 return {...result,status:estimatedHarvestDate?'PREDICTED':growthTrend==='DECREASING'?'WEIGHT_DECREASING':'NO_MEASURABLE_GROWTH',
  message:estimatedHarvestDate?null:growthTrend==='DECREASING'?'Weight has decreased; no harvest estimate is available.':'No measurable growth; no harvest estimate is available.',
  averageDailyGrowthG:slope,growthTrend,rSquared,predictionConfidence:confidence,estimatedDaysRemaining,estimatedHarvestDate,observationCount:observations.length,coverageDays:Math.round(spanDays)};
}

function predictionChange(previousDate,nextDate){
 if(!previousDate||!nextDate)return null;
 const delta=Math.round((Date.parse(`${previousDate}T00:00:00Z`)-Date.parse(`${nextDate}T00:00:00Z`))/86400000);
 if(!delta)return 'Estimated harvest date unchanged';
 return delta>0?`Estimated harvest date moved ${delta} day${delta===1?'':'s'} earlier`:`Estimated harvest date moved ${Math.abs(delta)} day${delta===-1?'':'s'} later`;
}

function addObservationComparison(records){
 const byBatch=new Map();
 for(const row of records||[]){const key=row.batch_id;if(!byBatch.has(key))byBatch.set(key,[]);byBatch.get(key).push(row);}
 const mapped=new Map();
 for(const [batchId,rows] of byBatch){
  rows.sort((a,b)=>Date.parse(a.measured_at)-Date.parse(b.measured_at));
  rows.forEach((row,index)=>mapped.set(row.observation_id,{...row,previous_average_weight_g:index?Number(rows[index-1].average_weight_g):null,
   weight_gain_g:index?Number(row.average_weight_g)-Number(rows[index-1].average_weight_g):null}));
  byBatch.set(batchId,rows);
 }
 return records.map(row=>mapped.get(row.observation_id)).sort((a,b)=>Date.parse(b.measured_at)-Date.parse(a.measured_at));
}

module.exports={validObservations,calculateAverageWeight,estimateBatchGrowth,predictionChange,addObservationComparison};
