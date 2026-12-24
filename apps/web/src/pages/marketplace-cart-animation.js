const reducedMotionQuery = '(prefers-reduced-motion: reduce)'

export function getFlyToCartDelta(sourceRect, targetRect) {
  if (!sourceRect || !targetRect) return null
  const values = [
    sourceRect.left, sourceRect.top, sourceRect.width, sourceRect.height,
    targetRect.left, targetRect.top, targetRect.width, targetRect.height,
  ]
  if (!values.every(Number.isFinite) || sourceRect.width <= 0 || sourceRect.height <= 0 || targetRect.width <= 0 || targetRect.height <= 0) return null
  const x = targetRect.left + targetRect.width / 2 - (sourceRect.left + sourceRect.width / 2)
  const y = targetRect.top + targetRect.height / 2 - (sourceRect.top + sourceRect.height / 2)
  return { x, y, transform: `translate3d(${x}px, ${y}px, 0)` }
}

function getProductVisual(source) {
  const card = source.closest?.('.market-product')
  const detail = source.closest?.('.market-detail')
  const image = card?.querySelector('.market-product-image img')
    || detail?.querySelector('.market-detail-photo img')
    || null
  const visual = card?.querySelector('.market-product-image')
    || detail?.querySelector('.market-detail-photo')
    || image
    || source
  return { image, visual }
}

export function flyToCart(source, title = 'Fish') {
  if (!source || typeof document === 'undefined') return false
  const target = document.querySelector('[data-market-cart]')
  if (!target || window.matchMedia?.(reducedMotionQuery).matches) return false

  const { image, visual } = getProductVisual(source)
  const sourceRect = (visual || source).getBoundingClientRect()
  const targetRect = target.getBoundingClientRect()
  const delta = getFlyToCartDelta(sourceRect, targetRect)
  if (!delta) return false

  const size = Math.max(52, Math.min(104, Math.min(sourceRect.width, sourceRect.height) * 0.62))
  const flyer = document.createElement('div')
  flyer.className = 'market-fly-to-cart'
  flyer.setAttribute('aria-hidden', 'true')
  Object.assign(flyer.style, {
    position: 'fixed',
    left: `${sourceRect.left + sourceRect.width / 2 - size / 2}px`,
    top: `${sourceRect.top + sourceRect.height / 2 - size / 2}px`,
    width: `${size}px`,
    height: `${size}px`,
    zIndex: '2147483647',
    display: 'grid',
    placeItems: 'center',
    overflow: 'hidden',
    borderRadius: '16px',
    background: '#ffffff',
    boxShadow: '0 8px 28px rgba(12, 55, 38, .28)',
    pointerEvents: 'none',
    transformOrigin: 'center center',
    willChange: 'transform, opacity',
  })

  if (image && image.complete && image.naturalWidth > 0) {
    const picture = document.createElement('img')
    picture.src = image.currentSrc || image.src
    picture.alt = ''
    Object.assign(picture.style, { width: '100%', height: '100%', objectFit: 'cover', display: 'block' })
    flyer.appendChild(picture)
  } else {
    const icon = document.createElement('i')
    icon.className = 'bi bi-fish market-fly-to-cart-icon'
    icon.setAttribute('aria-hidden', 'true')
    icon.title = title
    flyer.appendChild(icon)
  }

  document.body.appendChild(flyer)
  const frames = [
    { transform: 'translate3d(0, 0, 0) scale(1)', opacity: 1 },
    { transform: `${delta.transform} scale(.12)`, opacity: 0.08 },
  ]
  const removeFlyer = () => flyer.remove()

  if (typeof flyer.animate === 'function') {
    const animation = flyer.animate(frames, {
      duration: 680,
      easing: 'cubic-bezier(.18,.72,.28,1)',
      fill: 'forwards',
    })
    animation.onfinish = removeFlyer
    animation.oncancel = removeFlyer
    animation.finished?.then(removeFlyer).catch(removeFlyer)
  } else {
    requestAnimationFrame(() => {
      flyer.style.transition = 'transform 680ms cubic-bezier(.18,.72,.28,1), opacity 680ms ease'
      flyer.style.transform = frames[1].transform
      flyer.style.opacity = String(frames[1].opacity)
    })
    window.setTimeout(removeFlyer, 720)
  }
  return true
}
