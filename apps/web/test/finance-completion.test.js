import { test } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const root=path.join(path.dirname(fileURLToPath(import.meta.url)),'..')

test('Cash & Finance exposes available cash, audited opening balances, supplier and payroll payables, and grouped reports',()=>{
 const source=fs.readFileSync(path.join(root,'src/pages/FarmCashFinance.jsx'),'utf8')
 assert.match(source,/Available cash/)
 assert.match(source,/opening-balance/)
 assert.match(source,/Reason for setting \/ change/)
 assert.match(source,/PAYROLL/)
 assert.match(source,/SUPPLIER/)
 assert.match(source,/finance\/payables/)
 assert.match(source,/Monthly summary/)
 assert.match(source,/Category summary/)
 assert.match(source,/Record payable payment/)
})

test('Inventory purchase captures supplier and explains the automatically created payable',()=>{
 const source=fs.readFileSync(path.join(root,'src/pages/InventoryModule.jsx'),'utf8')
 assert.match(source,/Supplier \/ Payee/)
 assert.match(source,/supplier_name/)
 assert.match(source,/supplier balance was added to Cash & Finance/)
})
