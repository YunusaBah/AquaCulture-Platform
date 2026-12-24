import test from 'node:test'
import assert from 'node:assert/strict'
import { getFlyToCartDelta } from './marketplace-cart-animation.js'

const viewports = [
  [320, 640],
  [375, 812],
  [390, 844],
  [430, 932],
  [768, 1024],
  [1366, 768],
]

test('calculates a finite centre-to-centre animation path at supported viewport sizes', () => {
  for (const [width, height] of viewports) {
    const source = { left: 12, top: height * 0.42, width: Math.min(width - 24, 296), height: 150 }
    const target = { left: width - 82, top: 8, width: 70, height: 48 }
    const delta = getFlyToCartDelta(source, target)
    assert.ok(delta, `expected valid geometry at ${width}x${height}`)
    assert.equal(delta.x, target.left + target.width / 2 - (source.left + source.width / 2))
    assert.equal(delta.y, target.top + target.height / 2 - (source.top + source.height / 2))
    assert.match(delta.transform, /^translate3d\(-?[\d.]+px, -?[\d.]+px, 0\)$/)
  }
})

test('handles sources and cart targets after the page has been scrolled', () => {
  const delta = getFlyToCartDelta(
    { left: 18, top: -120, width: 340, height: 150 },
    { left: 260, top: 4, width: 90, height: 50 },
  )
  assert.equal(delta.x, 116)
  assert.equal(delta.y, 139)
})

test('rejects missing or zero-sized geometry instead of creating broken animation coordinates', () => {
  assert.equal(getFlyToCartDelta(null, { left: 0, top: 0, width: 40, height: 40 }), null)
  assert.equal(getFlyToCartDelta({ left: 0, top: 0, width: 0, height: 20 }, { left: 0, top: 0, width: 40, height: 40 }), null)
  assert.equal(getFlyToCartDelta({ left: 0, top: 0, width: 20, height: 20 }, { left: 0, top: 0, width: 0, height: 40 }), null)
})

test('rejects non-finite viewport measurements', () => {
  assert.equal(getFlyToCartDelta({ left: Number.NaN, top: 0, width: 20, height: 20 }, { left: 0, top: 0, width: 40, height: 40 }), null)
})
