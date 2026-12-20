export class ApiClientError extends Error {
  constructor(message, { status = null, code = null, details = null } = {}) {
    super(message)
    this.name = 'ApiClientError'
    this.status = status
    this.code = code
    this.details = details
  }
}

function cleanMessage(value) {
  if (typeof value !== 'string' || !value.trim()) return null
  return value
    .replace(/\bBearer\s+[^\s,;]+/gi, 'Bearer [redacted]')
    .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/g, '[redacted token]')
    .slice(0, 500)
}

function isLoopback(hostname) {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, '')
  return host === 'localhost' || host === '127.0.0.1' || host === '::1'
}

export function resolveApiBaseUrl(configuredUrl, isDevelopment) {
  const value = typeof configuredUrl === 'string' ? configuredUrl.trim() : ''
  if (!value) {
    if (isDevelopment) return 'http://localhost:5000'
    throw new ApiClientError('The API URL is not configured for this build.')
  }

  let parsed
  try {
    parsed = new URL(value)
  } catch {
    throw new ApiClientError('The configured API URL is invalid.')
  }
  if (!['http:', 'https:'].includes(parsed.protocol)) {
    throw new ApiClientError('The configured API URL must use HTTP or HTTPS.')
  }
  if (!isDevelopment && (parsed.protocol !== 'https:' || isLoopback(parsed.hostname))) {
    throw new ApiClientError('A production build requires an HTTPS API URL outside localhost.')
  }
  return value.replace(/\/+$/, '')
}

function responseMessage(status) {
  if (status === 401) return 'Your session expired or is no longer valid. Sign in again.'
  if (status === 403) return 'You do not have permission to complete this request.'
  if (status === 404) return 'The requested resource was not found.'
  if (status >= 500) return 'The server could not complete the request. Try again later.'
  return `The request could not be completed (HTTP ${status}).`
}

async function parseResponse(response, responseType) {
  if (response.status === 204) return null
  if (responseType === 'blob') return response.blob()
  if (responseType === 'text') return response.text()

  const contentType = response.headers?.get?.('content-type') || ''
  if (contentType.includes('application/json') || contentType.includes('+json')) {
    try { return await response.json() } catch { return null }
  }
  try { return await response.text() } catch { return null }
}

function prepareBody(body, headers) {
  if (body === undefined || body === null) return body
  if (typeof FormData !== 'undefined' && body instanceof FormData) return body
  if (typeof Blob !== 'undefined' && body instanceof Blob) return body
  if (body instanceof URLSearchParams) return body
  if (typeof body === 'string') {
    if (!headers.has('content-type')) {
      try {
        JSON.parse(body)
        headers.set('Content-Type', 'application/json')
      } catch { /* Raw text must keep its caller-selected content type. */ }
    }
    return body
  }
  if (!headers.has('content-type')) headers.set('Content-Type', 'application/json')
  return JSON.stringify(body)
}

export function createApiClient({ baseUrl, getAccessToken, onUnauthorized, fetchImpl = globalThis.fetch }) {
  if (typeof fetchImpl !== 'function') throw new TypeError('A fetch implementation is required.')

  async function request(path, options = {}) {
    const method = String(options.method || 'GET').toUpperCase()
    if (!['GET', 'POST', 'PATCH', 'PUT', 'DELETE'].includes(method)) {
      throw new ApiClientError('This HTTP method is not supported by the API client.')
    }
    if (typeof path !== 'string' || !path.startsWith('/') || path.startsWith('//')) {
      throw new ApiClientError('API paths must be absolute paths on the configured API host.')
    }

    let root
    try { root = typeof baseUrl === 'function' ? baseUrl() : baseUrl } catch (error) {
      if (error instanceof ApiClientError) throw error
      throw new ApiClientError('The API URL is not configured for this build.')
    }
    if (typeof root !== 'string' || !root) throw new ApiClientError('The API URL is not configured for this build.')

    const headers = new Headers(options.headers || {})
    const authenticated = options.authenticated !== false
    if (authenticated) {
      if (typeof getAccessToken !== 'function') throw new ApiClientError('Sign in to continue.')
      let token
      try { token = await getAccessToken() } catch {
        throw new ApiClientError('Your session could not be restored. Sign in again.')
      }
      if (!token) throw new ApiClientError('Your session expired or is no longer valid. Sign in again.', { status: 401 })
      headers.set('Authorization', `Bearer ${token}`)
    }

    if (!headers.has('Accept')) headers.set('Accept', options.responseType === 'blob' ? '*/*' : 'application/json')
    const body = prepareBody(options.body, headers)
    const init = { method, headers, signal: options.signal }
    if (!['GET', 'DELETE'].includes(method) && body !== undefined && body !== null) init.body = body

    let response
    try {
      response = await fetchImpl(`${root.replace(/\/+$/, '')}${path}`, init)
    } catch (error) {
      if (error?.name === 'AbortError') throw error
      throw new ApiClientError('Unable to reach the API. Check your connection and try again.')
    }

    const result = await parseResponse(response, options.responseType)
    if (!response.ok) {
      if (response.status === 401 && authenticated && typeof onUnauthorized === 'function') {
        try { await onUnauthorized() } catch { /* Session state still receives a useful request error. */ }
      }
      const message = cleanMessage(result?.message) || responseMessage(response.status)
      throw new ApiClientError(message, {
        status: response.status,
        code: typeof result?.code === 'string' ? result.code : null,
        details: result?.errors ?? null,
      })
    }
    return result
  }

  return {
    request,
    get: (path, options = {}) => request(path, { ...options, method: 'GET' }),
    post: (path, body, options = {}) => request(path, { ...options, body, method: 'POST' }),
    patch: (path, body, options = {}) => request(path, { ...options, body, method: 'PATCH' }),
    put: (path, body, options = {}) => request(path, { ...options, body, method: 'PUT' }),
    delete: (path, options = {}) => request(path, { ...options, method: 'DELETE' }),
  }
}
