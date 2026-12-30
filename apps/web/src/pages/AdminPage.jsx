import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import { apiClient } from '../lib/api.js'
import { useSupabaseSession } from '../lib/use-supabase-session.js'
import './AdminPage.css'
import MarketplaceAdmin from './MarketplaceAdmin.jsx'
import AdminStaffAccess from './AdminStaffAccess.jsx'

const STATUSES = ['PENDING', 'AWAITING_PAYMENT', 'PAYMENT_REVIEW', 'APPROVED', 'REJECTED']

function FarmAdministration({ request, busy, setBusy, setNotice, reloadKey }) {
  const [farms, setFarms] = useState([])
  const [selectedFarm, setSelectedFarm] = useState(null)
  const [audit, setAudit] = useState([])
  const [reason, setReason] = useState('')
  const load = useCallback(async () => {
    setBusy(true)
    try { const result = await request('/farms'); setFarms(result.farms || []) }
    catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }, [request, setBusy, setNotice])
  useEffect(() => { const timer = window.setTimeout(() => { void load() }, 0); return () => window.clearTimeout(timer) }, [load, reloadKey])

  async function selectFarm(farm) {
    setSelectedFarm(farm); setReason(''); setAudit([])
    try { const result = await request(`/farms/${farm.id}/audit`); setAudit(result.audit || []) }
    catch (error) { setNotice(error.message) }
  }
  async function changeStatus() {
    if (!selectedFarm || reason.trim().length < 3) return
    const status = selectedFarm.status === 'ACTIVE' ? 'SUSPENDED' : 'ACTIVE'
    if (!window.confirm(`${status === 'SUSPENDED' ? 'Suspend' : 'Reactivate'} ${selectedFarm.name}? The reason is recorded.`)) return
    setBusy(true)
    try {
      const result = await request(`/farms/${selectedFarm.id}/status`, { method: 'PATCH', body: { status, reason: reason.trim() } })
      setSelectedFarm(result.farm); setReason(''); await load()
      const events = await request(`/farms/${selectedFarm.id}/audit`); setAudit(events.audit || [])
      setNotice(`Farm ${status.toLowerCase()} successfully.`)
    } catch (error) { setNotice(error.message) }
    finally { setBusy(false) }
  }

  return <div className="admin-content-grid"><section className="admin-list-card"><div className="admin-card-heading"><h2>Provisioned farms</h2><span className="badge text-bg-light">{farms.length}</span></div>{farms.length ? <div className="table-responsive"><table className="table align-middle mb-0"><thead><tr><th>Farm</th><th>Location</th><th>Status</th><th /></tr></thead><tbody>{farms.map(farm => <tr key={farm.id} className={selectedFarm?.id === farm.id ? 'table-success' : ''}><td><strong>{farm.name}</strong><small className="d-block text-secondary">{farm.slug}</small></td><td>{farm.location}</td><td><span className={`badge ${farm.status === 'ACTIVE' ? 'text-bg-success' : farm.status === 'SUSPENDED' ? 'text-bg-warning' : 'text-bg-secondary'}`}>{farm.status}</span></td><td><button className="btn btn-sm btn-outline-success" onClick={() => void selectFarm(farm)}>Review</button></td></tr>)}</tbody></table></div> : <div className="admin-empty">{busy ? 'Loading farmsâ€¦' : 'No provisioned farms found.'}</div>}</section><section className="admin-detail-card"><div className="admin-card-heading"><h2>Farm details and audit</h2>{selectedFarm && <span className="badge text-bg-light">{selectedFarm.status}</span>}</div>{!selectedFarm ? <div className="admin-empty"><strong>Select a farm</strong><span>Farm status and audit history appear here.</span></div> : <div className="admin-detail-body"><h3>{selectedFarm.name}</h3><div className="table-responsive"><table className="table table-sm admin-detail-table"><tbody><tr><th scope="row">Farm ID</th><td><code>{selectedFarm.id}</code></td></tr><tr><th scope="row">Slug</th><td>{selectedFarm.slug}</td></tr><tr><th scope="row">Location</th><td>{selectedFarm.location}</td></tr><tr><th scope="row">Created</th><td>{new Date(selectedFarm.created_at).toLocaleString()}</td></tr></tbody></table></div>{selectedFarm.status !== 'CLOSED' && <div className="admin-approve-box"><label className="form-label" htmlFor="farm-status-reason">Administrative reason</label><textarea className="form-control mb-2" id="farm-status-reason" minLength="3" maxLength="500" required value={reason} onChange={event => setReason(event.target.value)} /><button className={`btn ${selectedFarm.status === 'ACTIVE' ? 'btn-outline-danger' : 'btn-success'}`} disabled={busy || reason.trim().length < 3} onClick={() => void changeStatus()}>{selectedFarm.status === 'ACTIVE' ? 'Suspend farm' : 'Reactivate farm'}</button></div>}<h4 className="mt-4">Recent audit history</h4>{audit.length ? <div className="table-responsive"><table className="table table-sm"><thead><tr><th>Action</th><th>Time</th><th>Reason / details</th></tr></thead><tbody>{audit.map(row => <tr key={row.id}><td>{row.action.replaceAll('_', ' ')}</td><td>{new Date(row.created_at).toLocaleString()}</td><td>{row.metadata?.reason || row.metadata?.to || 'â€”'}</td></tr>)}</tbody></table></div> : <p className="text-secondary">No farm audit entries.</p>}</div>}</section></div>
}

function AdminWorkspace({ session, authMessage = '' }) {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [notice, setNotice] = useState(authMessage)
  const [busy, setBusy] = useState(false)
  const [filter, setFilter] = useState('PENDING')
  const [applications, setApplications] = useState([])
  const [selected, setSelected] = useState(null)
  const [payments, setPayments] = useState([])
  const [ownerEmail, setOwnerEmail] = useState('')
  const [paymentForm, setPaymentForm] = useState({ amount: '', currency: 'GMD', paymentMethod: '', paymentReference: '' })
  const [view, setView] = useState('applications')
  const [farmReload, setFarmReload] = useState(0)
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false)
  const [showPassword, setShowPassword] = useState(false)

  const request = useCallback(async (path, options = {}) => {
    return apiClient.request(`/api/v1/admin${path}`, options)
  }, [])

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

  async function signOut() {
    setBusy(true)
    try { await supabase.auth.signOut({ scope: 'global' }) }
    catch { setNotice('Sign-out could not be confirmed. Refresh this page before continuing.') }
    finally { setBusy(false) }
  }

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

  if (!supabase) return <main className="admin-auth-shell"><div className="admin-auth-card"><h1>Admin configuration required</h1><p>Set VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY in the web environment, then restart Vite.</p><a href="/">Return to AquaGambia</a></div></main>
  if (!session) return <main className="admin-auth-shell"><form className="admin-auth-card" onSubmit={signIn}>
    <a href="/" className="admin-back"><i className="bi bi-arrow-left me-2" />AquaGambia</a>
    <div className="admin-auth-logo"><img src="/aquaculture-logo.webp" alt="AquaGambia"/></div><h1>Platform administration</h1>
    <p className="text-secondary">Sign in with an administrator account provisioned by the platform operator.</p>
    {notice && <div className="alert alert-danger" role="alert">{notice}</div>}
    <label className="form-label" htmlFor="admin-email">Email address</label><input id="admin-email" className="form-control mb-3" type="email" autoComplete="username" required value={email} onChange={e=>setEmail(e.target.value)} />
    <label className="form-label" htmlFor="admin-password">Password</label><div className="input-group mb-4"><input id="admin-password" className="form-control" type={showPassword?'text':'password'} autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)} /><button className="btn btn-outline-secondary" type="button" onClick={()=>setShowPassword(value=>!value)} aria-label={showPassword?'Hide password':'Show password'}>{showPassword?'Hide':'Show'}</button></div>
    <button className="btn btn-success w-100 rounded-pill py-2" disabled={busy}>{busy?'Signing inâ€¦':'Sign in securely'}</button>
    <small className="d-block text-secondary mt-3">Public registration is disabled on this screen. Farm users cannot grant themselves administrator access.</small>
  </form></main>

  return <div className={`admin-shell ${sidebarCollapsed ? "sidebar-collapsed" : ""}`}>
    <aside className="admin-sidebar" aria-label="Administration navigation"><a href="/" className="admin-brand" aria-label="AquaGambia home"><img className="admin-brand-logo" src="/aquaculture-logo.webp" alt="AquaGambia"/><span className="admin-brand-copy"><small>Platform console</small></span></a><div className="admin-side-label">WORKSPACE</div><nav className="admin-sidebar-nav"><button type="button" className={`admin-nav-link ${view === 'applications' ? 'active' : ''}`} onClick={() => setView('applications')} title={sidebarCollapsed?'Applications':undefined}><i className="bi bi-inbox" /><span>Applications</span></button><button type="button" className={`admin-nav-link ${view === 'farms' ? 'active' : ''}`} onClick={() => setView('farms')} title={sidebarCollapsed?'Farms':undefined}><i className="bi bi-building" /><span>Farms</span></button><button type="button" className={`admin-nav-link ${view === 'marketplace' ? 'active' : ''}`} onClick={() => setView('marketplace')} title={sidebarCollapsed?'Marketplace':undefined}><i className="bi bi-shop" /><span>Marketplace</span></button><button type="button" className={`admin-nav-link ${view === 'staff' ? 'active' : ''}`} onClick={() => setView('staff')} title={sidebarCollapsed?'Staff & Access':undefined}><i className="bi bi-people" /><span>Staff &amp; Access</span></button></nav><div className="admin-side-foot"><div className="admin-avatar">{(session.user.email || 'A').slice(0,1).toUpperCase()}</div><div className="admin-user-copy"><strong>{session.user.email}</strong><small>Platform administrator</small></div><button className="admin-signout" onClick={signOut} title="Sign out" aria-label="Sign out"><i className="bi bi-box-arrow-right" /></button></div></aside>
    <main className="admin-main"><header className="admin-topbar"><button className="admin-sidebar-toggle" type="button" onClick={() => setSidebarCollapsed(value => !value)} aria-label={sidebarCollapsed ? "Expand sidebar" : "Collapse sidebar"} title={sidebarCollapsed ? "Expand sidebar" : "Collapse sidebar"}><i className={`bi ${sidebarCollapsed ? "bi-layout-sidebar-inset" : "bi-layout-sidebar"}`} /></button><div><span className="eyebrow">ADMINISTRATION</span><h1>{view === 'applications' ? 'Farm applications' : view === 'farms'?'Provisioned farms':view==='staff'?'Staff & Access':'Marketplace'}</h1><p className="text-secondary mb-0">{view === 'applications' ? 'Review applications, record payments and approve farm workspaces.' : view==='farms'?'Review tenant status and audited farm lifecycle changes.':view==='staff'?'Manage staff accounts, permissions and access status.':'Review listings, reports and marketplace activity.'}</p></div><button className="btn btn-outline-success" onClick={view === 'applications' ? loadApplications : view==='farms'?()=>setFarmReload(value=>value+1):()=>window.dispatchEvent(new Event('marketplace-admin-refresh'))} disabled={busy}><i className="bi bi-arrow-clockwise me-2" />Refresh</button></header>
      {notice && <div className="alert alert-info" role="status">{notice}<button className="btn-close float-end" onClick={()=>setNotice('')} aria-label="Dismiss" /></div>}
      {view === 'staff' ? <AdminStaffAccess request={request}/> : view === 'marketplace' ? <MarketplaceAdmin/> : view === 'farms' ? <FarmAdministration request={request} busy={busy} setBusy={setBusy} setNotice={setNotice} reloadKey={farmReload} /> : <>
      <section className="admin-stat-row"><article><span>Current queue</span><strong>{applications.length}</strong><small>{filter.replaceAll('_',' ').toLowerCase()} applications</small></article><article><span>Selected status</span><strong>{filter === 'PENDING' ? 'New' : filter === 'PAYMENT_REVIEW' ? 'Review' : 'Queue'}</strong><small>Use the filter to change the queue</small></article></section>
      <div className="admin-content-grid"><section className="admin-list-card"><div className="admin-card-heading"><h2>Applications</h2><select className="form-select form-select-sm" value={filter} onChange={e=>{setFilter(e.target.value);setSelected(null)}} aria-label="Filter applications">{STATUSES.map(s=><option key={s} value={s}>{s.replaceAll('_',' ')}</option>)}</select></div>
        {busy && !applications.length ? <div className="admin-empty">Loading applicationsâ€¦</div> : applications.length ? <div className="table-responsive"><table className="table align-middle mb-0"><thead><tr><th>Farm / Applicant</th><th>Location</th><th>Submitted</th><th /></tr></thead><tbody>{applications.map(app=><tr key={app.id} className={selected?.id===app.id?'table-success':''}><td><strong>{app.farm_name}</strong><small className="d-block text-secondary">{app.applicant_name}</small></td><td>{app.location}</td><td>{new Date(app.created_at).toLocaleDateString()}</td><td><button className="btn btn-sm btn-outline-success" onClick={()=>openApplication(app)}>Review</button></td></tr>)}</tbody></table></div> : <div className="admin-empty"><i className="bi bi-inbox" /><strong>No applications in this queue</strong><span>New submissions will appear here.</span></div>}
      </section>
      <section className="admin-detail-card"><div className="admin-card-heading"><h2>Application details</h2>{selected&&<span className="badge text-bg-light">{selected.status.replaceAll('_',' ')}</span>}</div>
        {!selected ? <div className="admin-empty"><i className="bi bi-file-earmark-text" /><strong>Select an application</strong><span>Applicant details and review actions will appear here.</span></div> : <div className="admin-detail-body">
          <h3>{selected.farm_name}</h3><p className="text-secondary">{selected.farm_description || 'No description supplied.'}</p>
          <div className="table-responsive"><table className="table table-sm admin-detail-table"><tbody><tr><th scope="row">Applicant</th><td>{selected.applicant_name}</td></tr><tr><th scope="row">Email</th><td>{selected.email}</td></tr><tr><th scope="row">Phone</th><td>{selected.phone}</td></tr><tr><th scope="row">Location</th><td>{selected.location}</td></tr><tr><th scope="row">Received</th><td>{new Date(selected.created_at).toLocaleString()}</td></tr></tbody></table></div>
          <hr /><h4>Payment records</h4>{payments.length ? <div className="table-responsive"><table className="table table-sm align-middle admin-detail-table"><thead><tr><th>Amount</th><th>Method / reference</th><th>Status</th><th>Evidence</th><th>Review</th></tr></thead><tbody>{payments.map(payment=><tr key={payment.id}><td className="fw-semibold">{payment.amount} {payment.currency}</td><td>{payment.payment_method}<small className="d-block text-secondary">{payment.payment_reference}</small></td><td><span className={`badge ${payment.status==='VERIFIED'?'text-bg-success':payment.status==='REJECTED'?'text-bg-danger':'text-bg-warning'}`}>{payment.status}</span></td><td>{payment.evidence_url?<a href={payment.evidence_url} target="_blank" rel="noreferrer">View evidence</a>:'â€”'}</td><td>{payment.status==='SUBMITTED'&&<div className="d-flex gap-1"><button className="btn btn-sm btn-success" disabled={busy} onClick={()=>reviewPayment(payment.id,'VERIFIED')}>Verify</button><button className="btn btn-sm btn-outline-danger" disabled={busy} onClick={()=>reviewPayment(payment.id,'REJECTED')}>Reject</button></div>}</td></tr>)}</tbody></table></div> : <p className="text-secondary small">No payment records have been entered.</p>}
          {['AWAITING_PAYMENT','PAYMENT_REVIEW'].includes(selected.status)&&<form className="admin-payment-form" onSubmit={addPayment}><h5>Record received payment</h5><div className="row g-2"><div className="col-6"><label className="form-label">Amount</label><input className="form-control form-control-sm" type="number" min="0.01" step="0.01" required value={paymentForm.amount} onChange={e=>setPaymentForm({...paymentForm,amount:e.target.value})}/></div><div className="col-6"><label className="form-label">Currency</label><input className="form-control form-control-sm" maxLength="3" required value={paymentForm.currency} onChange={e=>setPaymentForm({...paymentForm,currency:e.target.value.toUpperCase()})}/></div><div className="col-6"><label className="form-label">Method</label><input className="form-control form-control-sm" required value={paymentForm.paymentMethod} onChange={e=>setPaymentForm({...paymentForm,paymentMethod:e.target.value})}/></div><div className="col-6"><label className="form-label">Reference</label><input className="form-control form-control-sm" required value={paymentForm.paymentReference} onChange={e=>setPaymentForm({...paymentForm,paymentReference:e.target.value})}/></div></div><button className="btn btn-sm btn-outline-success mt-3" disabled={busy}>Save payment record</button></form>}
          {selected.status==='PENDING'&&<div className="d-flex flex-wrap gap-2 mt-3"><button className="btn btn-success" disabled={busy} onClick={()=>changeStatus('AWAITING_PAYMENT')}>Move to payment instructions</button><button className="btn btn-outline-danger" disabled={busy} onClick={()=>changeStatus('REJECTED')}>Reject application</button></div>}
          {selected.status==='AWAITING_PAYMENT'&&<button className="btn btn-outline-danger mt-3" disabled={busy} onClick={()=>changeStatus('REJECTED')}>Reject application</button>}
          {selected.status==='PAYMENT_REVIEW'&&<div className="admin-approve-box mt-3"><h5>Approve and invite farm owner</h5><p className="small text-secondary">Approval requires at least one payment marked VERIFIED. This creates the tenant and owner membership.</p><label className="form-label" htmlFor="owner-email">Owner invitation email</label><input id="owner-email" className="form-control mb-2" type="email" required value={ownerEmail} onChange={e=>setOwnerEmail(e.target.value)}/><button className="btn btn-success w-100" disabled={busy||!payments.some(p=>p.status==='VERIFIED')} onClick={approve}>Approve farm & invite owner</button></div>}
        </div>}
      </section></div></>}
    </main>
    <nav className="admin-mobile-nav" aria-label="Mobile administration navigation"><button type="button" className={view === "applications" ? "active" : ""} onClick={() => setView("applications")}><i className="bi bi-inbox" /><span>Applications</span></button><button type="button" className={view === "farms" ? "active" : ""} onClick={() => setView("farms")}><i className="bi bi-building" /><span>Farms</span></button><button type="button" className={view === "marketplace" ? "active" : ""} onClick={() => setView("marketplace")}><i className="bi bi-shop" /><span>Market</span></button><button type="button" onClick={signOut}><i className="bi bi-box-arrow-right" /><span>Sign out</span></button></nav>
  </div>
}

function AdminSessionGate({session}) {
  const [result,setResult]=useState({state:'checking',message:''})
  useEffect(() => {
    let active = true
    apiClient.get('/api/v1/admin/session').then(() => {
      if(active)setResult({state:'allowed',message:''})
    }).catch(() => {
      if(active)setResult({state:'denied',message:'This account is not authorized for administrator access.'})
    })
    return () => { active = false }
  }, [session])
  if(result.state==='checking')return <main className="admin-auth-shell"><div className="admin-auth-card" role="status">Verifying administrator access…</div></main>
  if(result.state==='denied')return <main className="admin-auth-shell"><section className="admin-auth-card"><h1>Administrator access denied</h1><p role="alert">{result.message}</p><button className="btn btn-outline-success w-100" type="button" onClick={async()=>{await supabase.auth.signOut({scope:'global'});window.location.reload()}}>Sign out</button></section></main>
  return <AdminWorkspace key={session.user.id} session={session}/>
}

function AdminPage() {
  const { session, loading } = useSupabaseSession(supabase)
  if (!supabase) return <main className="admin-auth-shell"><div className="admin-auth-card"><h1>Admin configuration required</h1><p>Set VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY in the web environment, then restart Vite.</p><a href="/">Return to AquaGambia</a></div></main>
  if (loading) return <main className="admin-auth-shell"><div className="admin-auth-card" role="status">Restoring your secure sessionâ€¦</div></main>
  return session?<AdminSessionGate key={session.user.id} session={session}/>:<AdminWorkspace key="signed-out" session={null}/>
}

export default AdminPage
