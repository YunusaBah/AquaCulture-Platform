import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import './AdminPage.css'

const API = import.meta.env.VITE_API_BASE_URL || 'http://localhost:5000'
const STATUSES = ['PENDING', 'AWAITING_PAYMENT', 'PAYMENT_REVIEW', 'APPROVED', 'REJECTED']

function AdminPage() {
  const [session, setSession] = useState(null)
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [notice, setNotice] = useState('')
  const [busy, setBusy] = useState(false)
  const [filter, setFilter] = useState('PENDING')
  const [applications, setApplications] = useState([])
  const [selected, setSelected] = useState(null)
  const [payments, setPayments] = useState([])
  const [ownerEmail, setOwnerEmail] = useState('')
  const [paymentForm, setPaymentForm] = useState({ amount: '', currency: 'GMD', paymentMethod: '', paymentReference: '' })

  useEffect(() => {
    if (!supabase) return undefined
    supabase.auth.getSession().then(({ data }) => setSession(data.session))
    const { data } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      setSession(nextSession)
      setApplications([])
      setSelected(null)
      setNotice('')
    })
    return () => data.subscription.unsubscribe()
  }, [])

  const request = useCallback(async (path, options = {}) => {
    if (!session?.access_token) throw new Error('Your session has expired. Sign in again.')
    const response = await fetch(`${API}/api/v1/admin${path}`, {
      ...options,
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${session.access_token}`, ...options.headers },
    })
    const result = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(result.message || 'The request could not be completed.')
    return result
  }, [session])

  const loadApplications = useCallback(async () => {
    if (!session) return
    setBusy(true)
    try {
      const result = await request(`/applications?status=${encodeURIComponent(filter)}`)
      setApplications(result.applications || [])
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }, [filter, request, session])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      void loadApplications()
    }, 0)

    return () => window.clearTimeout(timer)
  }, [loadApplications])

  async function signIn(event) {
    event.preventDefault(); setBusy(true); setNotice('')
    try {
      const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
      if (error) throw error
      setPassword('')
    } catch (error) { setNotice(error.message || 'Sign-in failed.') }
    finally { setBusy(false) }
  }

  async function signOut() { await supabase.auth.signOut(); setSession(null) }

  async function openApplication(application) {
    setSelected(application); setPayments([]); setOwnerEmail(application.email || '')
    try {
      const result = await request(`/applications/${application.id}/payments`)
      setPayments(result.payments || [])
    } catch (error) { setNotice(error.message) }
  }

  async function changeStatus(status) {
    if (!selected) return
    setBusy(true); setNotice('')
    try {
      await request(`/applications/${selected.id}/status`, { method: 'PATCH', body: JSON.stringify({ status }) })
      setNotice(`Application moved to ${status.replaceAll('_', ' ').toLowerCase()}.`)
      setSelected(null); await loadApplications()
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }

  async function addPayment(event) {
    event.preventDefault(); if (!selected) return
    setBusy(true); setNotice('')
    try {
      await request(`/applications/${selected.id}/payments`, {
        method: 'POST',
        body: JSON.stringify({ ...paymentForm, amount: Number(paymentForm.amount) }),
      })
      setPaymentForm({ amount: '', currency: 'GMD', paymentMethod: '', paymentReference: '' })
      await openApplication(selected); await loadApplications()
      setNotice('Payment reference recorded. It still requires independent verification.')
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }

  async function reviewPayment(paymentId, decision) {
    setBusy(true); setNotice('')
    try {
      await request(`/applications/${selected.id}/payments/${paymentId}/review`, {
        method: 'PATCH', body: JSON.stringify({ decision }),
      })
      await openApplication(selected); setNotice(`Payment marked ${decision.toLowerCase()}.`)
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }

  async function approve() {
    if (!selected || !ownerEmail.trim()) return
    if (!window.confirm('Invite this owner and create the farm workspace? This action cannot be undone from this screen.')) return
    setBusy(true); setNotice('')
    try {
      const result = await request(`/applications/${selected.id}/approve`, {
        method: 'POST', body: JSON.stringify({ ownerEmail: ownerEmail.trim() }),
      })
      setNotice(result.message || 'Farm provisioned and owner invited.')
      setSelected(null); await loadApplications()
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }

  if (!supabase) return <main className="admin-auth-shell"><div className="admin-auth-card"><h1>Admin configuration required</h1><p>Set VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY in the web environment, then restart Vite.</p><a href="/">Return to AquaCulture</a></div></main>
  if (!session) return <main className="admin-auth-shell"><form className="admin-auth-card" onSubmit={signIn}>
    <a href="/" className="admin-back"><i className="bi bi-arrow-left me-2" />AquaCulture</a>
    <div className="admin-lock"><i className="bi bi-shield-lock" /></div><h1>Platform administration</h1>
    <p className="text-secondary">Sign in with an administrator account provisioned by the platform operator.</p>
    {notice && <div className="alert alert-danger" role="alert">{notice}</div>}
    <label className="form-label" htmlFor="admin-email">Email address</label><input id="admin-email" className="form-control mb-3" type="email" autoComplete="username" required value={email} onChange={e=>setEmail(e.target.value)} />
    <label className="form-label" htmlFor="admin-password">Password</label><input id="admin-password" className="form-control mb-4" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)} />
    <button className="btn btn-success w-100 rounded-pill py-2" disabled={busy}>{busy?'Signing in…':'Sign in securely'}</button>
    <small className="d-block text-secondary mt-3">Public registration is disabled on this screen. Farm users cannot grant themselves administrator access.</small>
  </form></main>

  return <div className="admin-shell">
    <aside className="admin-sidebar"><a href="/" className="admin-brand"><span className="brand-mark"><i className="bi bi-water" /></span><span>AquaCulture<small>Platform console</small></span></a><div className="admin-side-label">WORKSPACE</div><div className="admin-side-active"><i className="bi bi-inbox" /> Applications</div><div className="admin-side-foot"><div className="admin-avatar">{(session.user.email || 'A').slice(0,1).toUpperCase()}</div><div className="text-truncate"><strong>{session.user.email}</strong><small>Platform administrator</small></div><button className="btn btn-sm btn-outline-light ms-auto" onClick={signOut} title="Sign out"><i className="bi bi-box-arrow-right" /></button></div></aside>
    <main className="admin-main"><header className="admin-topbar"><div><span className="eyebrow">ADMINISTRATION</span><h1>Farm applications</h1><p className="text-secondary mb-0">Review applications, record payments and approve farm workspaces.</p></div><button className="btn btn-outline-success" onClick={loadApplications} disabled={busy}><i className="bi bi-arrow-clockwise me-2" />Refresh</button></header>
      {notice && <div className="alert alert-info" role="status">{notice}<button className="btn-close float-end" onClick={()=>setNotice('')} aria-label="Dismiss" /></div>}
      <section className="admin-stat-row"><article><span>Current queue</span><strong>{applications.length}</strong><small>{filter.replaceAll('_',' ').toLowerCase()} applications</small></article><article><span>Selected status</span><strong>{filter === 'PENDING' ? 'New' : filter === 'PAYMENT_REVIEW' ? 'Review' : 'Queue'}</strong><small>Use the filter to change the queue</small></article></section>
      <div className="admin-content-grid"><section className="admin-list-card"><div className="admin-card-heading"><h2>Applications</h2><select className="form-select form-select-sm" value={filter} onChange={e=>{setFilter(e.target.value);setSelected(null)}} aria-label="Filter applications">{STATUSES.map(s=><option key={s} value={s}>{s.replaceAll('_',' ')}</option>)}</select></div>
        {busy && !applications.length ? <div className="admin-empty">Loading applications…</div> : applications.length ? <div className="table-responsive"><table className="table align-middle mb-0"><thead><tr><th>Farm / Applicant</th><th>Location</th><th>Submitted</th><th /></tr></thead><tbody>{applications.map(app=><tr key={app.id} className={selected?.id===app.id?'table-success':''}><td><strong>{app.farm_name}</strong><small className="d-block text-secondary">{app.applicant_name}</small></td><td>{app.location}</td><td>{new Date(app.created_at).toLocaleDateString()}</td><td><button className="btn btn-sm btn-outline-success" onClick={()=>openApplication(app)}>Review</button></td></tr>)}</tbody></table></div> : <div className="admin-empty"><i className="bi bi-inbox" /><strong>No applications in this queue</strong><span>New submissions will appear here.</span></div>}
      </section>
      <section className="admin-detail-card"><div className="admin-card-heading"><h2>Application details</h2>{selected&&<span className="badge text-bg-light">{selected.status.replaceAll('_',' ')}</span>}</div>
        {!selected ? <div className="admin-empty"><i className="bi bi-file-earmark-text" /><strong>Select an application</strong><span>Applicant details and review actions will appear here.</span></div> : <div className="admin-detail-body">
          <h3>{selected.farm_name}</h3><p className="text-secondary">{selected.farm_description || 'No description supplied.'}</p>
          <dl><dt>Applicant</dt><dd>{selected.applicant_name}</dd><dt>Email</dt><dd>{selected.email}</dd><dt>Phone</dt><dd>{selected.phone}</dd><dt>Location</dt><dd>{selected.location}</dd><dt>Received</dt><dd>{new Date(selected.created_at).toLocaleString()}</dd></dl>
          <hr /><h4>Payment records</h4>{payments.length ? payments.map(payment=><article className="admin-payment" key={payment.id}><div><strong>{payment.amount} {payment.currency}</strong><span>{payment.payment_method} · {payment.payment_reference}</span><small>Status: {payment.status}</small>{payment.evidence_url&&<a href={payment.evidence_url} target="_blank" rel="noreferrer">View evidence</a>}</div>{payment.status==='SUBMITTED'&&<div className="d-flex gap-2"><button className="btn btn-sm btn-success" disabled={busy} onClick={()=>reviewPayment(payment.id,'VERIFIED')}>Verify</button><button className="btn btn-sm btn-outline-danger" disabled={busy} onClick={()=>reviewPayment(payment.id,'REJECTED')}>Reject</button></div>}</article>) : <p className="text-secondary small">No payment records have been entered.</p>}
          {['AWAITING_PAYMENT','PAYMENT_REVIEW'].includes(selected.status)&&<form className="admin-payment-form" onSubmit={addPayment}><h5>Record received payment</h5><div className="row g-2"><div className="col-6"><label className="form-label">Amount</label><input className="form-control form-control-sm" type="number" min="0.01" step="0.01" required value={paymentForm.amount} onChange={e=>setPaymentForm({...paymentForm,amount:e.target.value})}/></div><div className="col-6"><label className="form-label">Currency</label><input className="form-control form-control-sm" maxLength="3" required value={paymentForm.currency} onChange={e=>setPaymentForm({...paymentForm,currency:e.target.value.toUpperCase()})}/></div><div className="col-6"><label className="form-label">Method</label><input className="form-control form-control-sm" required value={paymentForm.paymentMethod} onChange={e=>setPaymentForm({...paymentForm,paymentMethod:e.target.value})}/></div><div className="col-6"><label className="form-label">Reference</label><input className="form-control form-control-sm" required value={paymentForm.paymentReference} onChange={e=>setPaymentForm({...paymentForm,paymentReference:e.target.value})}/></div></div><button className="btn btn-sm btn-outline-success mt-3" disabled={busy}>Save payment record</button></form>}
          {selected.status==='PENDING'&&<div className="d-flex flex-wrap gap-2 mt-3"><button className="btn btn-success" disabled={busy} onClick={()=>changeStatus('AWAITING_PAYMENT')}>Move to payment instructions</button><button className="btn btn-outline-danger" disabled={busy} onClick={()=>changeStatus('REJECTED')}>Reject application</button></div>}
          {selected.status==='AWAITING_PAYMENT'&&<button className="btn btn-outline-danger mt-3" disabled={busy} onClick={()=>changeStatus('REJECTED')}>Reject application</button>}
          {selected.status==='PAYMENT_REVIEW'&&<div className="admin-approve-box mt-3"><h5>Approve and invite farm owner</h5><p className="small text-secondary">Approval requires at least one payment marked VERIFIED. This creates the tenant and owner membership.</p><label className="form-label" htmlFor="owner-email">Owner invitation email</label><input id="owner-email" className="form-control mb-2" type="email" required value={ownerEmail} onChange={e=>setOwnerEmail(e.target.value)}/><button className="btn btn-success w-100" disabled={busy||!payments.some(p=>p.status==='VERIFIED')} onClick={approve}>Approve farm & invite owner</button></div>}
        </div>}
      </section></div>
    </main>
  </div>
}

export default AdminPage
