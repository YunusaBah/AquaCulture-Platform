'use strict'

const express=require('express')
const {z}=require('zod')
const {requireAuth}=require('../../middleware/auth.middleware')

const uuid=z.string().uuid()
const date=z.iso.date()
const methods=['Cash','Bank Transfer','Mobile Money','Other']
async function member(req,res,permission){
 const {data,error}=await req.auth.supabase.from('farm_memberships')
  .select('farm_id,role,permissions,farms!inner(status)')
  .eq('user_id',req.auth.user.id).eq('is_active',true).maybeSingle()
 if(error)throw error
 if(!data||data.farms.status!=='ACTIVE'){res.status(403).json({success:false,message:'An active farm membership is required.'});return null}
 const allowed=data.role==='OWNER'||data.permissions?.[permission]===true
 if(!allowed){res.status(403).json({success:false,message:'Your farm role does not have permission for this operation.'});return null}
 return data
}
function parse(schema,req,res){
 const result=schema.safeParse(req.body)
 if(!result.success){res.status(400).json({success:false,message:'Invalid finance details.',errors:result.error.issues.map(issue=>({field:issue.path.join('.'),message:issue.message}))});return null}
 return result.data
}
function fail(error,res,next){
 const known={'42501':[403,'You do not have permission for this operation.'],'P0002':[404,'The requested finance record was not found.'],'23505':[409,'A matching record already exists.'],'23514':[409,error.message||'The amount exceeds the outstanding balance.'],'22023':[400,error.message||'One or more finance values are invalid.'],'22P02':[400,'An ID or numeric value is invalid.']}
 if(known[error.code]){const [status,message]=known[error.code];return res.status(status).json({success:false,message})}
 return next(error)
}

function createFinanceRouter({authenticate=requireAuth}={}){
 const router=express.Router()
 router.use(authenticate)
 router.get('/position',async(req,res,next)=>{
 try{if(!await member(req,res,'cash_transactions.read'))return
  const {data,error}=await req.auth.supabase.rpc('get_aqua_cash_position')
  if(error)throw error
  return res.json({success:true,position:data||{openingConfigured:false,openingBalance:0,availableCash:0}})
 }catch(error){return fail(error,res,next)}
})

const openingSchema=z.object({
 amount:z.number().finite().min(0).max(999999999999.99),
 effectiveDate:date,
 notes:z.string().trim().max(1000).default(''),
 reason:z.string().trim().min(3).max(500)
}).strict()
router.post('/opening-balance',async(req,res,next)=>{
 const b=parse(openingSchema,req,res);if(!b)return
 try{if(!await member(req,res,'cash_transactions.write'))return
  const {data,error}=await req.auth.supabase.rpc('set_aqua_cash_opening_balance',{
   p_amount:b.amount,p_effective_date:b.effectiveDate,p_notes:b.notes,p_reason:b.reason
  })
  if(error)throw error
  return res.status(201).json({success:true,id:data})
 }catch(error){return fail(error,res,next)}
})

router.get('/reports',async(req,res,next)=>{
 const from=date.safeParse(req.query.from),to=date.safeParse(req.query.to)
 if(!from.success||!to.success||from.data>to.data)return res.status(400).json({success:false,message:'Choose a valid report period.'})
 try{if(!await member(req,res,'cash_transactions.read'))return
  const {data,error}=await req.auth.supabase.rpc('get_aqua_finance_period_report',{p_from:from.data,p_to:to.data})
  if(error)throw error
  return res.json({success:true,report:data||{}})
 }catch(error){return fail(error,res,next)}
})

const payableSchema=z.object({
 type:z.enum(['SUPPLIER','PAYROLL','OTHER']),
 payee:z.string().trim().min(1).max(160),
 description:z.string().trim().min(2).max(500),
 amount:z.number().finite().positive().max(999999999999.99),
 dueDate:date.nullable().optional(),
 notes:z.string().trim().max(2000).default(''),
 idempotencyKey:uuid
}).strict()
router.post('/payables',async(req,res,next)=>{
 const b=parse(payableSchema,req,res);if(!b)return
 try{if(!await member(req,res,'cash_transactions.write'))return
  const {data,error}=await req.auth.supabase.rpc('create_aqua_finance_payable',{
   p_type:b.type,p_payee:b.payee,p_description:b.description,p_amount:b.amount,
   p_due_date:b.dueDate||null,p_notes:b.notes,p_idempotency_key:b.idempotencyKey
  })
  if(error)throw error
  return res.status(201).json({success:true,id:data})
 }catch(error){return fail(error,res,next)}
})

const paymentSchema=z.object({
 amount:z.number().finite().positive().max(999999999999.99),
 paidAt:date,
 method:z.enum(methods),
 reference:z.string().trim().max(160).default(''),
 notes:z.string().trim().max(2000).default(''),
 idempotencyKey:uuid
}).strict()
router.post('/payables/:id/pay',async(req,res,next)=>{
 const id=uuid.safeParse(req.params.id),b=parse(paymentSchema,req,res)
 if(!id.success||!b)return res.status(400).json({success:false,message:'Enter a valid payable and payment.'})
 try{if(!await member(req,res,'cash_transactions.write'))return
  const {data,error}=await req.auth.supabase.rpc('record_aqua_finance_payable_payment',{
   p_payable_id:id.data,p_amount:b.amount,p_paid_at:b.paidAt,p_method:b.method,
   p_reference:b.reference,p_notes:b.notes,p_idempotency_key:b.idempotencyKey
  })
  if(error)throw error
  return res.status(201).json({success:true,cashTransactionId:data})
 }catch(error){return fail(error,res,next)}
})

const reversalSchema=z.object({reason:z.string().trim().min(3).max(500),date}).strict()
router.post('/payments/:id/reverse',async(req,res,next)=>{
 const id=uuid.safeParse(req.params.id),b=parse(reversalSchema,req,res)
 if(!id.success||!b)return res.status(400).json({success:false,message:'Enter a valid payment reversal.'})
 try{if(!await member(req,res,'cash_transactions.write'))return
  const {data,error}=await req.auth.supabase.rpc('reverse_aqua_finance_payable_payment',{
   p_payment_id:id.data,p_reason:b.reason,p_date:b.date
  })
  if(error)throw error
  return res.status(201).json({success:true,id:data})
 }catch(error){return fail(error,res,next)}
})

 return router
}

module.exports=createFinanceRouter()
module.exports.createFinanceRouter=createFinanceRouter
