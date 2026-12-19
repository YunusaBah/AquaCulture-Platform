const MASS_TO_KG = Object.freeze({ kg: 1, g: 0.001, lb: 0.45359237 })

function normalizePackage(packageSize, packageUnit, packageCount, packagePrice) {
  if (!Number.isFinite(packageSize) || packageSize <= 0 || !Number.isFinite(packageCount) || packageCount <= 0 || !Number.isFinite(packagePrice) || packagePrice < 0) {
    throw new RangeError('Package size/count must be positive and package price cannot be negative.')
  }
  if (packageUnit === 'litre') return { quantity: packageSize * packageCount, unit: 'litre', unitCost: packagePrice / packageSize }
  const factor = MASS_TO_KG[packageUnit]
  if (!factor) throw new RangeError('Feed package unit must be kg, g, lb, or litre.')
  const quantity = packageSize * packageCount * factor
  return { quantity, unit: 'kg', unitCost: packagePrice / (packageSize * factor) }
}

// The database applies these allocations in a transaction; this deterministic
// helper mirrors FIFO and cent rounding for API tests and previews.
function consumeFifo(lots, requestedQuantity) {
  if (!Number.isFinite(requestedQuantity) || requestedQuantity <= 0) throw new RangeError('Consumption quantity must be positive.')
  let remainder = requestedQuantity
  const selected = []
  for (const lot of [...lots].sort((a, b) => new Date(a.purchased_at) - new Date(b.purchased_at) || String(a.id).localeCompare(String(b.id)))) {
    const available = Number(lot.quantity_remaining)
    if (!(available > 0)) continue
    const quantity = Math.min(available, remainder)
    const unitCost = Number(lot.unit_cost)
    const cumulativeCost = qty => Math.round(qty * unitCost * 100) / 100
    const prior = Number(lot.quantity_purchased) > 0 ? Number(lot.quantity_purchased) - available : 0
    const cost = quantity === available && Number.isFinite(Number(lot.total_amount))
      ? Math.round((Number(lot.total_amount) - cumulativeCost(prior)) * 100) / 100
      : cumulativeCost(prior + quantity) - cumulativeCost(prior)
    selected.push({ lotId: lot.id, quantity, cost })
    remainder -= quantity
    if (remainder < 1e-9) { remainder = 0; break }
  }
  if (remainder > 0) throw new RangeError('Insufficient compatible feed inventory.')
  return selected
}

function allocateCents(total, cohorts) {
  if (!Number.isFinite(total) || total < 0) throw new RangeError('Total cost cannot be negative.')
  const eligible = cohorts.filter(row => Number(row.live_quantity) > 0 && !row.is_closed)
  const population = eligible.reduce((sum, row) => sum + Number(row.live_quantity), 0)
  if (!population) return []
  let assigned = 0
  const parts = eligible.map(row => {
    let amount = Math.round(total * Number(row.live_quantity) / population * 100) / 100
    if (assigned + amount > total) amount = Math.round((total - assigned) * 100) / 100
    assigned += amount
    return { batchId: row.id, amount }
  })
  if (assigned !== total) parts.at(-1).amount = Math.round((parts.at(-1).amount + total - assigned) * 100) / 100
  return parts
}

module.exports = { normalizePackage, consumeFifo, allocateCents }
