import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const root=path.join(import.meta.dirname,'..','src','pages')
const source=name=>fs.readFileSync(path.join(root,name),'utf8')

test('Equipment, Harvest and Sales have separate navigation and frontend modules',()=>{
 const farm=source('FarmPage.jsx')
 for(const name of ['FarmEquipmentModule','HarvestModule','SalesModule'])assert.match(farm,new RegExp(`activeModule==='(?:equipment|harvest|sales)'&&<${name}`))
 assert.match(source('FarmEquipmentModule.jsx'),/Link existing fixed asset/)
 assert.match(source('HarvestModule.jsx'),/harvestType/)
 assert.match(source('SalesModule.jsx'),/Walk-in customer/)
})

test('Harvest form requires actual fish and weight and calculates grams from actual weight',()=>{
 const harvest=source('HarvestModule.jsx')
 assert.match(harvest,/Number\(form\.totalWeightKg\)\*1000\/Number\(form\.quantity\)/)
 assert.match(harvest,/Actual total weight \(kg\)/)
 assert.match(harvest,/idempotencyKey:crypto\.randomUUID\(\)/)
 assert.match(harvest,/Final harvest is accepted only when the recorded quantity is the batch’s entire remaining population/)
})

test('Sales uses harvested stock, independent payments, walk-ins, and no optimistic cash receipt',()=>{
 const sales=source('SalesModule.jsx')
 assert.match(sales,/request\('\/sales\/stock'\)/)
 assert.match(sales,/request\(`\/sales\/\$\{paymentSale\.id\}\/payments`/)
 assert.match(sales,/Walk-in customer/)
 assert.match(sales,/Payments are recorded separately/)
 assert.match(sales,/Payment recorded in Sales and Cash & Finance/)
})
