import { useState } from 'react'
import { apiClient } from '../lib/api.js'
import CinematicVideo from '../components/CinematicVideo.jsx'
import StoryCards from '../components/StoryCards.jsx'
import '../App.css'
import '../cinematic.css'
import '../cinematic-motion.css'
import '../cinematic-split.css'
import '../cinematic-actions.css'

const emptyForm = { farmName: '', applicantName: '', email: '', phone: '', location: '', farmDescription: '' }

export default function PublicHome() {
  const [form, setForm] = useState(emptyForm)
  const [notice, setNotice] = useState(null)
  const [busy, setBusy] = useState(false)
  function change(event) { setForm(current => ({ ...current, [event.target.name]: event.target.value })) }
  async function submit(event) {
    event.preventDefault(); setBusy(true); setNotice(null)
    try {
      const result = await apiClient.post('/api/v1/applications', form, { authenticated: false })
      setNotice({ type: 'success', text: result.message }); setForm(emptyForm)
    } catch (error) { setNotice({ type: 'danger', text: error.message || 'Unable to reach the API.' }) }
    finally { setBusy(false) }
  }
  const features = [
    ['bi-water','Pond management','Organise ponds, capacity, species and production history.'],
    ['bi-clipboard2-pulse','Water quality','Record measurements and follow changing water conditions.'],
    ['bi-basket2','Feeding & inventory','Track feed usage, supplies and stock movements.'],
    ['bi-activity','Production records','Monitor stocking, mortality, harvest and farm performance.'],
    ['bi-people','Team permissions','Give owners, managers and workers the access they need.'],
    ['bi-shop','Fish marketplace','Browse harvest listings and connect directly with verified farms.'],
  ]
  const steps = [
    ['01','Submit your farm application','Tell us about your farm and how to contact you.'],
    ['02','Speak with our team','We will share the onboarding and payment instructions.'],
    ['03','Application and payment review','Our team reviews the details and verifies payment manually.'],
    ['04','Receive your owner access','After approval, your private farm workspace is activated.'],
  ]
  return <div className="site-shell">
    <nav className="navbar navbar-expand-lg navbar-light bg-white border-bottom sticky-top"><div className="container py-2">
      <a className="navbar-brand d-flex align-items-center gap-2" href="#home" aria-label="AquaCulture home"><img className="aquaculture-logo aquaculture-logo-nav" src="/aquaculture-logo.webp" alt="AquaCulture — Sustainable Seafood & Water Farming" /></a>
      <div className="d-flex align-items-center flex-wrap justify-content-end gap-2 gap-lg-3"><a className="nav-link d-none d-md-inline" href="/marketplace">Marketplace</a><a className="nav-link d-none d-md-inline" href="#platform">Platform</a><a className="nav-link d-none d-md-inline" href="#process">How it works</a><a className="btn btn-outline-success btn-sm rounded-pill px-3" href="/farm"><i className="bi bi-box-arrow-in-right me-1"/>Login</a><a className="btn btn-success btn-sm rounded-pill px-3" href="#apply">Apply / Register Farm</a></div>
    </div></nav>
    <main>
      <section className="cinematic-hero" id="home"><div className="story-side"><nav className="cinematic-nav"><a className="cinematic-brand" href="#home" aria-label="AquaCulture Gambia home"><img className="aquaculture-logo aquaculture-logo-cinematic" src="/aquaculture-logo.webp" alt="" /><span className="cinematic-brand-copy"><strong>AquaCulture-Gambia<sub>GM</sub></strong><small>Manage Your Fish Farm Smarter.</small></span></a><div className="cinematic-nav-actions"><a href="/marketplace" className="cinematic-signin">Marketplace</a><a href="/farm" className="cinematic-signin">Login <i className="bi bi-arrow-up-right" /></a><a href="#apply" className="cinematic-signin admin-signin">Register Farm</a></div></nav><StoryCards /><footer className="cinematic-footer"><span>© {new Date().getFullYear()} AquaCulture Gambia</span><span>Built in The Gambia</span><span>Collaborations: <a href="mailto:bahy1878@gmail.com">bahy1878@gmail.com</a> · <a href="tel:+2206726322">+220 6726322</a></span></footer></div><div className="video-side"><CinematicVideo /></div></section>
      {/* Existing platform details and application flow remain below the cinematic introduction. */}
      <section className="hero-section visually-hidden" id="legacy-home"><div className="container py-5"><div className="row align-items-center g-5 py-lg-5">
        <div className="col-lg-7"><span className="eyebrow"><i className="bi bi-leaf me-2" />Smarter aquaculture management</span>
          <h1 className="display-3 fw-bold mt-4">Grow your farm.<br /><span>Know your numbers.</span></h1>
          <p className="lead text-secondary mt-4">One place to manage ponds, monitor water quality, track feeding and harvests, and connect your fish to customers.</p>
          <div className="d-flex flex-wrap gap-3 mt-4"><a href="#apply" className="btn btn-success btn-lg rounded-pill px-4">Apply for farm access <i className="bi bi-arrow-right ms-2" /></a><a href="#platform" className="btn btn-outline-success btn-lg rounded-pill px-4">Explore the platform</a></div>
          <p className="hero-proof mt-4"><i className="bi bi-shield-check me-2" />Every farm gets its own private workspace.</p>
        </div>
        <div className="col-lg-5"><div className="pond-illustration"><div className="pond-sun" /><div className="pond-water"><span className="fish fish-one">🐟</span><span className="fish fish-two">🐠</span><span className="fish fish-three">🐟</span></div><div className="pond-caption"><i className="bi bi-graph-up-arrow me-2" />Better records. Better decisions.</div></div></div>
      </div></div></section>
      <section className="py-5" id="platform"><a className="registration-close" href="#home" aria-label="Close platform details">×</a><div className="container py-4">
        <div className="section-heading text-center mx-auto mb-5"><span className="eyebrow">One connected platform</span><h2 className="display-6 fw-bold mt-3">Everything your farm needs to stay in control</h2><p className="text-secondary">Keep daily operations organised and make decisions using reliable farm records.</p></div>
        <div className="row g-4">{features.map(([icon,title,description])=><div className="col-md-6 col-lg-4" key={title}><article className="feature-card h-100"><div className="feature-icon"><i className={`bi ${icon}`} /></div><h3 className="h5 fw-bold mt-4">{title}</h3><p className="text-secondary mb-0">{description}</p></article></div>)}</div>
      </div></section>
      <section className="workflow-section py-5" id="process"><div className="container py-4"><div className="row align-items-center g-5">
        <div className="col-lg-5"><span className="eyebrow">Getting started</span><h2 className="display-6 fw-bold mt-3">A clear and reviewed onboarding process</h2><p className="text-secondary">Farm access is activated after our team reviews your application and verifies the required payment.</p></div>
        <div className="col-lg-7">{steps.map(([number,title,description])=><div className="workflow-step" key={number}><span>{number}</span><div><h3 className="h6 fw-bold mb-1">{title}</h3><p className="text-secondary mb-0">{description}</p></div></div>)}</div>
      </div></div></section>
      <section className="py-5" id="apply"><a className="registration-close" href="#home" aria-label="Close registration">×</a><div className="container py-4"><div className="row g-5">
        <div className="col-lg-5"><span className="eyebrow">Farm registration</span><h2 className="display-6 fw-bold mt-3">Bring your farm onto AquaCulture</h2><p className="text-secondary">Submit the form and our team will contact you. An application does not automatically create a farm account or grant dashboard access.</p><div className="application-note mt-4"><i className="bi bi-info-circle-fill me-2" />Your information is used to review and respond to your farm application.</div></div>
        <div className="col-lg-7"><form className="application-form" onSubmit={submit}>
          {notice&&<div className={`alert alert-${notice.type}`} role="alert">{notice.text}</div>}
          <div className="row g-3">{[['farmName','Farm name','text'],['applicantName','Your full name','text'],['email','Email address','email'],['phone','Phone number','tel'],['location','Farm location','text']].map(([name,label,type])=><div className={name==='location'?'col-12':'col-md-6'} key={name}><label className="form-label" htmlFor={name}>{label}</label><input className="form-control" id={name} name={name} type={type} value={form[name]} onChange={change} required maxLength={name==='email'?254:160} /></div>)}
          <div className="col-12"><label className="form-label" htmlFor="farmDescription">Tell us about your farm <span className="text-secondary">(optional)</span></label><textarea className="form-control" id="farmDescription" name="farmDescription" rows="4" maxLength="2000" value={form.farmDescription} onChange={change} /></div>
          <div className="col-12"><button className="btn btn-success btn-lg rounded-pill px-4" type="submit" disabled={busy}>{busy?'Submitting…':'Submit application'} <i className="bi bi-arrow-right ms-2" /></button></div></div>
        </form></div>
      </div></div></section>
    </main>
    <footer className="site-footer py-4"><div className="container d-flex flex-column flex-md-row justify-content-between gap-2"><span className="fw-bold d-flex align-items-center"><img className="aquaculture-logo aquaculture-logo-footer" src="/aquaculture-logo.webp" alt="" /></span><span className="text-secondary small">A better way to manage aquaculture.</span><span className="text-secondary small">© {new Date().getFullYear()} AquaCulture Platform</span></div></footer>
  </div>
}