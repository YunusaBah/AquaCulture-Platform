'use strict'

const express=require('express')
const {z}=require('zod')
const {requireAuth}=require('../../middleware/auth.middleware')

const uuid=z.string().uuid()
const dateTime=z.iso.datetime({offset:true})
const reasons=['Pond overcrowding','Pond maintenance','Water quality concerns','Growth management','Production management','Other']
const transferSchema=z.object({sourcePondId:uuid,sourceBatchId:uuid,destinationPondId:uuid,quantitySent:z.number().int().positive().max(100000000),transportLosses:z.number().int().min(0).max(99999999).default(0),transferredAt:dateTime,reason:z.enum(['Pond overcrowding','Pond maintenance','Water quality concerns','Growth management','Production management','Other']),observations:z.string().max(2000).default(''),idempotencyKey:uuid}).strict().refine(v=>v.sourcePondId!==v.destinationPondId,'Choose two different ponds').refine(v=>v.transportLosses<v.quantitySent,'Transport losses must be less than fish sent')
const reversalSchema=z.object({reason:z.string().trim().min(3).max(500)}).strict()
const editSchema=z.object({transferredAt:dateTime,reason:z.enum(reasons),observations:z.string().max(2000).default('')}).strict()

function createFarmTransferRouter({authenticate=requireAuth}={}){
 const router=express.Router()
 const authorize=async(req,res,permission)=>{
  const {data,error}=await req.auth.supabase.from('farm_memberships').select('farm_id,role,permissions,farms!inner(status)').eq('user_id',req.auth.user.id).eq('is_active',true).eq('farms.status','ACTIVE').maybeSingle()
  if(error)throw error
  if(!data)return res.status(403).json({success:false,message:'Active farm membership is required.'})
  if(data.role!=='OWNER'&&data.permissions?.[permission]!==true)return res.status(403).json({success:false,message:'You do not have permission to access fish transfers.'})
  return data
 }
 router.use(authenticate)
 router.get('/batches',async(req,res,next)=>{try{const member=await authorize(req,res,'stocking.read');if(!member)return;const {data,error}=await req.auth.supabase.rpc('get_farm_transfer_batches_v2');if(error)throw error;return res.json({success:true,batches:data||[]})}catch(error){next(error)}})
 router.get('/summary',async(req,res,next)=>{try{const member=await authorize(req,res,'stocking.read');if(!member)return;const {data,error}=await req.auth.supabase.rpc('get_farm_transfer_summary');if(error)throw error;return res.json({success:true,summary:data||{}})}catch(error){next(error)}})
 router.get('/',async(req,res,next)=>{const filter=z.object({page:z.coerce.number().int().min(1).max(10000).default(1),search:z.string().max(100).default(''),from:z.iso.date().optional(),to:z.iso.date().optional(),pondId:uuid.optional()}).strict().safeParse(req.query);if(!filter.success||filter.data.from&&filter.data.to&&filter.data.from>filter.data.to)return res.status(400).json({success:false,message:'Choose valid transfer filters.'});try{const member=await authorize(req,res,'stocking.read');if(!member)return;const {page,search,from,to,pondId}=filter.data;const {data,error}=await req.auth.supabase.rpc('get_farm_transfer_records',{p_page:page,p_search:search,p_from:from||null,p_to:to||null,p_pond_id:pondId||null});if(error)throw error;return res.json({success:true,...(data||{records:[],total:0,page,limit:10})})}catch(error){next(error)}})
 router.post('/',async(req,res,next)=>{const parsed=transferSchema.safeParse(req.body);if(!parsed.success)return res.status(400).json({success:false,message:parsed.error.issues[0]?.message||'Invalid transfer details.'});try{const member=await authorize(req,res,'stocking.write');if(!member)return;const b=parsed.data;const {data,error}=await req.auth.supabase.rpc('record_fish_transfer_idempotent',{p_source_pond_id:b.sourcePondId,p_source_batch_id:b.sourceBatchId,p_destination_pond_id:b.destinationPondId,p_quantity_sent:b.quantitySent,p_transport_losses:b.transportLosses,p_transferred_at:b.transferredAt,p_reason:b.reason,p_observations:b.observations,p_idempotency_key:b.idempotencyKey});if(error)throw error;return res.status(201).json({success:true,id:data})}catch(error){next(error)}})
 router.post('/:id/reverse',async(req,res,next)=>{const id=uuid.safeParse(req.params.id),parsed=reversalSchema.safeParse(req.body);if(!id.success||!parsed.success)return res.status(400).json({success:false,message:parsed.error?.issues?.[0]?.message||'Invalid reversal details.'});try{const member=await authorize(req,res,'stocking.write');if(!member)return;const {data,error}=await req.auth.supabase.rpc('reverse_fish_transfer',{p_transfer_id:id.data,p_reason:parsed.data.reason});if(error)throw error;return res.status(201).json({success:true,id:data})}catch(error){next(error)}})
 router.patch('/:id',async(req,res,next)=>{const id=uuid.safeParse(req.params.id),parsed=editSchema.safeParse(req.body);if(!id.success||!parsed.success)return res.status(400).json({success:false,message:parsed.error?.issues?.[0]?.message||'Invalid transfer details.'});try{const member=await authorize(req,res,'stocking.write');if(!member)return;const b=parsed.data;const {data,error}=await req.auth.supabase.rpc('update_fish_transfer_details',{p_transfer_id:id.data,p_transferred_at:b.transferredAt,p_reason:b.reason,p_observations:b.observations});if(error)throw error;return res.json({success:true,id:data})}catch(error){next(error)}})
 return router
}

module.exports={createFarmTransferRouter}
