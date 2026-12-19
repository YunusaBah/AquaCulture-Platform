import { useCallback, useEffect, useState } from 'react'

const money = value => `GMD ${Number(value || 0).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`

export default function ProductionCosting({ call, can, token }) {
  const [batches, setBatches] = useState([])
  const [lots, setLots] = useState([])
  const [expenses, setExpenses] = useState([])
  const [notice, setNotice] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const refresh = useCallback(async () => {
    setBusy(true); setError('')
    try {
      const [costs, inventory, expenseRows] = await Promise.all([call('/production-costs'), call('/feed-lots').catch(e => e.status === 403 ? { lots: [] } : Promise.reject(e)), call('/production-costs/expenses')])
      setBatches(costs.batches || []); setLots(inventory.lots || []); setExpenses(expenseRows.records || [])
    } catch (e) { setError(e.message) } finally { setBusy(false) }
  }, [call])
  useEffect(() => { const timer = window.setTimeout(() => { void refresh() }, 0); return () => window.clearTimeout(timer) }, [refresh])
  const live = batches.reduce((n, b) => n + Number(b.live_quantity || 0), 0)
  const allComplete = batches.every(b => b.cost_complete)
  const costs = batches.reduce((n, b) => n + (b.cost_complete ? Number(b.remaining_cost || 0) : 0), 0)
  const feedCost = batches.reduce((n, b) => n + Number(b.feed_cost || 0), 0)
  const directCosts = batches.reduce((n, b) => n + Number(b.direct_expenses || 0), 0)
  const openLots = lots.filter(l => Number(l.quantity_remaining) > 0)
  async function receive(event) {
    event.preventDefault(); setBusy(true); setError('')
    const form = event.currentTarget; const raw = Object.fromEntries(new FormData(form))
    const body = { ...raw, packageSize: Number(raw.packageSize), packageCount: Number(raw.packageCount), packagePrice: Number(raw.packagePrice), purchasedAt: new Date(raw.purchasedAt).toISOString() }
    for (const key of ['brand','formulation','pelletSize','supplier','lotNumber']) if (!body[key]) body[key] = null
    try { await call('/feed-lots', { method: 'POST', body: JSON.stringify(body) }); form.reset(); await refresh() }
    catch (e) { setError(e.message) } finally { setBusy(false) }
  }
  async function expense(event) {
    event.preventDefault(); setBusy(true); setError(''); setNotice('')
    const form = event.currentTarget; const raw = Object.fromEntries(new FormData(form))
    const body = { ...raw, amount: Number(raw.amount), occurredAt: new Date(raw.occurredAt).toISOString() }
    try { await call('/production-costs/expenses', { method: 'POST', body: JSON.stringify(body) }); form.reset(); setNotice('Direct production expense recorded.'); await refresh() }
    catch (e) { setError(e.message) } finally { setBusy(false) }
  }
  async function reverseExpense(record) {
    if (!window.confirm(`Reverse the remaining GMD ${Math.max(0, Number(record.amount) - Number(record.reversed_amount || 0)).toFixed(2)} from this expense?`)) return
    const reason = window.prompt('Enter the correction reason (required):')
    if (!reason?.trim()) return
    setBusy(true); setError(''); setNotice('')
    try { await call(`/production-costs/expenses/${record.id}/reversals`, { method: 'POST', body: JSON.stringify({ amount: null, reason: reason.trim(), idempotencyKey: crypto.randomUUID() }) }); setNotice('Expense reversal recorded in the audit trail.'); await refresh() }
    catch (e) { setError(e.message) } finally { setBusy(false) }
  }
  async function exportExpenses() {
    setBusy(true); setError('')
    try {
      const response = await fetch(`${import.meta.env.VITE_API_BASE_URL || 'http://localhost:5000'}/api/v1/farm/operations/production-costs/expenses/export.csv`, { headers: { Authorization: `Bearer ${token}` } })
      if (!response.ok) throw new Error('Could not export production expenses.')
      const url = URL.createObjectURL(await response.blob()); const link = document.createElement('a'); link.href = url; link.download = 'production-expenses.csv'; link.click(); URL.revokeObjectURL(url)
    } catch (e) { setError(e.message) } finally { setBusy(false) }
  }
  return <section className="farm-card">
    <div className="farm-card-title"><div><span className="eyebrow">FARM OPERATIONS</span><h2>Production costing</h2><p className="text-secondary">Batch values are shown in Dalasi. Historical batches with unresolved allocations are flagged as incomplete.</p></div><button className="btn btn-sm btn-outline-success" disabled={busy} onClick={() => void refresh()}>Refresh</button></div>
    {error && <div className="alert alert-danger" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <div className="farm-metrics"><article><span>Live fish</span><strong>{live.toLocaleString()}</strong></article><article><span>Remaining production cost</span><strong>{batches.length ? allComplete ? money(costs) : 'Incomplete' : '—'}</strong></article><article><span>FIFO feed expenditure</span><strong>{money(feedCost)}</strong></article><article><span>Direct batch expenses</span><strong>{money(directCosts)}</strong></article><article><span>Open FIFO lots</span><strong>{openLots.length}</strong></article><article><span>Costing completeness</span><strong>{batches.filter(b => b.cost_complete).length}/{batches.length}</strong></article></div>
    {can('inventory.write') && <form className="farm-pond-form" onSubmit={receive}><h3 className="h6">Receive feed purchase lot</h3><div className="row g-3">
      { [['feedName','Feed name','text'],['feedType','Feed type','text'],['brand','Brand','text'],['formulation','Formulation','text'],['pelletSize','Pellet size','text'],['packageSize','Package size','number'],['packageUnit','Package unit','select'],['packageCount','Packages','number'],['packagePrice','Price per package (GMD)','number'],['purchasedAt','Purchase date','datetime-local'],['supplier','Supplier','text'],['lotNumber','Supplier lot number','text']].map(([key,label,type])=><div className="col-md-4" key={key}><label className="form-label" htmlFor={`cost-${key}`}>{label}</label>{key==='packageUnit'?<select className="form-select" name={key} id={`cost-${key}`} required><option value="kg">kg</option><option value="g">g</option><option value="lb">lb</option><option value="litre">litre</option></select>:<input className="form-control" name={key} id={`cost-${key}`} type={type} required={!['brand','formulation','pelletSize','supplier','lotNumber'].includes(key)} min={type==='number'?(key==='packagePrice'?'0':'0.001'):undefined} step={type==='number'?'any':undefined}/>}</div>)}
    </div><button className="btn btn-success mt-3" disabled={busy}>Save purchase lot</button></form>}
    {can('production_cost.write') && <form className="farm-pond-form" onSubmit={expense}><h3 className="h6">Record direct batch expense</h3><div className="row g-3">
      <div className="col-md-4"><label className="form-label" htmlFor="expense-batch">Production batch</label><select className="form-select" name="batchId" id="expense-batch" required><option value="">Choose batch</option>{batches.filter(b=>!b.is_closed).map(b=><option key={b.batch_id} value={b.batch_id}>{b.batch_id.slice(0,8)} · {Number(b.live_quantity).toLocaleString()} live fish</option>)}</select></div>
      <div className="col-md-4"><label className="form-label" htmlFor="expense-category">Category</label><select className="form-select" name="category" id="expense-category" required>{['MEDICINE','PUMPING','ELECTRICITY','MAINTENANCE','LABOUR','OTHER'].map(v=><option key={v}>{v}</option>)}</select></div>
      <div className="col-md-4"><label className="form-label" htmlFor="expense-amount">Amount (GMD)</label><input className="form-control" name="amount" id="expense-amount" type="number" min="0.01" step="0.01" required/></div>
      <div className="col-md-4"><label className="form-label" htmlFor="expense-date">Date</label><input className="form-control" name="occurredAt" id="expense-date" type="datetime-local" required/></div>
      <div className="col-md-8"><label className="form-label" htmlFor="expense-description">Description</label><input className="form-control" name="description" id="expense-description" minLength="3" maxLength="500" required/></div>
    </div><button className="btn btn-outline-success mt-3" disabled={busy}>Record expense</button></form>}
    <div className="d-flex flex-wrap justify-content-between align-items-center gap-2 mt-4"><h3 className="h6 fw-bold mb-0">Production expense history</h3><button type="button" className="btn btn-sm btn-outline-success" onClick={()=>void exportExpenses()} disabled={busy}>Download CSV</button></div>
    <div className="table-responsive"><table className="table table-sm align-middle"><thead><tr><th>Date</th><th>Category</th><th>Batch</th><th>Description</th><th>Amount</th><th>Reversed</th><th>Correction</th></tr></thead><tbody>{expenses.map(row=><tr key={row.id}><td>{new Date(row.occurred_at).toLocaleDateString()}</td><td>{row.category}</td><td><code>{row.batch_id.slice(0,8)}</code></td><td>{row.description}{row.corrections?.map(c=><div className="small text-secondary" key={c.id}>Reversal: {c.reason} · {money(c.amount)}</div>)}</td><td>{money(row.amount)}</td><td>{money(row.reversed_amount)}</td><td>{can('production_cost.write')&&row.production_batches?.cost_complete&&!row.production_batches?.is_closed&&!Number(row.production_batches?.harvested_quantity||0)&&!Number(row.production_batches?.mortality_quantity||0)&&Number(row.reversed_amount||0)<Number(row.amount)&&<button className="btn btn-sm btn-outline-danger" disabled={busy} onClick={()=>void reverseExpense(row)}>Reverse remaining</button>}</td></tr>)}</tbody></table>{!expenses.length&&<p className="text-secondary">No production expenses recorded.</p>}</div>
    <h3 className="h6 fw-bold mt-4">Production batches</h3>
    <div className="table-responsive"><table className="table table-sm align-middle"><thead><tr><th>Batch</th><th>Initial fish</th><th>Live fish</th><th>Cost added</th><th>Mortality loss</th><th>Harvest cost</th><th>Remaining cost</th><th>Cost per live fish</th><th>Costing status</th></tr></thead><tbody>{batches.map(b=><tr key={b.batch_id}><td><code>{b.batch_id.slice(0,8)}</code></td><td>{Number(b.initial_quantity).toLocaleString()}</td><td>{Number(b.live_quantity).toLocaleString()}</td><td>{money(b.total_cost_added)}</td><td>{money(b.mortality_loss)}</td><td>{money(b.harvested_cost)}</td><td>{b.cost_complete ? money(b.remaining_cost) : 'Incomplete'}</td><td>{!b.cost_complete || b.average_cost_per_live_fish == null ? 'Incomplete' : money(b.average_cost_per_live_fish)}</td><td>{b.cost_complete ? <span className="badge text-bg-success">Complete</span> : <span className="badge text-bg-warning">Incomplete history</span>}</td></tr>)}</tbody></table>{!batches.length&&<p className="text-secondary">No batch costing records available.</p>}</div>
    <h3 className="h6 fw-bold mt-4">Feed purchase lots (FIFO order)</h3>
    <div className="table-responsive"><table className="table table-sm align-middle"><thead><tr><th>Feed</th><th>Type</th><th>Purchased</th><th>Lot</th><th>Remaining</th><th>Unit cost</th></tr></thead><tbody>{lots.map(l=><tr key={l.id}><td>{l.feed_name}</td><td>{l.feed_type}</td><td>{new Date(l.purchased_at).toLocaleDateString()}</td><td>{l.lot_number || '—'}</td><td>{Number(l.quantity_remaining).toFixed(3)} {l.normalized_unit}</td><td>{money(l.unit_cost)} / {l.normalized_unit}</td></tr>)}</tbody></table>{!lots.length&&<p className="text-secondary">No purchase lots recorded.</p>}</div>
    {!can('production_cost.write') && <p className="small text-secondary">Your farm role can view costing records but cannot record direct production expenses.</p>}
  </section>
}
