const MASS_TO_KG={kg:1,g:0.001,lb:0.45359237}
const VOLUME_TO_LITRE={litres:1,ml:0.001}
const COUNT_UNITS=new Set(['bags','bottles','pieces','packs','boxes','units'])

function unitFamily(unit){if(Object.hasOwn(MASS_TO_KG,unit))return 'mass';if(Object.hasOwn(VOLUME_TO_LITRE,unit))return 'volume';if(COUNT_UNITS.has(unit))return unit;return null}
function convertQuantity(quantity,fromUnit,toUnit){
 if(!Number.isFinite(quantity)||quantity<0)throw new TypeError('Quantity must be a non-negative number.')
 const from=unitFamily(fromUnit),to=unitFamily(toUnit)
 if(!from||from!==to)throw new TypeError('Purchase unit is incompatible with this inventory item.')
 if(from==='mass')return quantity*MASS_TO_KG[fromUnit]/MASS_TO_KG[toUnit]
 if(from==='volume')return quantity*VOLUME_TO_LITRE[fromUnit]/VOLUME_TO_LITRE[toUnit]
 if(fromUnit!==toUnit)throw new TypeError('Counted units can only convert to the same unit.')
 return quantity
}
function weightedAverageCost(currentQuantity,currentAverageCost,purchaseQuantity,purchaseUnitCost){
 if([currentQuantity,currentAverageCost,purchaseQuantity,purchaseUnitCost].some(value=>!Number.isFinite(value))||currentQuantity<0||currentAverageCost<0||purchaseQuantity<=0||purchaseUnitCost<0)throw new TypeError('Inventory purchase values are invalid.')
 return (currentQuantity*currentAverageCost+purchaseQuantity*purchaseUnitCost)/(currentQuantity+purchaseQuantity)
}
function calculateFeedLineCost(quantityGrams,costPerKg){
 if(!Number.isFinite(quantityGrams)||quantityGrams<=0||!Number.isFinite(costPerKg)||costPerKg<0)throw new TypeError('Feed quantity and inventory cost must be valid.')
 return Math.round(quantityGrams/1000*costPerKg*100)/100
}
function normalizeFeedLines(lines){
 if(!Array.isArray(lines)||lines.length<1||lines.length>20)throw new TypeError('Add between one and twenty feed entries.')
 const seen=new Set()
 return lines.map(line=>{
  if(!line||typeof line.itemId!=='string'||!Number.isFinite(line.quantityGrams)||line.quantityGrams<=0)throw new TypeError('Each feed entry needs an item and a positive quantity in grams.')
  if(seen.has(line.itemId))throw new TypeError('Choose each feed size once and combine its quantity.')
  seen.add(line.itemId);return {itemId:line.itemId,quantityGrams:line.quantityGrams}
 })
}
function allocateCents(totalAmount,batches){
 if(!Number.isFinite(totalAmount)||totalAmount<0)throw new TypeError('Expense must be non-negative.')
 const eligible=(batches||[]).filter(row=>Number.isInteger(row.liveQuantity)&&row.liveQuantity>0)
 const totalFish=eligible.reduce((sum,row)=>sum+row.liveQuantity,0)
 if(!totalFish)return []
 const totalCents=Math.round(totalAmount*100);let allocated=0
 return eligible.map((row,index)=>{const cents=index===eligible.length-1?totalCents-allocated:Math.round(totalCents*row.liveQuantity/totalFish);allocated+=cents;return {...row,amount:cents/100}})
}

module.exports={unitFamily,convertQuantity,weightedAverageCost,calculateFeedLineCost,normalizeFeedLines,allocateCents}
