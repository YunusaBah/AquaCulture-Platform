const test=require('node:test');
const assert=require('node:assert/strict');
const {convertQuantity,weightedAverageCost,calculateFeedLineCost,normalizeFeedLines,allocateCents}=require('../src/modules/farm/inventory-costing');

test('inventory unit conversion keeps mass, volume, and counts in compatible families',()=>{
 assert.equal(convertQuantity(2500,'g','kg'),2.5);
 assert.equal(convertQuantity(2,'litres','ml'),2000);
 assert.equal(convertQuantity(3,'bags','bags'),3);
 assert.throws(()=>convertQuantity(1,'kg','litres'),/incompatible/);
 assert.throws(()=>convertQuantity(1,'bags','boxes'),/incompatible/);
});

test('weighted average inventory cost and feeding cost use consistent units',()=>{
 assert.equal(weightedAverageCost(50,40,50,60),50);
 assert.equal(calculateFeedLineCost(2500,0.5),1.25);
});

test('grouped feeding lines reject duplicates and invalid quantities',()=>{
 assert.deepEqual(normalizeFeedLines([{itemId:'a',quantityGrams:100},{itemId:'b',quantityGrams:200}]),[{itemId:'a',quantityGrams:100},{itemId:'b',quantityGrams:200}]);
 assert.throws(()=>normalizeFeedLines([{itemId:'a',quantityGrams:100},{itemId:'a',quantityGrams:200}]),/once and combine/);
 assert.throws(()=>normalizeFeedLines([{itemId:'a',quantityGrams:0}]),/positive quantity/);
});

test('production expense allocations preserve every cent across batch shares',()=>{
 const rows=allocateCents(100,[{id:'a',liveQuantity:1},{id:'b',liveQuantity:2},{id:'c',liveQuantity:3}]);
 assert.equal(rows.reduce((sum,row)=>sum+row.amount,0),100);
 assert.deepEqual(rows.map(row=>row.amount),[16.67,33.33,50]);
 assert.deepEqual(allocateCents(10,[{id:'closed',liveQuantity:0}]),[]);
});
