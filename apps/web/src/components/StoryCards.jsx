import { useEffect, useState } from 'react'
import { storyCards } from '../data/story-cards.js'

export default function StoryCards({ cards = storyCards }) {
  const enabled = cards.filter(card => card.enabled)
  const [index, setIndex] = useState(0)
  const [reducedMotion, setReducedMotion] = useState(() => window.matchMedia('(prefers-reduced-motion: reduce)').matches)
  useEffect(() => {
    const query = window.matchMedia('(prefers-reduced-motion: reduce)')
    const update = () => setReducedMotion(query.matches)
    query.addEventListener?.('change', update)
    return () => query.removeEventListener?.('change', update)
  }, [])
  useEffect(() => {
    if (reducedMotion || enabled.length < 2) return undefined
    const timer = window.setTimeout(() => setIndex(current => (current + 1) % enabled.length), enabled[index]?.duration ?? 7000)
    return () => window.clearTimeout(timer)
  }, [enabled, index, reducedMotion])
  if (!enabled.length) return null
  const card = enabled[index]
  return <div className="story-flow" aria-live="polite">
    <article className="flow-copy" key={card.id}>
      <p className="story-eyebrow">{card.eyebrow}</p>
      <h1>{card.headline}</h1>
      <p className="story-description">{card.description}</p>
      {card.items && <ul className="flow-details">{card.items.map(([title, description], itemIndex) => <li key={title} style={{ '--item-index': itemIndex }}><strong>{title}</strong><span>{description}</span></li>)}</ul>}
      {card.cta && <a className="btn-story-primary" href="#apply">{card.cta}<span aria-hidden="true"> ↗</span></a>}
      {card.secondaryCta && <a className="flow-secondary" href="#platform">{card.secondaryCta}</a>}
    </article>
    <div className="flow-progress" aria-hidden="true"><span style={{ '--progress-duration': `${card.duration}ms` }} /></div>
  </div>
}
