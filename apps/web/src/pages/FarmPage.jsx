import { lazy, useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../lib/supabase'
import { apiClient } from '../lib/api.js'
import { useSupabaseSession } from '../lib/use-supabase-session.js'
import { useToast } from '../components/toast-context.js'
import './FarmPage.css'

const FarmOperations=lazy(()=>import('./FarmOperations.jsx'))
const FarmMarketplace=lazy(()=>import('./FarmMarketplace.jsx'))

const emptyProfile={name:'',location:'',contactEmail:'',contactPhone:''}
const emptyPond={name:'',pondType:'',areaM2:'',capacity:'',waterSource:'',notes:''}

const farmNavigation = [
  { id: 'dashboard', label: 'Dashboard', icon: 'bi-grid-1x2', group: 'WORKSPACE', permission: 'reports.read' },
  { id: 'overview', label: 'Operations overview', icon: 'bi-speedometer2', group: 'WORKSPACE' },
  { id: 'ponds', label: 'Ponds', icon: 'bi-water', group: 'FARM SETUP' },
  { id: 'farm-settings', label: 'Farm settings', icon: 'bi-sliders', group: 'FARM SETUP', ownerOnly: true },
  { id: 'species', label: 'Fish species', icon: 'bi-droplet-fill', group: 'PRODUCTION', permission: 'species.read' },
  { id: 'stocking', label: 'Stocking', icon: 'bi-box-arrow-in-down', group: 'PRODUCTION', permission: 'stocking.read' },
  { id: 'transfers', label: 'Transfer fish', icon: 'bi-arrow-left-right', group: 'PRODUCTION', permission: 'stocking.read' },
  { id: 'feeding', label: 'Feeding & inventory', icon: 'bi-basket2', group: 'PRODUCTION', permission: 'feeding.read' },
  { id: 'water-quality', label: 'Water quality', icon: 'bi-droplet-half', group: 'WATER MANAGEMENT', permission: 'water_quality.read' },
  { id: 'water-management', label: 'Water changes', icon: 'bi-arrow-repeat', group: 'WATER MANAGEMENT', permission: 'water_quality.read' },
  { id: 'mortality', label: 'Mortality', icon: 'bi-activity', group: 'PRODUCTION', permission: 'mortality.read' },
  { id: 'harvest', label: 'Harvest', icon: 'bi-basket', group: 'PRODUCTION', permission: 'harvest.read' },
  { id: 'population', label: 'Population', icon: 'bi-bar-chart-line', group: 'PRODUCTION', permission: 'population.read' },
  { id: 'finance', label: 'Financial overview', icon: 'bi-graph-up-arrow', group: 'FINANCE', permission: 'financial_reports.read' },
  { id: 'costing', label: 'Production costing', icon: 'bi-cash-coin', group: 'FINANCE', permission: 'financial_reports.read' },
  { id: 'reports', label: 'Reports', icon: 'bi-file-earmark-bar-graph', group: 'INSIGHTS', permission: 'reports.read' },
  { id: 'staff', label: 'Staff & access', icon: 'bi-people', group: 'FARM SETUP', ownerOnly: true },
  { id: 'marketplace', label: 'Marketplace Management', icon: 'bi-shop', group: 'WORKSPACE', permission: 'marketplace.manage' },
]
function canSeeFarmModule(item, permissions, isOwner) {
  if (item.ownerOnly) return isOwner
  if (!item.permission) return true
  if (isOwner || permissions[item.permission] === true) return true
  if (item.permission.endsWith('.read') && permissions['reports.read'] === true) return true
  return ['stocking.read','feeding.read','mortality.read','harvest.read','population.read'].includes(item.permission) && permissions['financial_reports.read'] === true
}

function FarmWorkspace({session}){
 const {notify}=useToast()
 const [workspace,setWorkspace]=useState(null)
 const [ponds,setPonds]=useState([])
 const [profile,setProfile]=useState(emptyProfile)
 const [pond,setPond]=useState(emptyPond)
 const [editing,setEditing]=useState(null)
 const [busy,setBusy]=useState(false)
 const [notice,setNotice]=useState('')
 const [error,setError]=useState('')
 const [email,setEmail]=useState('')
 const [password,setPassword]=useState('')
 const [passwordSetupBusy,setPasswordSetupBusy]=useState(false)
 const [passwordSetupNotice,setPasswordSetupNotice]=useState('')
 const [showPondForm,setShowPondForm]=useState(false)
 const [showProfileForm,setShowProfileForm]=useState(false)
 const [activeModule,setActiveModule]=useState('overview')
 const [sidebarCollapsed,setSidebarCollapsed]=useState(false)
 const [mobileMoreOpen,setMobileMoreOpen]=useState(false)
 const [darkMode,setDarkMode]=useState(()=>localStorage.getItem('aquaculture-farm-theme')==='dark')
 const [notifications,setNotifications]=useState([]),[unreadCount,setUnreadCount]=useState(0),[notificationsOpen,setNotificationsOpen]=useState(false)
 const notificationWrapRef=useRef(null)

 const request=useCallback(async(path,options={})=>{
  return apiClient.request(`/api/v1/farm${path}`,options)
 },[])

 const userId=session?.user?.id
 const load=useCallback(async()=>{
  if(!userId)return
  setBusy(true);setError('')
  try{
   let result
    try{result=await request('/workspace')}catch(workspaceError){
    if(workspaceError.code!=='FARM_MEMBERSHIP_REQUIRED')throw workspaceError
    await request('/staff/invitations/accept',{method:'POST'});result=await request('/workspace')
   }
   setWorkspace(result)
   setProfile({name:result.farm.name||'',location:result.farm.location||'',contactEmail:result.farm.contact_email||'',contactPhone:result.farm.contact_phone||''})
   const pondResult=await request('/ponds')
   setPonds(pondResult.ponds||[])
  }catch(e){setError(e.code==='FARM_MEMBERSHIP_REQUIRED'?'Your account is signed in, but it is not yet connected to an active farm. Ask the platform administrator or farm owner to complete your invitation.':e.message)}
  finally{setBusy(false)}
 },[request,userId])
 useEffect(()=>{
  const timer=window.setTimeout(()=>{void load()},0)
  return ()=>window.clearTimeout(timer)
 },[load])
 const loadNotifications=useCallback(async(announce=false)=>{try{const data=await apiClient.get('/api/v1/marketplace/notifications');setNotifications(data.notifications||[]);setUnreadCount(Number(data.unreadCount||0))}catch{if(announce)notify('Notifications could not be refreshed.','warning')}},[notify])
 useEffect(()=>{if(!workspace)return undefined;const initial=window.setTimeout(()=>void loadNotifications(),0);const timer=window.setInterval(()=>void loadNotifications(),30000);return()=>{window.clearTimeout(initial);window.clearInterval(timer)}},[workspace,loadNotifications])
 useEffect(()=>{if(!notificationsOpen)return undefined;const close=event=>{if(!notificationWrapRef.current?.contains(event.target))setNotificationsOpen(false)};const escape=event=>{if(event.key==='Escape')setNotificationsOpen(false)};document.addEventListener('pointerdown',close);document.addEventListener('keydown',escape);return()=>{document.removeEventListener('pointerdown',close);document.removeEventListener('keydown',escape)}},[notificationsOpen])
 async function markNotificationRead(item){try{await apiClient.request(`/api/v1/marketplace/notifications/${item.id}/read`,{method:'PATCH',body:{}});setNotifications(rows=>rows.map(row=>row.id===item.id&&!row.read_at?{...row,read_at:new Date().toISOString()}:row));setUnreadCount(value=>Math.max(0,value-(item.read_at?0:1)))}catch(e){notify(e,'error')}finally{setNotificationsOpen(false);const kind=String(item.event_type||'').toLowerCase();const target=kind.includes('harvest')?'harvest':kind.includes('feed')?'feeding':kind.includes('stock')?'stocking':kind.includes('water')?'water-quality':'marketplace';setActiveModule(target);setMobileMoreOpen(false);window.scrollTo({top:0,behavior:'auto'})}}
 async function markAllNotificationsRead(){try{await apiClient.post('/api/v1/marketplace/notifications/read-all',{});const now=new Date().toISOString();setNotifications(rows=>rows.map(row=>({...row,read_at:row.read_at||now})));setUnreadCount(0)}catch(e){notify(e,'error')}}

 async function signIn(e){e.preventDefault();setBusy(true);setError('');try{const {error:authError}=await supabase.auth.signInWithPassword({email:email.trim(),password});if(authError)throw authError;setPassword('')}catch(e){setError(e.message||'Sign-in failed.')}finally{setBusy(false)}}
 async function sendPasswordSetup(){setPasswordSetupNotice('');setError('');if(!email.trim()){setError('Enter the email address used for your farm invitation first.');return}setPasswordSetupBusy(true);try{const {error:resetError}=await supabase.auth.resetPasswordForEmail(email.trim(),{redirectTo:`${window.location.origin}/auth/callback`});if(resetError)throw resetError;setPasswordSetupNotice('If this email belongs to an invited account, a secure password setup link has been sent. Check your inbox and spam folder.')}catch(e){setError(e.message||'Could not send a password setup email.')}finally{setPasswordSetupBusy(false)}}
 async function saveProfile(e){e.preventDefault();setBusy(true);setError('');setNotice('');try{await request('/profile',{method:'PATCH',body:{...profile,contactEmail:profile.contactEmail.trim()||null,contactPhone:profile.contactPhone.trim()||null}});setNotice('Farm profile saved.');notify('Farm profile saved.','success');await load();return true}catch(e){setError(e.message);notify(e,'error');return false}finally{setBusy(false)}}
 async function savePond(e){e.preventDefault();setBusy(true);setError('');setNotice('');const body={...pond,areaM2:pond.areaM2===''?null:Number(pond.areaM2),capacity:pond.capacity===''?null:Number(pond.capacity)};try{if(editing)await request(`/ponds/${editing}`,{method:'PATCH',body:JSON.stringify(body)});else await request('/ponds',{method:'POST',body:JSON.stringify(body)});setPond(emptyPond);setEditing(null);setShowPondForm(false);setNotice(editing?'Pond updated.':'Pond added.');notify(editing?'Pond updated.':'Pond added.','success');await load()}catch(e){setError(e.message);notify(e,'error')}finally{setBusy(false)}}
 function editPond(p){setEditing(p.id);setPond({name:p.name,pondType:p.pondType||'',areaM2:p.areaM2??'',capacity:p.capacity??'',waterSource:p.waterSource||'',notes:p.notes||''});setShowPondForm(true)}
 async function signOut(){setWorkspace(null);setPonds([]);setProfile(emptyProfile);setError('');setNotice('');try{await supabase.auth.signOut({scope:'local'})}catch{setError('Sign-out could not be confirmed. Refresh this page before continuing.')}}
 const canManagePonds=workspace?.membership.role==='OWNER'||workspace?.membership.permissions?.['ponds.manage']===true
 useEffect(()=>{document.documentElement.dataset.farmTheme=darkMode?'dark':'light';localStorage.setItem('aquaculture-farm-theme',darkMode?'dark':'light')},[darkMode])

 if(!supabase)return <main className="farm-auth-shell"><div className="farm-auth-card"><h1>Farm portal configuration required</h1><p>Set the VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY values in apps/web/.env.</p><a href="/">Back to AquaCulture</a></div></main>
 if(!session)return <main className="farm-auth-shell"><form className="farm-auth-card" onSubmit={signIn}><a href="/" className="farm-back"><i className="bi bi-arrow-left me-2"/>AquaCulture</a><div className="farm-auth-logo"><img src="/aquaculture-logo.webp" alt="AquaCulture — Sustainable Seafood & Water Farming"/></div><h1>Farm workspace</h1><p className="text-secondary">Sign in using the account invitation sent to your email by the platform team or farm owner.</p>{error&&<div className="alert alert-danger">{error}</div>}<label className="form-label" htmlFor="farm-email">Email address</label><input id="farm-email" className="form-control mb-3" type="email" autoComplete="username" required value={email} onChange={e=>setEmail(e.target.value)}/><label className="form-label" htmlFor="farm-password">Password</label><input id="farm-password" className="form-control mb-4" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)}/><button className="btn btn-success w-100 rounded-pill py-2" disabled={busy}>{busy?'Signing in…':'Sign in to your farm'}</button><button type="button" className="btn btn-link w-100 mt-2 text-success text-decoration-none" onClick={()=>void sendPasswordSetup()} disabled={passwordSetupBusy}>{passwordSetupBusy?'Sending secure link…':'Create or reset my password'}</button>{passwordSetupNotice&&<div className="alert alert-success mt-2 mb-0 small" role="status">{passwordSetupNotice}</div>}<p className="small text-secondary mt-3 mb-0">Use the email address that received your farm invitation. The secure link lets you create your first password or reset an existing one.</p></form></main>

 const visibleModules=workspace?farmNavigation.filter(item=>canSeeFarmModule(item,workspace.membership.permissions||{},workspace.membership.role==='OWNER')):[]
 const mobilePrimary=['dashboard','feeding','stocking','reports'].map(id=>visibleModules.find(item=>item.id===id)).filter(Boolean)
 const mobileMore=visibleModules.filter(item=>!mobilePrimary.some(primary=>primary.id===item.id))
 const activeModuleItem=visibleModules.find(item=>item.id===activeModule)
 const activeModuleLabel=activeModuleItem?.label||'Operations overview'
 const selectModule=id=>{setActiveModule(id);setMobileMoreOpen(false);window.scrollTo({top:0,behavior:'smooth'})}
 const renderNavItem=item=><button key={item.id} type="button" className={`farm-nav-link ${activeModule===item.id?'active':''}`} onClick={()=>selectModule(item.id)} title={sidebarCollapsed?item.label:undefined} aria-current={activeModule===item.id?'page':undefined}><i className={`bi ${item.icon}`} aria-hidden="true"/><span>{item.label}</span></button>
 return <div className={`farm-shell ${sidebarCollapsed?'sidebar-collapsed':''}`}>
 <aside className="farm-sidebar" aria-label="Farm workspace navigation">
  <a href="/" className="farm-brand" aria-label="AquaCulture home"><img className="farm-brand-logo" src="/aquaculture-logo.webp" alt="AquaCulture"/></a>
  <div className="farm-sidebar-scroll">
   {['WORKSPACE','FARM SETUP','PRODUCTION','WATER MANAGEMENT','FINANCE','INSIGHTS'].map(group=>{const items=visibleModules.filter(item=>item.group===group);return items.length>0?<div className="farm-nav-group" key={group}><div className="farm-side-caption">{group}</div>{items.map(renderNavItem)}</div>:null})}
  </div>
  <div className="farm-side-bottom"><div className="farm-user-icon">{(session.user.email||'F')[0].toUpperCase()}</div><div className="farm-user-copy"><strong>{session.user.email}</strong><small>{workspace?.membership.role||'Farm member'}</small></div><button className="farm-signout" onClick={signOut} title="Sign out" aria-label="Sign out"><i className="bi bi-box-arrow-right"/></button></div>
 </aside>
 <main className="farm-main">
  <header className="farm-topbar"><div className="farm-mobile-brand" aria-label="Current farm"><img src="/aquaculture-logo.webp" alt="AquaCulture"/><span>{workspace?.farm.name||"Your farm"}</span></div><div className="farm-topbar-spacer"/><button type="button" className="farm-topbar-action" onClick={()=>setDarkMode(value=>!value)} aria-label={darkMode?'Switch to light theme':'Switch to dark theme'} title="Toggle theme"><i className={`bi ${darkMode?'bi-sun':'bi-moon'}`}/></button><div className="farm-notification-wrap" ref={notificationWrapRef}><button type="button" className="farm-topbar-action farm-notification-button" aria-label={`Notifications, ${unreadCount} unread`} aria-expanded={notificationsOpen} onClick={()=>{setNotificationsOpen(value=>!value);void loadNotifications(true)}}><i className="bi bi-bell"/>{unreadCount>0&&<span className="farm-unread-badge">{unreadCount>99?'99+':unreadCount}</span>}</button>{notificationsOpen&&<section className="farm-notification-menu" aria-label="Notifications"><header><strong>Notifications</strong><button type="button" className="btn btn-sm btn-link" disabled={!unreadCount} onClick={()=>void markAllNotificationsRead()}>Mark all read</button></header>{notifications.length?notifications.map(item=><button type="button" key={item.id} className={`farm-notification-item ${item.read_at?'read':'unread'}`} onClick={()=>void markNotificationRead(item)}><strong>{item.title}</strong><span>{item.body}</span><small>{new Date(item.created_at).toLocaleString()}</small></button>):<p className="farm-notification-empty">No notifications yet.</p>}</section>}</div><button className="farm-topbar-signout" onClick={signOut} aria-label="Sign out" title="Sign out"><i className="bi bi-box-arrow-right"/></button></header>{notifications.length?notifications.map(item=><button type="button" key={item.id} className={`farm-notification-item ${item.read_at?'read':'unread'}`} onClick={()=>void markNotificationRead(item)}><strong>{item.title}</strong><span>{item.body}</span><small>{new Date(item.created_at).toLocaleString()}</small></button>):<p className="farm-notification-empty">No notifications yet.</p>}</section>}</div><span className="farm-topbar-role"><i className="bi bi-shield-check"/> {workspace?.membership.role||'Farm member'}</span><button className="farm-topbar-signout" onClick={signOut} aria-label="Sign out" title="Sign out"><i className="bi bi-box-arrow-right"/></button></header>
{workspace?.farm.status && workspace.farm.status !== 'ACTIVE' && <span className={`farm-status farm-status-${workspace.farm.status.toLowerCase()}`}>{workspace.farm.status === 'SUSPENDED' ? 'Suspended' : workspace.farm.status.replaceAll('_',' ').toLowerCase()}</span>}</div>
  {error&&<div className="alert alert-danger" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
  {busy&&!workspace?<div className="farm-loading">Loading your secure farm workspace…</div>:workspace&&<>
   {activeModule==='overview'&&<><section className="farm-welcome" id="overview"><div><span className="eyebrow">FARM OVERVIEW</span><h2>Good records grow better farms.</h2><p>Manage your ponds, production, water quality, staff and farm performance from one workspace.</p></div><div className="farm-welcome-icon"><i className="bi bi-graph-up-arrow"/></div></section><section className="farm-metrics"><article><span>Registered ponds</span><strong>{ponds.length}</strong><small>Across your farm</small></article><article><span>Farm access</span><strong>{workspace.membership.role}</strong><small>Your current role</small></article><article><span>Workspace</span><strong>{workspace.farm.status==='ACTIVE'?'Active':'Restricted'}</strong><small>Tenant status</small></article></section><section className="farm-card farm-overview-shortcuts"><div className="farm-card-title"><div><span className="eyebrow">QUICK ACCESS</span><h2>Farm modules</h2><p className="text-secondary">Open the tools you need without leaving this workspace.</p></div></div><div className="farm-shortcut-grid">{visibleModules.filter(item=>!['overview','farm-settings'].includes(item.id)).map(item=><button type="button" key={item.id} className="farm-shortcut" onClick={()=>selectModule(item.id)}><span><i className={`bi ${item.icon}`}/></span><strong>{item.label}</strong><i className="bi bi-arrow-up-right"/></button>)}</div></section></>}
   {activeModule==='ponds'&&<section className="farm-card" id="ponds"><div className="farm-card-title"><div><span className="eyebrow">FARM SETUP</span><h2>Pond management</h2><p className="text-secondary">Create and maintain the ponds belonging to this farm.</p></div>{canManagePonds&&<button className="btn btn-success rounded-pill" onClick={()=>{setEditing(null);setPond(emptyPond);setShowPondForm(v=>!v)}}><i className="bi bi-plus-lg me-2"/>Add pond</button>}</div>
    {showPondForm&&canManagePonds&&<div className="farm-modal-backdrop" role="presentation" onMouseDown={event=>{if(event.target===event.currentTarget)setShowPondForm(false)}}><section className="farm-modal-panel" role="dialog" aria-modal="true" aria-labelledby="pond-modal-title"><div className="farm-modal-heading"><h3 id="pond-modal-title">{editing?'Edit pond':'New pond'}</h3><button type="button" className="btn-close" aria-label="Close pond form" onClick={()=>{setShowPondForm(false);setEditing(null)}}/></div><form className="farm-pond-form" onSubmit={savePond}><div className="row g-3"><div className="col-md-6"><label className="form-label">Pond name / number</label><input className="form-control" required maxLength="100" value={pond.name} onChange={e=>setPond({...pond,name:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Pond type</label><select className="form-select" value={pond.pondType} onChange={e=>setPond({...pond,pondType:e.target.value})}><option value="">Select type</option><option>Earthen</option><option>Concrete</option><option>Plastic tank</option><option>Fibreglass tank</option><option>Raceway</option><option>Other</option></select></div><div className="col-md-4"><label className="form-label">Area (m²)</label><input className="form-control" type="number" min="0.01" step="0.01" value={pond.areaM2} onChange={e=>setPond({...pond,areaM2:e.target.value})}/></div><div className="col-md-4"><label className="form-label">Capacity (fish)</label><input className="form-control" type="number" min="1" step="1" value={pond.capacity} onChange={e=>setPond({...pond,capacity:e.target.value})}/></div><div className="col-md-4"><label className="form-label">Water source</label><input className="form-control" maxLength="100" value={pond.waterSource} onChange={e=>setPond({...pond,waterSource:e.target.value})}/></div><div className="col-12"><label className="form-label">Notes</label><textarea className="form-control" rows="2" maxLength="2000" value={pond.notes} onChange={e=>setPond({...pond,notes:e.target.value})}/></div></div><div className="d-flex gap-2 mt-3"><button className="btn btn-success" disabled={busy}>{editing?'Save changes':'Create pond'}</button><button type="button" className="btn btn-outline-secondary" onClick={()=>{setShowPondForm(false);setEditing(null)}}>Cancel</button></div></form></section></div>}
    {ponds.length?<div className="table-responsive"><table className="table align-middle farm-data-table"><thead><tr><th>Pond</th><th>Type</th><th>Water source</th><th>Area (m²)</th><th>Capacity (fish)</th><th>Status</th>{canManagePonds&&<th>Actions</th>}</tr></thead><tbody>{ponds.map(p=><tr key={p.id}><td><strong>{p.name}</strong><small className="d-block text-secondary">{p.notes||'—'}</small></td><td>{p.pondType||'—'}</td><td>{p.waterSource||'—'}</td><td>{p.areaM2??'—'}</td><td>{p.capacity??'—'}</td><td><span className="badge text-bg-success">{p.status}</span></td>{canManagePonds&&<td><button className="btn btn-sm btn-outline-success" onClick={()=>editPond(p)}><i className="bi bi-pencil me-1"/>Edit</button></td>}</tr>)}</tbody></table></div>:<div className="farm-empty"><i className="bi bi-water"/><strong>No ponds recorded yet</strong><span>Add your first pond to begin organising farm production records.</span></div>}
   </section>}
   {activeModule==='farm-settings'&&workspace.membership.role==='OWNER'&&<section className="farm-card farm-setup"><div className="farm-card-title"><div><span className="eyebrow">FARM SETTINGS</span><h2>Farm profile</h2><p className="text-secondary">Keep your farm identity and contact details up to date.</p></div><button type="button" className="btn btn-success rounded-pill" onClick={()=>setShowProfileForm(true)}><i className="bi bi-pencil-square me-2"/>Edit profile</button></div><div className="table-responsive"><table className="table align-middle farm-data-table"><tbody><tr><th>Farm name</th><td>{profile.name||'—'}</td></tr><tr><th>Location</th><td>{profile.location||'—'}</td></tr><tr><th>Contact email</th><td>{profile.contactEmail||'—'}</td></tr><tr><th>Contact phone</th><td>{profile.contactPhone||'—'}</td></tr></tbody></table></div>{showProfileForm&&<div className="farm-modal-backdrop" role="presentation" onMouseDown={event=>{if(event.target===event.currentTarget)setShowProfileForm(false)}}><section className="farm-modal-panel" role="dialog" aria-modal="true" aria-labelledby="farm-profile-modal-title"><div className="farm-modal-heading"><h3 id="farm-profile-modal-title">Edit farm profile</h3><button type="button" className="btn-close" aria-label="Close profile form" onClick={()=>setShowProfileForm(false)}/></div><form onSubmit={async event=>{if(await saveProfile(event))setShowProfileForm(false)}}><div className="row g-3"><div className="col-md-6"><label className="form-label">Farm name</label><input className="form-control" required minLength="2" maxLength="120" value={profile.name} onChange={e=>setProfile({...profile,name:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Location</label><input className="form-control" required minLength="2" maxLength="160" value={profile.location} onChange={e=>setProfile({...profile,location:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact email</label><input className="form-control" type="email" value={profile.contactEmail} onChange={e=>setProfile({...profile,contactEmail:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact phone</label><input className="form-control" value={profile.contactPhone} onChange={e=>setProfile({...profile,contactPhone:e.target.value})}/></div></div><button className="btn btn-success rounded-pill px-4 mt-3" disabled={busy}>Save farm profile</button></form></section></div>}</section>}
   {activeModule==='dashboard'&&<FarmOperations ponds={ponds} permissions={workspace.membership.permissions} isOwner={workspace.membership.role==='OWNER'} activeModule={activeModule} onModuleChange={selectModule}/>}
   {activeModule==='marketplace'&&<FarmMarketplace/>}
   {!['overview','ponds','farm-settings','dashboard','marketplace'].includes(activeModule)&&<FarmOperations ponds={ponds} permissions={workspace.membership.permissions} isOwner={workspace.membership.role==='OWNER'} activeModule={activeModule} onModuleChange={selectModule}/>}
  </>}
 </main>
 <nav className="farm-mobile-nav" aria-label="Mobile farm navigation">
  {mobilePrimary.map(item=><button type="button" key={item.id} className={`farm-mobile-nav-item ${activeModule===item.id?'active':''}`} onClick={()=>selectModule(item.id)}><i className={`bi ${item.icon}`}/><span>{item.id==='dashboard'?'Home':item.id==='stocking'?'Production':item.label}</span></button>)}
  <div className="farm-mobile-more-wrap"><button type="button" className={`farm-mobile-nav-item ${mobileMoreOpen?'active':''}`} onClick={()=>setMobileMoreOpen(value=>!value)} aria-expanded={mobileMoreOpen}><i className="bi bi-three-dots"/><span>More</span></button>{mobileMoreOpen&&<div className="farm-mobile-more-menu">{mobileMore.map(item=><button type="button" key={item.id} className={activeModule===item.id?'active':''} onClick={()=>selectModule(item.id)}><i className={`bi ${item.icon}`}/>{item.label}</button>)}<button type="button" onClick={signOut}><i className="bi bi-box-arrow-right"/>Sign out</button></div>}</div>
 </nav>
</div>
}
function FarmPage(){
 const {session,loading}=useSupabaseSession(supabase)
 if(!supabase)return <main className="farm-auth-shell"><div className="farm-auth-card"><h1>Farm portal configuration required</h1><p>Set the VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY values in apps/web/.env.</p><a href="/">Back to AquaCulture</a></div></main>
 if(loading)return <main className="farm-auth-shell"><div className="farm-auth-card" role="status">Restoring your secure session…</div></main>
 return <FarmWorkspace key={session?.user?.id||'signed-out'} session={session}/>
}
export default FarmPage
