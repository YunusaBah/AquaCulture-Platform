import { lazy, useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { apiClient } from '../lib/api.js'
import { useSupabaseSession } from '../lib/use-supabase-session.js'
import { useToast } from '../components/toast-context.js'
import MobileFarmNav from '../components/MobileFarmNav.jsx'
import AdminStaffAccess from './AdminStaffAccess.jsx'
import PondsModule from './PondsModule.jsx'
import WeightMonitoring from './WeightMonitoring.jsx'
import InventoryModule from './InventoryModule.jsx'
import FeedingModule from './FeedingModule.jsx'
import ProductionCostsModule from './ProductionCostsModule.jsx'
import AssetDepreciationModule from './AssetDepreciationModule.jsx'
import FarmEquipmentModule from './FarmEquipmentModule.jsx'
import HarvestModule from './HarvestModule.jsx'
import SalesModule from './SalesModule.jsx'
import FishTransfersModule from './FishTransfersModule.jsx'
import './FarmPage.css'

const FarmOperations=lazy(()=>import('./FarmOperations.jsx'))

const emptyProfile={name:'',location:'',contactEmail:'',contactPhone:''}

const farmNavigation = [
  { id: 'dashboard', label: 'Home / Overview', icon: 'bi-house-door', group: 'HOME' },
  { id: 'ponds', label: 'Ponds', icon: 'bi-water', group: 'FARM OPERATIONS', permission: 'reports.read' },
  { id: 'weight-monitoring', label: 'Weight Monitoring', icon: 'bi-speedometer2', group: 'FARM OPERATIONS', permission: 'reports.read' },
  { id: 'equipment', label: 'Pumps & Equipment', icon: 'bi-gear', group: 'FARM OPERATIONS', permission: 'equipment.read' },
  { id: 'inventory', label: 'Inventory', icon: 'bi-box-seam', group: 'FARM OPERATIONS', permission: 'feeding.read' },
  { id: 'transfers', label: 'Fish Transfers', icon: 'bi-arrow-left-right', group: 'FARM OPERATIONS', permission: 'stocking.read' },
  { id: 'feeding', label: 'Feeding', icon: 'bi-basket2', group: 'FARM OPERATIONS', permission: 'feeding.read' },
  { id: 'production-costs', label: 'Production Costs', icon: 'bi-cash-stack', group: 'FINANCE & BUSINESS', permission: 'financial_reports.read' },
  { id: 'mortality', label: 'Mortality', icon: 'bi-activity', group: 'FARM OPERATIONS', permission: 'mortality.read' },
  { id: 'water-quality', label: 'Water Quality', icon: 'bi-droplet-half', group: 'FARM OPERATIONS', permission: 'water_quality.read' },
  { id: 'finance', label: 'Cash & Finance', icon: 'bi-wallet2', group: 'FINANCE & BUSINESS', permission: 'cash_transactions.read' },
  { id: 'assets', label: 'Assets & Depreciation', icon: 'bi-building-gear', group: 'FINANCE & BUSINESS', permission: 'assets.read' },
  { id: 'sales', label: 'Sales', icon: 'bi-receipt', group: 'FINANCE & BUSINESS', permission: 'sales.read' },
  { id: 'harvest', label: 'Harvest', icon: 'bi-basket', group: 'FINANCE & BUSINESS', permission: 'harvest.read' },
  { id: 'budgets', label: 'Budgets', icon: 'bi-clipboard-data', group: 'FINANCE & BUSINESS', permission: 'financial_reports.read' },
  { id: 'reports', label: 'Reports', icon: 'bi-file-earmark-bar-graph', group: 'INSIGHTS & REPORTING', permission: 'reports.read' },
  { id: 'staff', label: 'Staff & Access', icon: 'bi-people', group: 'PEOPLE & ADMINISTRATION', ownerOnly: true },
  { id: 'website', label: 'Website Management', icon: 'bi-window', group: 'PEOPLE & ADMINISTRATION', ownerOnly: true },
]

function canSeeFarmModule(item, permissions, isOwner) {
  if (item.ownerOnly) return isOwner
  if (!item.permission) return true
  if (isOwner || permissions[item.permission] === true) return true
  if (item.id==='ponds'&&permissions['ponds.manage']===true) return true
  if (item.id==='inventory'&&permissions['inventory.write']===true) return true
  if (item.id==='production-costs'&&permissions['production_cost.write']===true) return true
  if (item.id==='assets'&&permissions['assets.write']===true) return true
  if (item.id==='equipment'&&permissions['equipment.write']===true) return true
  if (item.id==='sales'&&permissions['sales.write']===true) return true
  if (item.permission.endsWith('.read') && !['financial_reports.read','cash_transactions.read','sales.read','equipment.read'].includes(item.permission) && permissions['reports.read'] === true) return true
  if (item.permission === 'ponds.manage') return permissions['ponds.manage'] === true
  return ['stocking.read','feeding.read','mortality.read','harvest.read'].includes(item.permission) && permissions['financial_reports.read'] === true
}

function FarmWorkspace({session}){
 const {notify}=useToast()
 const [workspace,setWorkspace]=useState(null)
 const [ponds,setPonds]=useState([])
 const [assetOverview,setAssetOverview]=useState(null)
 const [profile,setProfile]=useState(emptyProfile)
 const [busy,setBusy]=useState(false)
 const [notice,setNotice]=useState('')
 const [error,setError]=useState('')
 const [email,setEmail]=useState('')
 const [password,setPassword]=useState('')
 const [showProfileForm,setShowProfileForm]=useState(false)
 const [activeModule,setActiveModule]=useState('dashboard')
 const [sidebarCollapsed,setSidebarCollapsed]=useState(false)
 const [darkMode,setDarkMode]=useState(()=>localStorage.getItem('aquaculture-farm-theme')==='dark')
 const formSubmitLock=useRef(false)

 const request=useCallback(async(path,options={})=>{
  return apiClient.request(`/api/v1/farm${path}`,options)
 },[])

 const userId=session?.user?.id
 const load=useCallback(async()=>{
  if(!userId)return
  setBusy(true);setError('')
  try{
   // Invitees have a valid identity token but are intentionally not authorized
   // for farm APIs until the server accepts their administrator-issued invite.
    try{const accepted=await request('/staff/invitations/accept',{method:'POST'});if(accepted?.success)await supabase.auth.refreshSession()}catch{/* Existing authorized accounts continue to workspace loading. */}
   let result
    try{result=await request('/workspace')}catch(workspaceError){
    if(workspaceError.code!=='FARM_MEMBERSHIP_REQUIRED')throw workspaceError
    await request('/staff/invitations/accept',{method:'POST'});result=await request('/workspace')
   }
   setWorkspace(result)
   setProfile({name:result.farm?.name||'',location:result.farm?.location||'',contactEmail:result.farm?.contact_email||'',contactPhone:result.farm?.contact_phone||''})
   if(result.farm){const pondResult=await request('/ponds');setPonds(pondResult.ponds||[])}else setPonds([])
  }catch(e){setError(e.code==='FARM_MEMBERSHIP_REQUIRED'?'Your account is signed in, but no active Aqua Gambia farm membership is available.':e.code==='ACCOUNT_UNAUTHORIZED'?'This account has not been authorized by the Aqua Gambia administrator.':e.message)}
  finally{setBusy(false)}
 },[request,userId])
 useEffect(()=>{
  const timer=window.setTimeout(()=>{void load()},0)
  return ()=>window.clearTimeout(timer)
 },[load])
 useEffect(()=>{if(!workspace?.farm)return;const permissions=workspace.membership?.permissions||{},canRead=workspace.membership?.role==='OWNER'||permissions['assets.read']===true||permissions['assets.write']===true||permissions['financial_reports.read']===true;if(!canRead)return;let active=true;request('/assets').then(result=>{if(active)setAssetOverview({summary:result.summary,recovery:result.recovery})}).catch(()=>{if(active)setAssetOverview(null)});return()=>{active=false}},[request,workspace])
 const adminRequest=useCallback((path,options={})=>apiClient.request(`/api/v1/admin${path}`,options),[])
 async function initializeWorkspace(){setBusy(true);setError('');try{await adminRequest('/workspace/initialize',{method:'POST',body:{}});await load()}catch(e){setError(e.message)}finally{setBusy(false)}}

 async function signIn(e){e.preventDefault();setBusy(true);setError('');try{const {error:authError}=await supabase.auth.signInWithPassword({email:email.trim(),password});if(authError)throw authError;setPassword('')}catch(e){setError(e.message||'Sign-in failed.')}finally{setBusy(false)}}
 async function saveProfile(e){e.preventDefault();if(formSubmitLock.current)return;formSubmitLock.current=true;setBusy(true);setError('');setNotice('');try{await request('/profile',{method:'PATCH',body:{...profile,contactEmail:profile.contactEmail.trim()||null,contactPhone:profile.contactPhone.trim()||null}});setNotice('Farm profile saved.');notify('Farm profile saved.','success');await load();return true}catch(e){setError(e.message);notify(e,'error');return false}finally{formSubmitLock.current=false;setBusy(false)}}
 async function signOut(){setWorkspace(null);setPonds([]);setProfile(emptyProfile);setError('');setNotice('');try{await supabase.auth.signOut({scope:'global'})}catch{setError('Sign-out could not be confirmed. Refresh this page before continuing.')}}
 const canManagePonds=workspace?.membership.role==='OWNER'||workspace?.membership.permissions?.['ponds.manage']===true
 useEffect(()=>{document.documentElement.dataset.farmTheme=darkMode?'dark':'light';localStorage.setItem('aquaculture-farm-theme',darkMode?'dark':'light')},[darkMode])

 if(!supabase)return <main className="farm-auth-shell"><div className="farm-auth-card"><h1>Farm portal configuration required</h1><p>Set the VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY values in apps/web/.env.</p><a href="/">Back to Aqua Gambia</a></div></main>
 if(!session)return <main className="farm-auth-shell"><form className="farm-auth-card" onSubmit={signIn}><a href="/" className="farm-back"><i className="bi bi-arrow-left me-2"/>Aqua Gambia</a><div className="farm-auth-logo"><img src="/aquaculture-logo.webp" alt="Aqua Gambia fish farming logo"/></div><h1>Farm workspace</h1><p className="text-secondary">Sign in with the administrator account or an account created for you by the Aqua Gambia administrator.</p>{error&&<div className="alert alert-danger">{error}</div>}<label className="form-label" htmlFor="farm-email">Email address</label><input id="farm-email" className="form-control mb-3" type="email" autoComplete="username" required value={email} onChange={e=>setEmail(e.target.value)}/><label className="form-label" htmlFor="farm-password">Password</label><input id="farm-password" className="form-control mb-4" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)}/><button className="btn btn-success w-100 rounded-pill py-2" disabled={busy}>{busy?'Signing in...':'Sign in to your farm'}</button><p className="small text-secondary mt-3 mb-0">Use the email address that received your administrator-issued account invitation. Contact the administrator if you need help accessing your account.</p></form></main>

 const visibleModules=workspace?.farm?farmNavigation.filter(item=>canSeeFarmModule(item,workspace.membership.permissions||{},workspace.membership.role==='OWNER')):[]
 const selectModule=id=>{setActiveModule(id);window.scrollTo({top:0,behavior:'smooth'})}
 const renderNavItem=item=><button key={item.id} type="button" className={`farm-nav-link ${activeModule===item.id?'active':''}`} onClick={()=>selectModule(item.id)} title={sidebarCollapsed?item.label:undefined} aria-label={item.label} aria-current={activeModule===item.id?'page':undefined}><i className={`bi ${item.icon}`} aria-hidden="true"/><span>{item.label}</span></button>
 return <div className={`farm-shell ${sidebarCollapsed?'sidebar-collapsed':''}`}>
 <aside className="farm-sidebar" aria-label="Farm workspace navigation">
  <div className="farm-sidebar-identity"><div className="farm-user-icon">{(session.user.email||'F')[0].toUpperCase()}</div><div className="farm-user-copy"><strong>{workspace?.membership.role==='OWNER'?'Administrator':workspace?.membership.role||'Farm member'}</strong><small>{session.user.email}</small></div></div>
  <div className="farm-sidebar-scroll">
   <nav className="farm-flat-navigation" aria-label="Farm modules">{[...new Set(visibleModules.map(item=>item.group))].map(group=><section className="farm-nav-group" key={group}><h2 className="farm-side-caption">{group}</h2>{visibleModules.filter(item=>item.group===group).map(renderNavItem)}</section>)}</nav>
  </div>

 </aside>
 <main className="farm-main">
  <header className="farm-topbar">
   <button type="button" className="farm-sidebar-toggle" onClick={()=>setSidebarCollapsed(value=>!value)} aria-label={sidebarCollapsed?'Expand sidebar':'Collapse sidebar'} aria-expanded={!sidebarCollapsed} title={sidebarCollapsed?'Expand sidebar':'Collapse sidebar'}><i className={`bi ${sidebarCollapsed?'bi-layout-sidebar-inset':'bi-layout-sidebar'}`}/></button>
 <div className="farm-mobile-brand" aria-label="Current farm"><img src="/aquaculture-logo.webp" alt=""/><span className="farm-topbar-brand-copy"><strong>{workspace?.farm?.name||'Aqua Gambia'}</strong><small>{session.user.user_metadata?.full_name||session.user.email}</small></span></div>
   <div className="farm-topbar-spacer"/>
   <button type="button" className="farm-topbar-action" onClick={()=>setDarkMode(value=>!value)} aria-label={darkMode?'Switch to light theme':'Switch to dark theme'} title="Toggle theme"><i className={`bi ${darkMode?'bi-sun':'bi-moon'}`}/></button>
   <details className="farm-profile-wrap"><summary className="farm-topbar-action" aria-label="Account menu" title="Account menu"><i className="bi bi-person-circle"/></summary><div className="farm-profile-menu"><strong>{session.user.user_metadata?.full_name||session.user.email}</strong><small>{session.user.email}</small><span>{workspace?.membership.role==='OWNER'?'Administrator':'Staff'}</span>{workspace?.membership.role==='OWNER'&&<button type="button" onClick={()=>selectModule('staff')}><i className="bi bi-people"/>Staff &amp; Access</button>}<button type="button" onClick={signOut}><i className="bi bi-box-arrow-right"/>Sign out</button></div></details>
  </header>  {error&&<div className="alert alert-danger" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
  {busy&&!workspace?<div className="farm-loading">Loading your secure farm workspace...</div>:workspace&&<>
   {!workspace.farm&&<section className="farm-card"><span className="eyebrow">AQUA GAMBIA</span><h1>Farm workspace</h1><p>Your administrator account is verified. Initialize the single farm workspace to continue.</p>{workspace.membership.role==='OWNER'&&<button type="button" className="btn btn-success" onClick={()=>void initializeWorkspace()} disabled={busy}>{busy?'Initializing…':'Initialize Aqua Gambia workspace'}</button>}</section>}
   {workspace.farm&&activeModule==='overview'&&<><section className="farm-welcome" id="overview"><div><span className="eyebrow">FARM OVERVIEW</span><h2>Good records grow better farms.</h2><p>Manage your ponds, production, water quality, staff and farm performance from one workspace.</p></div><div className="farm-welcome-icon"><i className="bi bi-graph-up-arrow"/></div></section><section className="farm-metrics"><article><span>Registered ponds</span><strong>{ponds.length}</strong><small>Across your farm</small></article><article><span>Farm access</span><strong>{workspace.membership.role}</strong><small>Your current role</small></article><article><span>Workspace</span><strong>{workspace.farm.status==='ACTIVE'?'Active':'Restricted'}</strong><small>Farm status</small></article></section>{assetOverview?.summary&&<section className="farm-metrics asset-overview-metrics"><article><span>Total assets</span><strong>{assetOverview.summary.totalAssets}</strong></article><article><span>Current book value</span><strong>D {Number(assetOverview.summary.currentBookValue||0).toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})}</strong></article><article><span>Accumulated depreciation</span><strong>D {Number(assetOverview.summary.accumulatedDepreciation||0).toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})}</strong></article><article><span>Monthly depreciation</span><strong>D {Number(assetOverview.summary.monthlyDepreciation||0).toLocaleString(undefined,{minimumFractionDigits:2,maximumFractionDigits:2})}</strong></article>{assetOverview.recovery?.configured&&<article><span>Startup recovery progress</span><strong>{Number(assetOverview.recovery.percentage??(Number(assetOverview.recovery.target)>0?Math.min(100,Number(assetOverview.recovery.recovered||0)*100/Number(assetOverview.recovery.target)):0)).toFixed(2)}%</strong><small>{assetOverview.recovery.status==='FULLY_RECOVERED'?'Fully recovered':`D ${Number(assetOverview.recovery.remaining??Math.max(0,Number(assetOverview.recovery.target)-Number(assetOverview.recovery.recovered))).toLocaleString()} remaining`}</small></article>}</section>}<section className="farm-card farm-overview-shortcuts"><div className="farm-card-title"><div><span className="eyebrow">QUICK ACCESS</span><h2>Farm modules</h2><p className="text-secondary">Open the tools you need without leaving this workspace.</p></div></div><div className="farm-shortcut-grid">{visibleModules.filter(item=>!['overview','farm-settings'].includes(item.id)).map(item=><button type="button" key={item.id} className="farm-shortcut" onClick={()=>selectModule(item.id)}><span><i className={`bi ${item.icon}`}/></span><strong>{item.label}</strong><i className="bi bi-arrow-up-right"/></button>)}</div></section></>}
   {activeModule==='ponds'&&<PondsModule call={request} canManage={canManagePonds} canStock={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['stocking.write']===true} canViewGrowth={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['reports.read']===true}/>}
   {activeModule==='weight-monitoring'&&<WeightMonitoring call={request} ponds={ponds} canRecord={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['stocking.write']===true}/>}
   {activeModule==='inventory'&&<InventoryModule call={request} canManage={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['inventory.write']===true}/>}
   {activeModule==='feeding'&&<FeedingModule call={request} canRecord={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['feeding.write']===true}/>}
   {activeModule==='production-costs'&&<ProductionCostsModule call={request} ponds={ponds} canManage={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['production_cost.write']===true}/>}
   {activeModule==='assets'&&<AssetDepreciationModule request={request} canManage={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['assets.write']===true}/>}
   {activeModule==='equipment'&&<FarmEquipmentModule request={request} ponds={ponds} canRead={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['equipment.read']===true} canWrite={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['equipment.write']===true} canReadAssets={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['assets.read']===true} canWriteCash={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['cash_transactions.write']===true}/>}
   {activeModule==='harvest'&&<HarvestModule request={request} ponds={ponds} canRead={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['harvest.read']===true} canWrite={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['harvest.write']===true}/>}
   {activeModule==='sales'&&<SalesModule request={request} canRead={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['sales.read']===true} canWrite={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['sales.write']===true} canManageCustomers={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['customers.manage']===true} canWriteCash={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['cash_transactions.write']===true}/>}
   {activeModule==='transfers'&&<FishTransfersModule request={request} ponds={ponds} canRead={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['stocking.read']===true} canWrite={workspace.membership.role==='OWNER'||workspace.membership.permissions?.['stocking.write']===true}/>}
   {activeModule==='farm-settings'&&workspace.membership.role==='OWNER'&&<section className="farm-card farm-setup"><div className="farm-card-title"><div><span className="eyebrow">FARM SETTINGS</span><h2>Farm profile</h2><p className="text-secondary">Keep your farm identity and contact details up to date.</p></div><button type="button" className="btn btn-success rounded-pill" onClick={()=>setShowProfileForm(true)}><i className="bi bi-pencil-square me-2"/>Edit profile</button></div><div className="table-responsive"><table className="table align-middle farm-data-table"><tbody><tr><th>Farm name</th><td>{profile.name||'—'}</td></tr><tr><th>Location</th><td>{profile.location||'—'}</td></tr><tr><th>Contact email</th><td>{profile.contactEmail||'—'}</td></tr><tr><th>Contact phone</th><td>{profile.contactPhone||'—'}</td></tr></tbody></table></div>{showProfileForm&&<div className="farm-modal-backdrop" role="presentation" onMouseDown={event=>{if(event.target===event.currentTarget)setShowProfileForm(false)}}><section className="farm-modal-panel" role="dialog" aria-modal="true" aria-labelledby="farm-profile-modal-title"><div className="farm-modal-heading"><h3 id="farm-profile-modal-title">Edit farm profile</h3><button type="button" className="btn-close" aria-label="Close profile form" onClick={()=>setShowProfileForm(false)}/></div><form onSubmit={saveProfile}><div className="row g-3"><div className="col-md-6"><label className="form-label">Farm name</label><input className="form-control" required minLength="2" maxLength="120" value={profile.name} onChange={e=>setProfile({...profile,name:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Location</label><input className="form-control" required minLength="2" maxLength="160" value={profile.location} onChange={e=>setProfile({...profile,location:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact email</label><input className="form-control" type="email" value={profile.contactEmail} onChange={e=>setProfile({...profile,contactEmail:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact phone</label><input className="form-control" value={profile.contactPhone} onChange={e=>setProfile({...profile,contactPhone:e.target.value})}/></div></div><button className="btn btn-success rounded-pill px-4 mt-3" disabled={busy}>Save farm profile</button></form></section></div>}</section>}
   {activeModule==='dashboard'&&workspace.farm&&<FarmOperations ponds={ponds} permissions={workspace.membership.permissions} isOwner={workspace.membership.role==='OWNER'} cacheKey={workspace.farm.id} activeModule={activeModule} onModuleChange={selectModule}/>}
   {activeModule==='staff'&&workspace.membership.role==='OWNER'&&<AdminStaffAccess request={adminRequest}/>}
   {['budgets','website'].includes(activeModule)&&<section className="farm-card farm-module-placeholder"><span className="eyebrow">AQUA GAMBIA</span><h2>{visibleModules.find(item=>item.id===activeModule)?.label}</h2><p>This workspace section is ready for its dedicated module.</p></section>}
   {!['overview','ponds','weight-monitoring','dashboard','sales','harvest','equipment','transfers','website','inventory','feeding','production-costs','assets'].includes(activeModule)&&<FarmOperations ponds={ponds} permissions={workspace.membership.permissions} isOwner={workspace.membership.role==='OWNER'} activeModule={activeModule} onModuleChange={selectModule}/>}
  </>}
 </main>
 <MobileFarmNav key={userId} modules={visibleModules} active={activeModule} onSelect={selectModule} onSignOut={signOut}/>
</div>
}
function FarmPage(){
 const {session,loading}=useSupabaseSession(supabase)
 if(!supabase)return <main className="farm-auth-shell"><div className="farm-auth-card"><h1>Farm portal configuration required</h1><p>Set the VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY values in apps/web/.env.</p><a href="/">Back to Aqua Gambia</a></div></main>
 if(loading)return <main className="farm-auth-shell"><div className="farm-auth-card" role="status">Restoring your secure session...</div></main>
 return <FarmWorkspace key={session?.user?.id||'signed-out'} session={session}/>
}
export default FarmPage
