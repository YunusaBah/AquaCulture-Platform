const test = require('node:test')
const assert = require('node:assert/strict')
const { normalizePackage, consumeFifo, allocateCents } = require('../src/modules/farm/production-costing')

test('normalizes packages to kilograms and preserves purchase cost', () => {
  assert.deepEqual(normalizePackage(25, 'kg', 1, 1950), { quantity: 25, unit: 'kg', unitCost: 78 })
  assert.deepEqual(normalizePackage(50, 'kg', 1, 3700), { quantity: 50, unit: 'kg', unitCost: 74 })
  assert.equal(normalizePackage(500, 'g', 2, 100).quantity, 1)
  assert.equal(normalizePackage(1, 'lb', 1, 45.359237).unitCost, 100)
  assert.deepEqual(normalizePackage(20, 'litre', 2, 400), { quantity: 40, unit: 'litre', unitCost: 20 })
  assert.throws(() => normalizePackage(1, 'bag', 1, 10), /unit/)
})

test('consumes the oldest inventory lots first and splits across lots', () => {
  const selected = consumeFifo([
    { id: 'later', purchased_at: '2026-02-01', quantity_remaining: 10, unit_cost: 74 },
    { id: 'first', purchased_at: '2026-01-01', quantity_remaining: 2, unit_cost: 78 },
  ], 3)
  assert.deepEqual(selected, [
    { lotId: 'first', quantity: 2, cost: 156 },
    { lotId: 'later', quantity: 1, cost: 74 },
  ])
  assert.throws(() => consumeFifo([{ id: 'few', purchased_at: '2026-01-01', quantity_remaining: 1, unit_cost: 5 }], 2), /Insufficient/)
})

test('allocates exact cents by eligible live population and skips closed cohorts', () => {
  const shares = allocateCents(10, [
    { id: 'a', live_quantity: 1, is_closed: false },
    { id: 'b', live_quantity: 2, is_closed: false },
    { id: 'closed', live_quantity: 100, is_closed: true },
    { id: 'empty', live_quantity: 0, is_closed: false },
  ])
  assert.deepEqual(shares, [{ batchId: 'a', amount: 3.33 }, { batchId: 'b', amount: 6.67 }])
  assert.equal(shares.reduce((sum, row) => sum + row.amount, 0), 10)
  assert.deepEqual(allocateCents(3, []), [])
})
