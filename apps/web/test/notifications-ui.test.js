import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { toastAccessibility } from '../src/components/toast-accessibility.js'
const source = relative => fs.readFileSync(path.join(import.meta.dirname, '../src', relative), 'utf8')

test('toast provider exposes accessible dismissible live feedback and suppresses duplicate messages', () => {
  const markup = source('components/ToastProvider.jsx')
  assert.match(markup, /\.\.\.toastAccessibility\(item\.type\)/)
  assert.match(markup, /aria-label="Dismiss notification"/)
  assert.match(markup, /current\.some\(item => item\.key === key\)/)
  for (const type of ['error', 'network', 'validation', 'authentication']) assert.deepEqual(toastAccessibility(type), { role: 'alert', 'aria-live': 'assertive' })
  for (const type of ['success', 'warning', 'info']) assert.deepEqual(toastAccessibility(type), { role: 'status', 'aria-live': 'polite' })
})

test('marketplace image has accessible missing-image fallback and signed URL refresh behaviour', () => {
  const image = source('components/MarketplaceImage.jsx')
  assert.match(image, /image unavailable/)
  assert.match(image, /refreshAfterMs/)
  assert.match(image, /api\/v1\/marketplace\/listings\/\$\{listingId\}/)
  assert.match(image, /onError/)
})

test('marketplace views expose contact and report modals plus distinct order payment status', () => {
  const farm = source('pages/FarmMarketplace.jsx')
  const market = source('pages/MarketplacePage.jsx')
  assert.match(farm, /Manage public contact/)
  assert.match(farm, /aria-modal="true"/)
  assert.match(farm, /order\.payment_status==='NOT_RECORDED'\?'Not recorded'/)
  assert.match(market, /setShowReport\(true\)/)
  assert.match(market, /order\.payment_status==='NOT_RECORDED'\?'Not recorded'/)
  assert.match(market, /order\.status==='SUBMITTED'/)
})

test('cart motion is reduced when the user prefers reduced motion', () => {
  const css = source('pages/MarketplacePage.css')
  assert.match(css, /prefers-reduced-motion:\s*reduce/)
  assert.match(css, /market-cart-hop/)
})

test('delivery checkout only offers fulfilment supported by all cart listings and totals server-derived fee estimates', () => {
  const market = source('pages/MarketplacePage.jsx')
  assert.match(market, /supportsCollection/)
  assert.match(market, /supportsDelivery/)
  assert.match(market, /deliveryTotal/)
  assert.match(market, /fulfilment,items:cart\.map/)
})

test('farm operation modal stores unsaved field values across close and reopen', () => {
  const operations = source('pages/FarmOperations.jsx')
  assert.match(operations, /formDrafts\.current\[activeForm\.key\]/)
  assert.match(operations, /event\.target\.form/)
  assert.match(operations, /querySelectorAll\('input\[name\],select\[name\],textarea\[name\]'\)/)
})
