'use strict'

function openingBookValue(originalCost, accumulatedDepreciation){
 const cost=Number(originalCost),accumulated=Number(accumulatedDepreciation)
 if(!Number.isFinite(cost)||!Number.isFinite(accumulated)||cost<0||accumulated<0||accumulated>cost)throw new RangeError('Accumulated depreciation must be between zero and original cost.')
 return Math.round((cost-accumulated+Number.EPSILON)*100)/100
}

function monthlyDepreciation({cost,residual=0,usefulLifeYears,method='STRAIGHT_LINE',rate=0,bookValue=cost}){
 const original=Number(cost),salvage=Number(residual),life=Number(usefulLifeYears),current=Number(bookValue)
 if(![original,salvage,life,current].every(Number.isFinite)||original<0||salvage<0||salvage>original||current<salvage)throw new RangeError('Asset values must be finite and within the asset value range.')
 if(method==='NONE'||original===salvage)return 0
 if(life<=0)throw new RangeError('Useful life must be greater than zero.')
 let amount
 if(method==='STRAIGHT_LINE')amount=(original-salvage)/(life*12)
 else if(method==='REDUCING_BALANCE'){const annual=Number(rate);if(!Number.isFinite(annual)||annual<=0||annual>100)throw new RangeError('Reducing balance requires an annual rate above zero and at most 100%.');amount=current*annual/1200}
 else throw new RangeError('Unknown depreciation method.')
 return Math.max(0,Math.min(Math.round((current-salvage+Number.EPSILON)*100)/100,Math.round((amount+Number.EPSILON)*100)/100))
}

function cappedRecovery({target,recovered,quantityKg=0,fish=0,revenue=0,method,rate}){
 const cap=Math.max(0,Number(target)-Number(recovered)),unit=Number(rate)
 if(![target,recovered,quantityKg,fish,revenue,unit].every(Number.isFinite)||unit<0)throw new RangeError('Recovery values must be finite and non-negative.')
 const calculated=method==='PER_KG'?Number(quantityKg)*unit:method==='PER_FISH'?Number(fish)*unit:method==='PERCENTAGE_OF_SALES'?Number(revenue)*unit/100:NaN
 if(!Number.isFinite(calculated))throw new RangeError('Unknown recovery method.')
 return Math.min(cap,Math.max(0,Math.round((calculated+Number.EPSILON)*100)/100))
}

module.exports={openingBookValue,monthlyDepreciation,cappedRecovery}
