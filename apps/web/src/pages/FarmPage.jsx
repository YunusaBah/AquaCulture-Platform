import { lazy, useCallback, useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'
import './FarmPage.css'

const FarmOperations=lazy(()=>import('./FarmOperations.jsx'))

const API=import.meta.env.VITE_API_BASE_URL||'http://localhost:5000'
const emptyProfile={name:'',location:'',contactEmail:'',contactPhone:''}
const emptyPond={name:'',pondType:'',areaM2:'',capacity:'',waterSource:'',notes:''}

function FarmPage(){
 const [session,setSession]=useState(null)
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
 const [showPondForm,setShowPondForm]=useState(false)

 useEffect(()=>{
  if(!supabase)return undefined
  supabase.auth.getSession().then(({data})=>setSession(data.session))
  const {data}=supabase.auth.onAuthStateChange((_event,next)=>{setSession(next);setWorkspace(null);setPonds([]);setError('');setNotice('')})
  return ()=>data.subscription.unsubscribe()
 },[])

 const request=useCallback(async(path,options={})=>{
  if(!session?.access_token)throw new Error('Your session has expired. Sign in again.')
  const response=await fetch(`${API}/api/v1/farm${path}`,{...options,headers:{'Content-Type':'application/json',Authorization:`Bearer ${session.access_token}`,...options.headers}})
  const result=await response.json().catch(()=>({}))
  if(!response.ok){const e=new Error(result.message||'Request failed.');e.code=result.code;throw e}
  return result
 },[session])

 const load=useCallback(async()=>{
  if(!session)return
  setBusy(true);setError('')
  try{
   let result
   try{result=await request('/workspace')}catch(workspaceError){
    if(workspaceError.code!=='FARM_MEMBERSHIP_REQUIRED')throw workspaceError
    try{await request('/staff/invitations/accept',{method:'POST'});result=await request('/workspace')}catch{throw workspaceError}
   }
   setWorkspace(result)
   setProfile({name:result.farm.name||'',location:result.farm.location||'',contactEmail:result.farm.contact_email||'',contactPhone:result.farm.contact_phone||''})
   const pondResult=await request('/ponds')
   setPonds(pondResult.ponds||[])
  }catch(e){setError(e.code==='FARM_MEMBERSHIP_REQUIRED'?'Your account is signed in, but it is not yet connected to an active farm. Ask the platform administrator or farm owner to complete your invitation.':e.message)}
  finally{setBusy(false)}
 },[request,session])
 useEffect(()=>{
  const timer=window.setTimeout(()=>{void load()},0)
  return ()=>window.clearTimeout(timer)
 },[load])

 async function signIn(e){e.preventDefault();setBusy(true);setError('');try{const {error:authError}=await supabase.auth.signInWithPassword({email:email.trim(),password});if(authError)throw authError;setPassword('')}catch(e){setError(e.message||'Sign-in failed.')}finally{setBusy(false)}}
 async function saveProfile(e){e.preventDefault();setBusy(true);setError('');setNotice('');try{await request('/profile',{method:'PATCH',body:JSON.stringify({...profile,contactEmail:profile.contactEmail.trim()||null,contactPhone:profile.contactPhone.trim()||null})});setNotice('Farm profile saved.');await load()}catch(e){setError(e.message)}finally{setBusy(false)}}
 async function savePond(e){e.preventDefault();setBusy(true);setError('');setNotice('');const body={...pond,areaM2:pond.areaM2===''?null:Number(pond.areaM2),capacity:pond.capacity===''?null:Number(pond.capacity)};try{if(editing)await request(`/ponds/${editing}`,{method:'PATCH',body:JSON.stringify(body)});else await request('/ponds',{method:'POST',body:JSON.stringify(body)});setPond(emptyPond);setEditing(null);setShowPondForm(false);setNotice(editing?'Pond updated.':'Pond added.');await load()}catch(e){setError(e.message)}finally{setBusy(false)}}
 function editPond(p){setEditing(p.id);setPond({name:p.name,pondType:p.pondType||'',areaM2:p.areaM2??'',capacity:p.capacity??'',waterSource:p.waterSource||'',notes:p.notes||''});setShowPondForm(true)}
 async function signOut(){await supabase.auth.signOut();setSession(null);setWorkspace(null)}
 const canManagePonds=workspace?.membership.role==='OWNER'||workspace?.membership.permissions?.['ponds.manage']===true

 if(!supabase)return <main className="farm-auth-shell"><div className="farm-auth-card"><h1>Farm portal configuration required</h1><p>Set the VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY values in apps/web/.env.</p><a href="/">Back to AquaCulture</a></div></main>
 if(!session)return <main className="farm-auth-shell"><form className="farm-auth-card" onSubmit={signIn}><a href="/" className="farm-back"><i className="bi bi-arrow-left me-2"/>AquaCulture</a><div className="farm-auth-icon"><i className="bi bi-water"/></div><h1>Farm workspace</h1><p className="text-secondary">Sign in using the account invitation sent to your email by the platform team or farm owner.</p>{error&&<div className="alert alert-danger">{error}</div>}<label className="form-label" htmlFor="farm-email">Email address</label><input id="farm-email" className="form-control mb-3" type="email" autoComplete="username" required value={email} onChange={e=>setEmail(e.target.value)}/><label className="form-label" htmlFor="farm-password">Password</label><input id="farm-password" className="form-control mb-4" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)}/><button className="btn btn-success w-100 rounded-pill py-2" disabled={busy}>{busy?'Signing in…':'Sign in to your farm'}</button></form></main>

 return <div className="farm-shell"><aside className="farm-sidebar"><a href="/" className="farm-brand"><span className="brand-mark"><i className="bi bi-water"/></span><span>AquaCulture<small>Farm workspace</small></span></a><div className="farm-side-caption">YOUR FARM</div><a className="farm-side-link active" href="#overview"><i className="bi bi-grid"/>Overview</a><a className="farm-side-link" href="#ponds"><i className="bi bi-water"/>Ponds</a><div className="farm-side-bottom"><div className="farm-user-icon">{(session.user.email||'F')[0].toUpperCase()}</div><div className="text-truncate"><strong>{session.user.email}</strong><small>{workspace?.membership.role||'Farm member'}</small></div><button className="btn btn-sm btn-outline-light ms-auto" onClick={signOut} title="Sign out"><i className="bi bi-box-arrow-right"/></button></div></aside>
 <main className="farm-main"><header className="farm-header"><div><span className="eyebrow">FARM MANAGEMENT</span><h1>{workspace?.farm.name||'Your farm'}</h1><p className="text-secondary mb-0">{workspace?.farm.location||'Set up your farm workspace'}</p></div><span className="farm-status"><i className="bi bi-circle-fill me-2"/> {workspace?.farm.status||'Loading'}</span></header>
 {error&&<div className="alert alert-danger" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
 {busy&&!workspace?<div className="farm-loading">Loading your secure farm workspace…</div>:workspace&&<>
 <section className="farm-welcome" id="overview"><div><span className="eyebrow">WELCOME TO YOUR FARM</span><h2>Good records grow better farms.</h2><p>Manage your farm details and get your pond records started. More operational tools will be added in upcoming releases.</p></div><div className="farm-welcome-icon"><i className="bi bi-graph-up-arrow"/></div></section>
 <section className="farm-metrics"><article><span>Registered ponds</span><strong>{ponds.length}</strong><small>Across your farm</small></article><article><span>Farm access</span><strong>{workspace.membership.role}</strong><small>Your current role</small></article><article><span>Workspace</span><strong>{workspace.farm.status==='ACTIVE'?'Active':'Restricted'}</strong><small>Tenant status</small></article></section>
 {workspace.membership.role==='OWNER'&&<section className="farm-card farm-setup"><div className="farm-card-title"><div><span className="eyebrow">FARM SETTINGS</span><h2>Farm profile</h2><p className="text-secondary">Keep your farm identity and contact details up to date.</p></div><span className="setup-step">OWNER SETTINGS</span></div><form onSubmit={saveProfile}><div className="row g-3"><div className="col-md-6"><label className="form-label">Farm name</label><input className="form-control" required minLength="2" maxLength="120" value={profile.name} onChange={e=>setProfile({...profile,name:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Location</label><input className="form-control" required minLength="2" maxLength="160" value={profile.location} onChange={e=>setProfile({...profile,location:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact email</label><input className="form-control" type="email" value={profile.contactEmail} onChange={e=>setProfile({...profile,contactEmail:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Contact phone</label><input className="form-control" value={profile.contactPhone} onChange={e=>setProfile({...profile,contactPhone:e.target.value})}/></div></div><button className="btn btn-success rounded-pill px-4 mt-3" disabled={busy}>Save farm profile</button></form></section>}
 <section className="farm-card" id="ponds"><div className="farm-card-title"><div><span className="eyebrow">PRODUCTION FOUNDATION</span><h2>Pond management</h2><p className="text-secondary">Create and maintain the ponds belonging to this farm.</p></div>{canManagePonds&&<button className="btn btn-success rounded-pill" onClick={()=>{setEditing(null);setPond(emptyPond);setShowPondForm(v=>!v)}}><i className="bi bi-plus-lg me-2"/>Add pond</button>}</div>
 {showPondForm&&canManagePonds&&<form className="farm-pond-form" onSubmit={savePond}><h3>{editing?'Edit pond':'New pond'}</h3><div className="row g-3"><div className="col-md-6"><label className="form-label">Pond name / number</label><input className="form-control" required maxLength="100" value={pond.name} onChange={e=>setPond({...pond,name:e.target.value})}/></div><div className="col-md-6"><label className="form-label">Pond type</label><select className="form-select" value={pond.pondType} onChange={e=>setPond({...pond,pondType:e.target.value})}><option value="">Select type</option><option>Earthen</option><option>Concrete</option><option>Plastic tank</option><option>Fibreglass tank</option><option>Raceway</option><option>Other</option></select></div><div className="col-md-4"><label className="form-label">Area (m²)</label><input className="form-control" type="number" min="0.01" step="0.01" value={pond.areaM2} onChange={e=>setPond({...pond,areaM2:e.target.value})}/></div><div className="col-md-4"><label className="form-label">Capacity (fish)</label><input className="form-control" type="number" min="1" step="1" value={pond.capacity} onChange={e=>setPond({...pond,capacity:e.target.value})}/></div><div className="col-md-4"><label className="form-label">Water source</label><input className="form-control" maxLength="100" value={pond.waterSource} onChange={e=>setPond({...pond,waterSource:e.target.value})}/></div><div className="col-12"><label className="form-label">Notes</label><textarea className="form-control" rows="2" maxLength="2000" value={pond.notes} onChange={e=>setPond({...pond,notes:e.target.value})}/></div></div><div className="d-flex gap-2 mt-3"><button className="btn btn-success" disabled={busy}>{editing?'Save changes':'Create pond'}</button><button type="button" className="btn btn-outline-secondary" onClick={()=>{setShowPondForm(false);setEditing(null)}}>Cancel</button></div></form>}
 {ponds.length?<div className="row g-3">{ponds.map(p=><div className="col-md-6 col-xl-4" key={p.id}><article className="farm-pond-card"><div className="pond-card-icon"><i className="bi bi-water"/></div><div className="d-flex justify-content-between align-items-start gap-2"><div><h3>{p.name}</h3><p>{p.pondType||'Pond'} · {p.waterSource||'Water source not set'}</p></div><span className="badge text-bg-success">{p.status}</span></div><div className="pond-card-facts"><span><strong>{p.areaM2??'—'}</strong> m²</span><span><strong>{p.capacity??'—'}</strong> capacity</span></div>{canManagePonds&&<button className="btn btn-sm btn-outline-success mt-3" onClick={()=>editPond(p)}>Edit pond</button>}</article></div>)}</div>:<div className="farm-empty"><i className="bi bi-water"/><strong>No ponds recorded yet</strong><span>Add your first pond to begin organising farm production records.</span></div>}
 </section>
 <FarmOperations token={session.access_token} ponds={ponds} permissions={workspace.membership.permissions} isOwner={workspace.membership.role==='OWNER'}/>
 </>}</main></div>
}
export default FarmPage
