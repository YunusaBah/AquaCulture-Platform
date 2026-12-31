const test=require('node:test');
const assert=require('node:assert/strict');
const {groupedPopulationTrend,inclusiveCashEnd,cashPerformance,completedBatchSurvival}=require('../src/modules/farm/dashboard-aggregates');

test('population trend reverses later movements to establish the selected range baseline',()=>{
 const events=[
  {pondId:'a',at:'2026-01-01T10:00:00Z',delta:100},
  {pondId:'a',at:'2026-01-02T10:00:00Z',delta:-10},
  {pondId:'b',at:'2026-01-02T11:00:00Z',delta:20},
  {pondId:'a',at:'2026-01-04T10:00:00Z',delta:-5},
 ];
 assert.deepEqual(groupedPopulationTrend({currentPopulation:105,events,from:'2026-01-01',to:'2026-01-03'}),[
  {date:'2026-01-01',fish:100},{date:'2026-01-02',fish:110},{date:'2026-01-03',fish:110},
 ]);
 assert.deepEqual(groupedPopulationTrend({currentPopulation:85,events,from:'2026-01-01',to:'2026-01-03',pondId:'a'}),[
  {date:'2026-01-01',fish:100},{date:'2026-01-02',fish:90},{date:'2026-01-03',fish:90},
 ]);
});

test('cash performance nets reversals against their original transaction type',()=>{
 const rows=[
  {id:'i1',transaction_type:'RECEIPT',transaction_date:'2026-02-01',amount:'500'},
  {id:'e1',transaction_type:'EXPENSE',transaction_date:'2026-02-01',amount:'100'},
  {id:'r1',transaction_type:'REVERSAL',reversal_of:'e1',transaction_date:'2026-02-02',amount:'20'},
 ];
 assert.deepEqual(cashPerformance(rows,[{id:'e1',transaction_type:'EXPENSE'}]),[
  {date:'2026-02-01',income:500,expenses:100},{date:'2026-02-02',income:0,expenses:-20},
 ]);
});

test('survival rates require complete harvested and mortality outcomes and exclude transferred or unresolved cohorts',()=>{
 const batches=[
  {id:'good',batch_number:7,is_closed:true,initial_quantity:100,pond_id:'a',stocked_at:'2026-01-01'},
  {id:'partial',is_closed:true,initial_quantity:40,pond_id:'a',stocked_at:'2026-01-02'},
  {id:'open',is_closed:false,initial_quantity:50,pond_id:'a',stocked_at:'2026-01-01'},
  {id:'transfer',is_closed:true,initial_quantity:80,pond_id:'b',stocked_at:'2026-01-01'},
  {id:'uncertain',is_closed:true,initial_quantity:40,pond_id:'b',stocked_at:'2026-01-01'},
 ];
 const result=completedBatchSurvival(batches,[{batch_id:'good',quantity:10},{batch_id:'partial',quantity:5}],[{batch_id:'good',quantity:90},{batch_id:'partial',quantity:20}],[{source_batch_id:'transfer'}],[{batch_id:'uncertain'}]);
 assert.deepEqual(result,[{batch_id:'good',batch_number:7,pond_id:'a',stocked_at:'2026-01-01',initial_quantity:100,harvested_quantity:90,mortality_quantity:10,survival_rate:90}]);
});

test('cash date filters convert an exclusive midnight API boundary to the last included date',()=>{
 assert.equal(inclusiveCashEnd('2026-02-02T00:00:00.000Z'),'2026-02-01');
 assert.equal(inclusiveCashEnd('2026-02-02T14:30:00.000Z'),'2026-02-02');
});
