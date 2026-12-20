import { createApiClient, resolveApiBaseUrl } from './api-client.js'
import { supabase } from './supabase.js'

async function getAccessToken() {
  if (!supabase) return null
  const { data, error } = await supabase.auth.getSession()
  if (error) throw error
  return data.session?.access_token || null
}

async function clearExpiredSession() {
  if (supabase) await supabase.auth.signOut({ scope: 'local' })
}

export const apiClient = createApiClient({
  baseUrl: () => resolveApiBaseUrl(import.meta.env?.VITE_API_BASE_URL, import.meta.env?.DEV === true),
  getAccessToken,
  onUnauthorized: clearExpiredSession,
})
