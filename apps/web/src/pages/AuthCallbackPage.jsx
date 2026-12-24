import { useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { supabase } from '../lib/supabase.js'
import { useSupabaseSession } from '../lib/use-supabase-session.js'

export default function AuthCallbackPage() {
  const { session, loading } = useSupabaseSession(supabase)
  const navigate = useNavigate()
  const location = useLocation()
  const next = new URLSearchParams(location.search).get('next')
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
      setError(updateError.message || 'Your password could not be saved. Request a fresh password setup link from the farm sign-in page if this link has expired.')
    } finally { setBusy(false) }
  }
  if (!supabase) return <main className="container py-5"><div className="alert alert-danger" role="alert">Account activation is not configured. Contact the platform team.</div></main>
  if (loading) return <main className="container py-5" role="status">Completing your invitation…</main>
  if (next && session?.user?.email_confirmed_at) return <main className="container py-5 text-center"><div className="alert alert-success" role="status"><h1 className="h4">Email verified</h1><p>Your customer account is ready. Continue to checkout.</p><button className="btn btn-success" onClick={() => navigate(next, { replace: true })}>Continue</button></div></main>
  if (session) return <main className="container py-5"><div className="mx-auto" style={{ maxWidth: 480 }}><h1 className="h3">Activate your farm account</h1><p className="text-secondary">Choose a password to activate your farm account or finish a secure password reset.</p>{error && <div className="alert alert-danger" role="alert">{error}</div>}<form onSubmit={activate}><label className="form-label" htmlFor="invite-password">New password</label><input id="invite-password" className="form-control mb-3" type="password" autoComplete="new-password" minLength={8} required value={password} onChange={event => setPassword(event.target.value)} /><label className="form-label" htmlFor="invite-password-confirm">Confirm password</label><input id="invite-password-confirm" className="form-control mb-3" type="password" autoComplete="new-password" minLength={8} required value={confirmPassword} onChange={event => setConfirmPassword(event.target.value)} /><button className="btn btn-success" disabled={busy}>{busy ? 'Activating…' : 'Set password and continue'}</button></form></div></main>
  return <main className="container py-5"><div className="alert alert-warning" role="alert"><h1 className="h4">{next?'Verification link expired or already used':'Invitation link could not be completed'}</h1><p>{next?'The link may have expired or already confirmed your email. Try signing in; if your email is still unverified, request a new verification email.':'Open the newest secure invitation or password setup email. If the link has expired, return to farm sign-in and request another password setup link.'}</p><a className="btn btn-success" href={next?'/marketplace/account':'/farm'}>{next?'Back to customer login':'Continue to farm sign in'}</a></div></main>
}
