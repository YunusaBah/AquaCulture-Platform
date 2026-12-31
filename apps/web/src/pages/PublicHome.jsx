import { useEffect, useRef, useState } from 'react'
import '../App.css'
import CinematicVideo from '../components/CinematicVideo.jsx'
import '../public-business.css'

const links = [
  ['home', 'Home'], ['about', 'About Us'], ['products', 'Products'],
  ['services', 'Services'], ['gallery', 'Gallery'], ['contact', 'Contact'],
]

function EmptyState({ icon, title, children }) {
  return <div className="public-empty-state"><span className={`bi ${icon}`} aria-hidden="true" /><h3>{title}</h3><p>{children}</p></div>
}

export default function PublicHome() {
  const [menuOpen, setMenuOpen] = useState(false)
  const [mobileNavigation, setMobileNavigation] = useState(() => window.matchMedia('(max-width: 960px)').matches)
  const [activeSection, setActiveSection] = useState('home')
  const [showTop, setShowTop] = useState(false)
  const navRef = useRef(null)

  useEffect(() => {
    const sections = links.map(([id]) => document.getElementById(id)).filter(Boolean)
    const observer = new IntersectionObserver(entries => {
      const visible = entries.filter(entry => entry.isIntersecting).sort((a, b) => b.intersectionRatio - a.intersectionRatio)[0]
      if (visible) setActiveSection(visible.target.id)
    }, { rootMargin: '-72px 0px -55% 0px', threshold: [0, .15, .4] })
    sections.forEach(section => observer.observe(section))
    const revealTargets = document.querySelectorAll('.public-about-layout > div, .public-location, .public-section-heading, .public-empty-state, .public-contact, .public-footer-bottom')
    const revealObserver = new IntersectionObserver(entries => {
      entries.forEach(entry => entry.target.classList.toggle('is-in-view', entry.isIntersecting))
    }, { threshold: .12, rootMargin: '0px 0px -4% 0px' })
    revealTargets.forEach(target => {
      target.classList.add('public-scroll-reveal')
      revealObserver.observe(target)
    })
    const onScroll = () => setShowTop(window.scrollY > 480)
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => { observer.disconnect(); revealObserver.disconnect(); window.removeEventListener('scroll', onScroll) }
  }, [])

  useEffect(() => {
    const media = window.matchMedia('(max-width: 960px)')
    const updateNavigationMode = event => {
      setMobileNavigation(event.matches)
      if (!event.matches) setMenuOpen(false)
    }
    media.addEventListener('change', updateNavigationMode)
    return () => media.removeEventListener('change', updateNavigationMode)
  }, [])

  useEffect(() => {
    if (!menuOpen) return undefined
    const closeOutside = event => {
      if (!navRef.current?.contains(event.target)) setMenuOpen(false)
    }
    const closeOnEscape = event => {
      if (event.key === 'Escape') setMenuOpen(false)
    }
    document.addEventListener('pointerdown', closeOutside)
    document.addEventListener('keydown', closeOnEscape)
    return () => {
      document.removeEventListener('pointerdown', closeOutside)
      document.removeEventListener('keydown', closeOnEscape)
    }
  }, [menuOpen])

  const closeMenu = () => setMenuOpen(false)
  return <div className="site-shell aqua-public-site">
    <div ref={navRef} className="public-navigation-shell">
    <nav className="public-nav" aria-label="Main navigation">
      <a className="public-brand" href="#home" onClick={closeMenu} aria-label="Aqua Gambia home">
        <img src="/aquaculture-logo.webp" alt="" />
        <span><strong>Aqua Gambia</strong><small>Quality fish farming, rooted in The Gambia</small></span>
      </a>
      <button className={`public-menu-toggle${menuOpen ? ' is-selected' : ''}`} type="button" aria-label="Toggle navigation menu" aria-expanded={menuOpen} aria-controls="public-navigation-links" onClick={() => setMenuOpen(open => !open)}><i className="bi bi-list" aria-hidden="true" /></button>
    </nav>
    {menuOpen && <button className="public-menu-backdrop" type="button" aria-label="Close navigation menu" onClick={closeMenu} />}
    <div className={`public-nav-links${menuOpen ? ' is-open' : ''}`} id="public-navigation-links" aria-hidden={mobileNavigation && !menuOpen}>
      {links.map(([id, title]) => <a key={id} href={`#${id}`} className={activeSection === id ? 'is-active' : ''} aria-current={activeSection === id ? 'location' : undefined} tabIndex={mobileNavigation && !menuOpen ? -1 : 0} onClick={closeMenu}>{title}</a>)}
      <a className="public-nav-login" href="/farm" tabIndex={mobileNavigation && !menuOpen ? -1 : 0} onClick={closeMenu}>Login</a>
    </div>
    </div>
    <main>
      <section className="public-hero" id="home">
        <div className="public-hero-art" aria-hidden="true"><CinematicVideo /></div>
        <div className="public-container public-hero-content">
          <span className="public-eyebrow">AQUAGAMBIA | KULORO</span>
          <h1>Growing Sustainable Fish Farming in The Gambia.</h1>
          <p>Aqua Gambia is focused on quality fish production, effective farm management and long-term growth in The Gambia.</p>
          <div className="public-hero-actions"><a className="public-button public-button-primary" href="#products">Explore Our Products <i className="bi bi-arrow-down-right" aria-hidden="true" /></a><a className="public-button public-button-outline" href="#contact">Contact Us</a></div>
        </div>
        <a className="public-scroll-cue" href="#about">Discover Aqua Gambia <i className="bi bi-arrow-down" aria-hidden="true" /></a>
      </section>
      <section className="public-section public-about" id="about"><div className="public-container public-about-layout"><div><span className="public-eyebrow">ABOUT US</span><h2>About Aqua Gambia</h2><p>Aqua Gambia is a fish farming business located in Kuloro, Kombo East District, along the Trans-Gambia Highway. Our work centres on quality fish production and effective farm management.</p><p>Our vision is to grow a sustainable business that serves customers and contributes to the growth of fish farming in The Gambia.</p></div><aside className="public-location"><span className="bi bi-geo-alt" aria-hidden="true" /><div><span className="public-eyebrow">OUR LOCATION</span><h3>Kuloro, The Gambia</h3><p>Kombo East District, along the Trans-Gambia Highway.</p></div></aside></div></section>
      <section className="public-section public-section-muted" id="products"><div className="public-container"><div className="public-section-heading"><div><span className="public-eyebrow">FROM OUR FARM</span><h2>Our Fish Products</h2></div><p>Product details will appear here when verified information is available.</p></div><EmptyState icon="bi-water" title="Product information coming soon">We will share fish varieties, details, pricing and availability here once they are confirmed.</EmptyState></div></section>
      <section className="public-section" id="services"><div className="public-container"><div className="public-section-heading"><div><span className="public-eyebrow">FISH FARMING</span><h2>Our Services</h2></div><p>Information about Aqua Gambia services will be added as it is confirmed.</p></div><EmptyState icon="bi-droplet-half" title="Service details coming soon">Please check back for updates about our farm activities.</EmptyState></div></section>
      <section className="public-section public-section-muted" id="gallery"><div className="public-container"><div className="public-section-heading"><div><span className="public-eyebrow">ON THE FARM</span><h2>Life at Aqua Gambia</h2></div><p>A look at our fish farming, ponds and day-to-day activities.</p></div><EmptyState icon="bi-images" title="Farm gallery coming soon">Aqua Gambia farm photographs will be shared here when available.</EmptyState></div></section>
      <footer className="public-footer" id="contact"><div className="public-container"><div className="public-contact"><div><span className="public-eyebrow">CONTACT AQUAGAMBIA</span><h2>Get in Touch</h2><p>We welcome enquiries about Aqua Gambia, our fish products and our fish farming activities. Visit us in Kuloro, Kombo East District, along the Trans-Gambia Highway.</p></div><div className="public-contact-location"><i className="bi bi-geo-alt" aria-hidden="true" /><span><strong>Visit Aqua Gambia</strong><br />Kuloro, Kombo East District<br />The Gambia</span></div></div><div className="public-footer-bottom"><a className="public-footer-brand" href="#home"><img src="/aquaculture-logo.webp" alt="" /><span><strong>Aqua Gambia</strong><small>Quality fish farming in The Gambia.</small></span></a><div className="public-footer-links" aria-label="Footer navigation">{links.map(([id, title]) => <a key={id} href={`#${id}`}>{title}</a>)}</div><span className="public-copyright">© {new Date().getFullYear()} Aqua Gambia · Built in The Gambia</span></div></div></footer>
    </main>
    <button className={`public-back-top${showTop ? ' is-visible' : ''}`} type="button" aria-label="Back to top" onClick={() => window.scrollTo({ top: 0, behavior: 'smooth' })}><i className="bi bi-arrow-up" aria-hidden="true" /></button>
  </div>
}
