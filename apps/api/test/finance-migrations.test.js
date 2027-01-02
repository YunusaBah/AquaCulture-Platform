const test=require('node:test')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const path=require('node:path')

const root=path.join(__dirname,'../../..')
const read=file=>fs.readFileSync(path.join(root,file),'utf8')

test('finance completion migrations are additive, farm-scoped and lock down new ledger objects',()=>{
 const base=read('supabase/migrations/202701150001_cash_finance_completion.sql')
 const idempotency=read('supabase/migrations/202701150002_finance_idempotency_hardening.sql')
 const supplier=read('supabase/migrations/202701150003_inventory_supplier_idempotency.sql')
 for(const sql of [base,idempotency,supplier]){
  assert.doesNotMatch(sql,/^\s*(drop\s+table|truncate|delete\s+from)\b/im)
  assert.match(sql,/security definer/i)
  assert.match(sql,/revoke all on function/i)
 }
 assert.match(base,/create table public\.farm_cash_opening_balances/i)
 assert.match(base,/create table public\.farm_finance_payables/i)
 assert.match(base,/create table public\.farm_finance_payable_payments/i)
 assert.match(base,/enable row level security/i)
 assert.match(base,/get_aqua_cash_position/i)
 assert.match(base,/get_aqua_finance_period_report/i)
 assert.match(base,/get_aqua_finance_obligations/i)
 assert.match(base,/FINANCE_PAYABLE_PAYMENT/)
 assert.match(idempotency,/idempotency key was used for a different request/i)
 assert.match(supplier,/different supplier/i)
})

test('inventory purchases create supplier payables and expose supplier identity in purchase history',()=>{
 const routes=read('apps/api/src/modules/farm/resource-management.routes.js')
 const ui=read('apps/web/src/pages/InventoryModule.jsx')
 assert.match(routes,/supplierName:z\.string\(\)\.trim\(\)\.min\(1\)\.max\(160\)/)
 assert.match(routes,/purchase_farm_inventory_with_supplier/)
 assert.match(ui,/Supplier \/ Payee/)
 assert.match(ui,/row\.supplier_name/)
})
