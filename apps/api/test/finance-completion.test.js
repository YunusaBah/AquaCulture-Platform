const test=require('node:test')
const assert=require('node:assert/strict')
const express=require('express')
const {createFinanceRouter}=require('../src/modules/farm/finance.routes')

async function withServer(router,run){
 const app=express();app.use(express.json());app.use(router)
 app.use((error,_req,res,_next)=>res.status(error.status||500).json({success:false,message:error.message}))
 const server=app.listen(0);await new Promise(resolve=>server.once('listening',resolve))
 try{return await run('http://127.0.0.1:'+server.address().port)}
 finally{await new Promise((resolve,reject)=>server.close(error=>error?reject(error):resolve()))}
}
function financeRouter({role='OWNER',permissions={},rpcResults={},rpcError=null}={},state={}){
 const supabase={
  from(table){const q={select(){return this},eq(){return this},maybeSingle:async()=>({data:table==='farm_memberships'?{farm_id:'farm-real',role,permissions,farms:{status:'ACTIVE'}}:null,error:null})};return q},
  rpc:async(name,args)=>{state.calls??=[];state.calls.push({name,args});return {data:rpcResults[name]??'record-id',error:rpcError}}
 }
 return createFinanceRouter({authenticate:(req,_res,next)=>{req.auth={user:{id:'user-real'},supabase};next()}})
}

test('cash position requires cash read permission and returns the opening balance position',async()=>{
 const state={}
 await withServer(financeRouter({rpcResults:{get_aqua_cash_position:{openingConfigured:true,openingBalance:5000,availableCash:6250}}},state),async base=>{
  const response=await fetch(base+'/position')
  assert.equal(response.status,200)
  assert.deepEqual((await response.json()).position,{openingConfigured:true,openingBalance:5000,availableCash:6250})
  assert.equal(state.calls[0].name,'get_aqua_cash_position')
 })
})

test('opening balance changes require delegated cash write permission and preserve an audit reason',async()=>{
 const state={}
 await withServer(financeRouter({role:'MANAGER',permissions:{'cash_transactions.write':true}},state),async base=>{
  const response=await fetch(base+'/opening-balance',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:7500,effectiveDate:'2027-01-01',notes:'Opening till count',reason:'Initial cash count'})})
  assert.equal(response.status,201)
  assert.equal(state.calls[0].name,'set_aqua_cash_opening_balance')
  assert.equal(state.calls[0].args.p_amount,7500)
  assert.equal(state.calls[0].args.p_reason,'Initial cash count')
 })
})

test('invalid opening balance and payable values are rejected before database writes',async()=>{
 const state={}
 await withServer(financeRouter({},state),async base=>{
  const opening=await fetch(base+'/opening-balance',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:-10,effectiveDate:'2027-01-01',reason:'Bad amount'})})
  assert.equal(opening.status,400)
  const payable=await fetch(base+'/payables',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({type:'SUPPLIER',payee:'Feed supplier',description:'Feed delivery',amount:0,idempotencyKey:'11111111-1111-4111-8111-111111111111'})})
  assert.equal(payable.status,400)
  assert.equal(state.calls?.length||0,0)
 })
})

test('supplier and payroll obligations are created through the farm-scoped payable RPC',async()=>{
 const state={}
 await withServer(financeRouter({},state),async base=>{
  const response=await fetch(base+'/payables',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({type:'PAYROLL',payee:'Farm staff',description:'January payroll',amount:4200,dueDate:'2027-01-31',notes:'Monthly wages',idempotencyKey:'22222222-2222-4222-8222-222222222222'})})
  assert.equal(response.status,201)
  assert.equal(state.calls[0].name,'create_aqua_finance_payable')
  assert.equal(state.calls[0].args.p_type,'PAYROLL')
  assert.equal(state.calls[0].args.p_amount,4200)
 })
})

test('payable payment is validated and posted as a cash payment RPC',async()=>{
 const state={}
 await withServer(financeRouter({},state),async base=>{
  const response=await fetch(base+'/payables/33333333-3333-4333-8333-333333333333/pay',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({amount:1200,paidAt:'2027-01-02',method:'Mobile Money',reference:'MM-01',notes:'Part payment',idempotencyKey:'44444444-4444-4444-8444-444444444444'})})
  assert.equal(response.status,201)
  assert.equal(state.calls[0].name,'record_aqua_finance_payable_payment')
  assert.equal(state.calls[0].args.p_amount,1200)
  assert.equal(state.calls[0].args.p_method,'Mobile Money')
 })
})
