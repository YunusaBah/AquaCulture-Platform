import { useEffect, useMemo, useRef, useState } from 'react'

const sources = [
  '/media/aquaculture-preview-940574080.mp4',
  '/media/aquaculture-preview-1473618597.mp4',
]

// Two layered players let the next clip become ready before the visible one fades.
export default function CinematicVideo() {
  const firstPlayer = useRef(null)
  const secondPlayer = useRef(null)
  const players = useMemo(() => [firstPlayer, secondPlayer], [firstPlayer, secondPlayer])
  const [front, setFront] = useState(0)
  const [ready, setReady] = useState(false)
  const [failed, setFailed] = useState(false)
  const [reducedMotion, setReducedMotion] = useState(() => window.matchMedia('(prefers-reduced-motion: reduce)').matches)
  const [saveData] = useState(() => Boolean(navigator.connection?.saveData))

  useEffect(() => {
    const motion = window.matchMedia('(prefers-reduced-motion: reduce)')
    const updateMotion = () => setReducedMotion(motion.matches)
    motion.addEventListener?.('change', updateMotion)
    return () => motion.removeEventListener?.('change', updateMotion)
  }, [])

  useEffect(() => {
    if (reducedMotion || saveData) return undefined
    const active = players[front].current
    const incoming = players[1 - front].current
    if (!active || !incoming) return undefined
    const swap = () => {
      incoming.currentTime = 0
      incoming.play().then(() => setFront(value => 1 - value)).catch(() => setFailed(true))
    }
    active.addEventListener('ended', swap)
    return () => active.removeEventListener('ended', swap)
  }, [front, players, reducedMotion, saveData])

  return <div className="cinematic-media" aria-hidden="true">
    {!reducedMotion && !saveData && sources.map((src, index) => <video
      key={src} ref={players[index]} className={`cinematic-video ${front === index ? 'is-visible' : ''}`}
      src={src} autoPlay={index === 0} muted playsInline loop={false}
      preload={index === 0 ? 'auto' : 'metadata'} poster="/media/aquaculture-poster.svg"
      onCanPlay={() => index === 0 && setReady(true)} onError={() => setFailed(true)}
    />)}
    {(!ready || failed || reducedMotion || saveData) && <img className="cinematic-poster" src="/media/aquaculture-poster.svg" alt="" />}
    <div className="cinematic-tint" />
  </div>
}
