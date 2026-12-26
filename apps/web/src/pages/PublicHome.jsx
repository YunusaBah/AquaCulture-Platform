import CinematicVideo from '../components/CinematicVideo.jsx'
import StoryCards from '../components/StoryCards.jsx'
import '../App.css'
import '../cinematic.css'
import '../cinematic-motion.css'
import '../cinematic-split.css'
import '../cinematic-actions.css'

const sections = [
  ['about', 'About Us', 'Aqua Gambia supports responsible fish farming with practical farm records and clear production insight.'],
  ['products', 'Products', 'Our farm products and availability will be shared here.'],
  ['services', 'Services', 'Explore our aquaculture services and farm support.'],
  ['gallery', 'Gallery', 'A look at our ponds, people and day-to-day farm work.'],
]

export default function PublicHome() {
  return <div className="site-shell aqua-public-site">
    <main>
      <section className="cinematic-hero" id="home">
        <nav className="cinematic-nav" aria-label="Main navigation">
          <a className="cinematic-brand" href="#home" aria-label="Aqua Gambia home">
            <img className="aquaculture-logo aquaculture-logo-cinematic" src="/aquaculture-logo.webp" alt="" />
            <span className="cinematic-brand-copy"><strong>Aqua Gambia</strong><small>Responsible aquaculture in The Gambia</small></span>
          </a>
          <div className="cinematic-nav-actions">
            {sections.map(([id, title]) => <a key={id} className="cinematic-signin" href={`#${id}`}>{title}</a>)}
            <a className="cinematic-signin" href="#contact">Contact Us</a>
            <a href="/farm" className="cinematic-signin">Staff Login <i className="bi bi-arrow-up-right" /></a>
          </div>
        </nav>
        <div className="story-side"><StoryCards /><footer className="cinematic-footer"><span>© {new Date().getFullYear()} Aqua Gambia</span><span>Built in The Gambia</span></footer></div>
        <div className="video-side"><CinematicVideo /></div>
      </section>
      {sections.map(([id, title, description]) => <section className="py-5 aqua-public-section" id={id} key={id}>
        <div className="container py-4"><span className="eyebrow">Aqua Gambia</span><h2 className="display-6 fw-bold mt-3">{title}</h2><p className="text-secondary mb-0">{description}</p></div>
      </section>)}
      <section className="py-5 aqua-public-section" id="contact"><div className="container py-4"><span className="eyebrow">Get in touch</span><h2 className="display-6 fw-bold mt-3">Contact Us</h2><p className="text-secondary">Reach our team to learn more about Aqua Gambia.</p><a href="mailto:bahy1878@gmail.com">bahy1878@gmail.com</a><span className="mx-3">·</span><a href="tel:+2206726322">+220 6726322</a></div></section>
    </main>
    <footer className="site-footer py-4"><div className="container d-flex flex-column flex-md-row justify-content-between gap-2"><strong>Aqua Gambia</strong><span className="text-secondary small">Responsible aquaculture in The Gambia.</span><span className="text-secondary small">© {new Date().getFullYear()} Aqua Gambia</span></div></footer>
  </div>
}
