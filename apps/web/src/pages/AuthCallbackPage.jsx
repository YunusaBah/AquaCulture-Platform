import { useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { supabase } from '../lib/supabase.js'
import { useSupabaseSession } from '../lib/use-supabase-session.js'

export default function AuthCallbackPage() {
  const { session, loading } = useSupabaseSession(supabase)
  const navigate = useNavigate()
  const [password, setPassword] = useState('')
  const [confirmPassword, setConfirmPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  async function activate(event) {
    event.preventDefault()
    setError('')
    if (password.length < 8) { setError('Use a password with at least 8 characters.'); return }
    if (password !== confirmPassword) { setError('The passwords do not match.'); return }
    setBusy(true)
    try {
      const { error: updateError } = await supabase.auth.updateUser({ password })
      if (updateError) throw updateError
      navigate('/farm', { replace: true })
    } catch (updateError) {
      setError(updateError.message || 'Your password could not be saved. Ask the Aqua Gambia administrator for a fresh secure link.')
    } finally { setBusy(false) }
  }
  if (!supabase) return <main className="container py-5"><div className="alert alert-danger" role="alert">Account activation is not configured.</div></main>
  if (loading) return <main className="container py-5" role="status">Completing your secure account link…</main>
  if (session) return <main className="container py-5"><div className="mx-auto" style={{ maxWidth: 480 }}><h1 className="h3">Set your Aqua Gambia password</h1><p className="text-secondary">Choose a password to finish your staff invitation or secure password reset.</p>{error && <div className="alert alert-danger" role="alert">{error}</div>}<form onSubmit={activate}><label className="form-label" htmlFor="invite-password">New password</label><input id="invite-password" className="form-control mb-3" type="password" autoComplete="new-password" minLength={8} required value={password} onChange={event => setPassword(event.target.value)} /><label className="form-label" htmlFor="confirm-password">Confirm password</label><input id="confirm-password" className="form-control mb-3" type="password" autoComplete="new-password" minLength={8} required value={confirmPassword} onChange={event => setConfirmPassword(event.target.value)} /><button className="btn btn-success" disabled={busy}>{busy ? 'Saving…' : 'Save password and continue'}</button></form></div></main>
  return <main className="container py-5"><div className="alert alert-warning" role="alert"><h1 className="h4">Secure account link unavailable</h1><p>The link may have expired or already been used. Ask the Aqua Gambia administrator to send a new staff invitation or password reset.</p><a className="btn btn-success" href="/farm">Continue to farm sign in</a></div></main>
}
