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

test('farm cash finance view labels cash movement, supports reversals and keeps the table scrollable', () => {
  const finance = source('pages/FarmCashFinance.jsx')
  const migration = fs.readFileSync(path.join(import.meta.dirname, '../../../supabase/migrations/202701060001_farm_cash_transactions.sql'), 'utf8')
  assert.match(finance, /Net cash movement/)
  assert.match(finance, /not profit/)
  assert.match(finance, /cash-transactions\/\$\{reversal\.id\}\/reverse/)
  assert.match(finance, /table-responsive/)
  assert.match(migration, /farm_cash_transactions_link_unique_idx/)
  assert.match(migration, /reversal_of uuid/)
  assert.match(migration, /private\.has_farm_cash_permission/)
})

test('farm notifications preserve module navigation and focus marketplace orders briefly', () => {
  const farm = source('pages/FarmPage.jsx')
  const marketplace = source('pages/FarmMarketplace.jsx')
  const styles = source('pages/FarmPage.css')
  for (const module of ['harvest', 'feeding', 'stocking', 'water-quality']) assert.ok(farm.includes(`?'${module}'`))
  assert.match(farm, /setFocusedOrder\(\{id:item\.entity_id,at:Date\.now\(\)\}\)/)
  assert.match(marketplace, /scrollIntoView\(\{behavior:'smooth',block:'center'/)
  assert.match(marketplace, /setTimeout\(\(\)=>setHighlightedOrder\(null\),3000\)/)
  assert.match(styles, /\.farm-order-highlight>td/)
})

test('customer registration validates contact details without email verification and keeps cart/dialog behaviour', () => {
  const market = source('pages/MarketplacePage.jsx')
  const api = fs.readFileSync(path.join(import.meta.dirname, '../../../apps/api/src/modules/marketplace/marketplace.routes.js'), 'utf8')
  const farm = source('pages/FarmMarketplace.jsx')
  assert.match(market, /customer-register/)
  assert.match(market, /market-account-overlay/)
  assert.match(market, /market-cart-overlay/)
  assert.match(market, /Town \/ village/)
  assert.match(market, /minLength={accountMode==='signup'\?8:1}/)
  assert.match(market, /exactly 9 Gambian phone digits/)
  assert.match(api, /email:z\.string\(\)\.trim\(\)\.email\(\)/)
  assert.match(api, /auth\.admin\.createUser/)
  assert.match(api, /email_confirm:true/)
  assert.match(api, /registrationLimiter/)
  assert.doesNotMatch(market, /supabase\.auth\.signUp|supabase\.auth\.resend|email_confirmed_at|auth\/callback\?next=/)
  assert.match(market, /localStorage\.setItem\(cartKey/)
  assert.match(market, /typeof clone\.animate==='function'/)
  assert.match(market, /window\.setTimeout\(cleanup,900\)/)
  assert.match(farm, /upload-intent/)
  assert.match(farm, /images\/complete/)
  assert.match(farm, /removeImage/)
  assert.match(farm, /image\/jpeg,image\/png,image\/webp/)
})
