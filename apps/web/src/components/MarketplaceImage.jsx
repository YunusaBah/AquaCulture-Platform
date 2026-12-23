import { useCallback, useEffect, useState } from 'react'
import { apiClient } from '../lib/api.js'

const urlCache = new Map()
const refreshAfterMs = 50 * 60 * 1000

export default function MarketplaceImage({ listingId, image, title, detail = false }) {
  const cacheKey = image?.path || `${listingId}:missing`
  const [src, setSrc] = useState(() => image?.url || urlCache.get(cacheKey)?.url || '')
  const [loading, setLoading] = useState(Boolean(image?.path && !image?.url))
  const [attempted, setAttempted] = useState(false)

  const refresh = useCallback(async () => {
    if (attempted) return
    setAttempted(true)
    try {
      const data = await apiClient.get(`/api/v1/marketplace/listings/${listingId}`, { authenticated: false })
      const fresh = (data.listing?.images || []).find(item => item.path === image?.path)
      if (fresh?.url) {
        urlCache.set(cacheKey, { url: fresh.url, expiresAt: Date.now() + refreshAfterMs })
        setSrc(fresh.url)
        setAttempted(false)
      } else {
        setSrc('')
      }
    } catch {
      setSrc('')
    } finally {
      setLoading(false)
    }
  }, [attempted, cacheKey, image?.path, listingId])

  useEffect(() => {
    const cached = urlCache.get(cacheKey)
    const initial = image?.url || (cached?.expiresAt > Date.now() ? cached.url : '')
    if (initial) {
      if (image?.url && !cached) urlCache.set(cacheKey, { url: image.url, expiresAt: Date.now() + refreshAfterMs })
      const timer = window.setTimeout(() => void refresh(), Math.max(0, (cached?.expiresAt || Date.now() + refreshAfterMs) - Date.now()))
      return () => window.clearTimeout(timer)
    }
    if (image?.path) {
      const timer = window.setTimeout(() => void refresh(), 0)
      return () => window.clearTimeout(timer)
    }
    return undefined
  }, [cacheKey, image?.url, image?.path, refresh])

  if (!src) return <span className={`market-image-fallback ${loading ? 'is-loading' : ''}`} role="img" aria-label={loading ? `Loading ${title} image` : `${title} image unavailable`}><i className={loading ? 'bi bi-hourglass-split' : 'bi bi-fish'} /></span>
  return <img src={src} alt={image?.alt || title} loading={detail ? 'eager' : 'lazy'} onLoad={() => setLoading(false)} onError={() => { setSrc(''); void refresh() }} />
}
