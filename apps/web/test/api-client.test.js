import test from 'node:test'
import assert from 'node:assert/strict'
import { ApiClientError, createApiClient, resolveApiBaseUrl } from '../src/lib/api-client.js'

function jsonResponse(status, body) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

test('API client attaches the current bearer token and serializes JSON writes', async () => {
  let request
  const client = createApiClient({
    baseUrl: 'https://api.example.test/',
    getAccessToken: async () => 'current-token',
    fetchImpl: async (url, init) => { request = { url, init }; return jsonResponse(201, { success: true }) },
  })
  const result = await client.post('/api/v1/farm/ponds', { name: 'Pond A' })
  assert.deepEqual(result, { success: true })
  assert.equal(request.url, 'https://api.example.test/api/v1/farm/ponds')
  assert.equal(request.init.headers.get('authorization'), 'Bearer current-token')
  assert.equal(request.init.headers.get('content-type'), 'application/json')
  assert.equal(request.init.body, JSON.stringify({ name: 'Pond A' }))
})

test('public requests omit session authorization and JSON headers when there is no body', async () => {
  let request
  const client = createApiClient({
    baseUrl: 'https://api.example.test',
    getAccessToken: async () => 'must-not-be-used',
    fetchImpl: async (_url, init) => { request = init; return jsonResponse(200, { success: true }) },
  })
  await client.post('/api/v1/applications', undefined, { authenticated: false })
  assert.equal(request.headers.has('authorization'), false)
  assert.equal(request.headers.has('content-type'), false)
})

test('401 clears the local auth session and returns a sanitized useful error', async () => {
  let signedOut = false
  const client = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'eyJheader.eyJpayload.signature',
    onUnauthorized: async () => { signedOut = true },
    fetchImpl: async () => jsonResponse(401, { message: 'Invalid Bearer eyJheader.eyJpayload.signature' }),
  })
  await assert.rejects(client.get('/api/v1/farm/workspace'), error => {
    assert.ok(error instanceof ApiClientError)
    assert.equal(error.status, 401)
    assert.equal(error.message.includes('eyJpayload'), false)
    return true
  })
  assert.equal(signedOut, true)
})

test('403 JSON and non-JSON errors are handled without leaking response bodies', async () => {
  const forbidden = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'token',
    fetchImpl: async () => jsonResponse(403, { message: 'Permission denied', code: 'FORBIDDEN' }),
  })
  await assert.rejects(forbidden.get('/api/v1/farm'), error => error.status === 403 && error.code === 'FORBIDDEN')
  const html = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'token',
    fetchImpl: async () => new Response('<html>proxy detail</html>', { status: 502, headers: { 'Content-Type': 'text/html' } }),
  })
  await assert.rejects(html.get('/api/v1/farm'), error => error.status === 502 && !error.message.includes('proxy detail'))
})

test('admin database workflow readiness errors reach the UI without becoming success', async () => {
  const client = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'token',
    fetchImpl: async () => jsonResponse(503, { success: false, message: 'The required database workflow is unavailable. Verify the migration and PostgREST schema cache.' }),
  })
  await assert.rejects(client.patch('/api/v1/admin/applications/11111111-1111-4111-8111-111111111111/status', { status: 'AWAITING_PAYMENT' }), error => {
    assert.equal(error.status, 503)
    assert.match(error.message, /migration and PostgREST schema cache/)
    return true
  })
})

test('CSV and empty responses are supported', async () => {
  const csv = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'token',
    fetchImpl: async () => new Response('id,name\n1,Pond', { status: 200 }),
  })
  const blob = await csv.get('/api/v1/export.csv', { responseType: 'blob' })
  assert.equal(await blob.text(), 'id,name\n1,Pond')
  const empty = createApiClient({ baseUrl: 'https://api.example.test', getAccessToken: async () => 'token', fetchImpl: async () => new Response(null, { status: 204 }) })
  assert.equal(await empty.delete('/api/v1/farm/ponds/123'), null)
})

test('request cancellation is forwarded to fetch', async () => {
  const controller = new AbortController()
  let signal
  const client = createApiClient({
    baseUrl: 'https://api.example.test', getAccessToken: async () => 'token',
    fetchImpl: async (_url, init) => { signal = init.signal; return jsonResponse(200, {}) },
  })
  await client.get('/api/v1/farm/workspace', { signal: controller.signal })
  assert.equal(signal, controller.signal)
})

test('localhost is only an implicit development fallback and production requires HTTPS', () => {
  assert.equal(resolveApiBaseUrl('', true), 'http://localhost:5000')
  assert.throws(() => resolveApiBaseUrl('', false), /not configured/)
  assert.throws(() => resolveApiBaseUrl('http://localhost:5000', false), /localhost/)
  assert.throws(() => resolveApiBaseUrl('http://api.example.test', false), /HTTPS/)
  assert.equal(resolveApiBaseUrl('https://api.example.test/', false), 'https://api.example.test')
})
