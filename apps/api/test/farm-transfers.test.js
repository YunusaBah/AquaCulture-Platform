'use strict'
const test=require('node:test')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const path=require('node:path')
const express=require('express')
const {createFarmTransferRouter}=require('../src/modules/farm/transfers.routes')
const root=path.join(__dirname,'../../..')

function createServer(permission='stocking.write'){
 const calls=[]
 const client={from(){return {select(){return this},eq(){return this},maybeSingle:async()=>({data:{farm_id:'farm',role:'WORKER',permissions:{[permission]:true},farms:{status:'ACTIVE'}},error:null})}},rpc:async(name,args)=>{calls.push({name,args});return {data:'transfer-id',error:null}}}
 const app=express();app.use(express.json());app.use('/transfers',createFarmTransferRouter({authenticate(req,_res,next){req.auth={user:{id:'user'},supabase:client};next()}}));app.use((error,_req,res,_next)=>res.status(error.status||500).json({message:error.message}))
 const server=app.listen(0)
 return new Promise(resolve=>server.once('listening',()=>resolve({base:`http://127.0.0.1:${server.address().port}/transfers`,calls,close:()=>new Promise(done=>server.close(done))})))
}
const body={sourcePondId:'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',sourceBatchId:'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',destinationPondId:'cccccccc-cccc-4ccc-8ccc-cccccccccccc',quantitySent:200,transportLosses:0,transferredAt:'2027-01-01T12:00:00.000Z',reason:'Pond overcrowding',observations:'',idempotencyKey:'dddddddd-dddd-4ddd-8ddd-dddddddddddd'}

test('transfer API requires a unique request key and calls the atomic idempotent RPC',async()=>{const server=await createServer();try{const invalid=await fetch(server.base,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...body,idempotencyKey:undefined})});assert.equal(invalid.status,400);assert.equal(server.calls.length,0);const response=await fetch(server.base,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});assert.equal(response.status,201);assert.equal(server.calls[0].name,'record_fish_transfer_idempotent');assert.equal(server.calls[0].args.p_quantity_sent,200)}finally{await server.close()}})
test('transfer reversal requires a reason and calls the audited atomic RPC',async()=>{const server=await createServer();try{const response=await fetch(`${server.base}/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee/reverse`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({reason:'Duplicate entry'})});assert.equal(response.status,201);assert.equal(server.calls[0].name,'reverse_fish_transfer')}finally{await server.close()}})
test('transfer filters reject malformed dates and pond identifiers',async()=>{const server=await createServer('stocking.read');try{const response=await fetch(`${server.base}?pondId=not-a-uuid&from=tomorrow`);assert.equal(response.status,400);assert.equal(server.calls.length,0)}finally{await server.close()}})
test('transfer migration adds idempotency and reversible audit without replacing the original transfer ledger',()=>{const sql=fs.readFileSync(path.join(root,'supabase/migrations/202701140001_fish_transfer_audit_and_idempotency.sql'),'utf8');for(const name of ['record_fish_transfer_idempotent','reverse_fish_transfer','get_farm_transfer_summary','get_farm_transfer_records'])assert.match(sql,new RegExp(`create (?:or replace )?function public\.${name}`));assert.match(sql,/unique\(farm_id,idempotency_key\)/);assert.match(sql,/fish_transfer_reversals/);assert.match(sql,/source_cost_removed/);assert.match(sql,/production_cost_ledger/);assert.doesNotMatch(sql,/drop table|truncate\s/i)})
