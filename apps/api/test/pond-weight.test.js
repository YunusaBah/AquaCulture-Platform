const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {calculateAverageWeight,estimateBatchGrowth,addObservationComparison,predictionChange}=require('../src/modules/farm/growth-estimate');
const migration=fs.readFileSync(path.join(__dirname,'../../..','supabase/migrations/202701080001_pond_weight_monitoring.sql'),'utf8');

const observation=(date,weight,method='TOTAL_SAMPLE')=>({measured_at:`${date}T12:00:00.000Z`,average_weight_g:weight,method});

test('weight entry averages total samples and individual fish measurements accurately',()=>{
 assert.equal(calculateAverageWeight('TOTAL_SAMPLE_WEIGHT',{sampleCount:8,combinedWeightG:1240}),155);
 assert.equal(calculateAverageWeight('INDIVIDUAL_FISH_WEIGHTS',{individualWeights:[120,150,180]}),150);
 assert.throws(()=>calculateAverageWeight('TOTAL_SAMPLE_WEIGHT',{sampleCount:0,combinedWeightG:100}),/valid fish count/);
 assert.throws(()=>calculateAverageWeight('INDIVIDUAL_FISH_WEIGHTS',{individualWeights:[120,0]}),/positive individual/);
});

test('insufficient weight history does not generate a misleading harvest prediction',()=>{
 assert.equal(estimateBatchGrowth([observation('2026-01-01',10)],100).message,'Insufficient weighing records');
 assert.equal(estimateBatchGrowth([observation('2026-01-01',10),observation('2026-01-08',18)],100).estimatedHarvestDate,null);
});

test('dated regression estimates daily growth across irregular weighing intervals',()=>{
 const result=estimateBatchGrowth([observation('2026-01-01',10,'INITIAL'),observation('2026-01-11',20),observation('2026-01-31',40)],50);
 assert.equal(result.averageDailyGrowthG,1);
 assert.equal(result.estimatedDaysRemaining,10);
 assert.equal(result.estimatedHarvestDate,'2026-02-10');
 assert.equal(result.growthTrend,'INCREASING');
 assert.equal(result.predictionConfidence,'LOW');
});

test('multiple consistent observations earn higher confidence from real time coverage',()=>{
 const rows=[0,14,28,42,56].map((days,index)=>{const date=new Date(Date.UTC(2026,0,1+days)).toISOString().slice(0,10);return observation(date,10+days,'TOTAL_SAMPLE')});
 assert.equal(estimateBatchGrowth(rows,100).predictionConfidence,'HIGH');
});

test('decreasing and flat weight trends do not get harvest dates',()=>{
 const decreasing=estimateBatchGrowth([observation('2026-01-01',80,'INITIAL'),observation('2026-01-16',70),observation('2026-02-01',60)],100);
 const flat=estimateBatchGrowth([observation('2026-01-01',50,'INITIAL'),observation('2026-01-16',50),observation('2026-02-01',50)],100);
 assert.equal(decreasing.status,'WEIGHT_DECREASING');assert.equal(decreasing.estimatedHarvestDate,null);
 assert.equal(flat.status,'NO_MEASURABLE_GROWTH');assert.equal(flat.estimatedHarvestDate,null);
});

test('target weight is reached explicitly, and missing targets do not become zero targets',()=>{
 assert.equal(estimateBatchGrowth([observation('2026-01-01',100)],100).message,'Target weight reached');
 assert.equal(estimateBatchGrowth([observation('2026-01-01',100)],0).message,'Insufficient weighing records');
});

test('weight gain comparisons stay within each batch and compare predictions',()=>{
 const rows=[{observation_id:'a',batch_id:'one',measured_at:'2026-01-01',average_weight_g:10},{observation_id:'b',batch_id:'two',measured_at:'2026-01-02',average_weight_g:40},{observation_id:'c',batch_id:'one',measured_at:'2026-01-10',average_weight_g:18}];
 const compared=addObservationComparison(rows);
 assert.equal(compared.find(row=>row.observation_id==='c').weight_gain_g,8);
 assert.equal(compared.find(row=>row.observation_id==='b').previous_average_weight_g,null);
 assert.equal(predictionChange('2026-03-10','2026-03-05'),'Estimated harvest date moved 5 days earlier');
 assert.equal(predictionChange('2026-03-05','2026-03-10'),'Estimated harvest date moved 5 days later');
});

test('pond and weight migration is additive, farm-scoped, constrained and does not remove records',()=>{
 for(const term of ['pond_code','production_batches_farm_code_uidx','record_pond_stocking','record_batch_weight_observation','batch_weight_samples','get_farm_weight_records','private.has_farm_permission','Pond ID cannot be changed','Stocking would exceed pond capacity'])assert.ok(migration.includes(term),term);
 assert.doesNotMatch(migration,/\b(drop\s+table|truncate\s+|delete\s+from\s+public\.(ponds|production_batches|stocking_events|batch_weight_))/i);
});
