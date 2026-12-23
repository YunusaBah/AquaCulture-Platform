import { useCallback, useMemo, useState } from 'react'
import { ToastContext } from './toast-context.js'
import './ToastProvider.css'

const durations = { success: 4500, error: 7000, warning: 6000, info: 4500, network: 7000, validation: 7000, authentication: 7000 }
function safeMessage(error, fallback = 'The request could not be completed.') {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return 'No internet connection. Your information has not been submitted.'
  const message = typeof error === 'string' ? error : error?.message
  if (!message || /stack|\.js:\d+| at .*\(/i.test(message)) return fallback
  return message.slice(0, 240)
}

export function ToastProvider({ children }) {
  const [items, setItems] = useState([])
  const dismiss = useCallback(id => setItems(current => current.filter(item => item.id !== id)), [])
  const notify = useCallback((message, type = 'info') => {
    const text = safeMessage(message)
    const key = `${type}:${text}`
    let id
    setItems(current => {
      if (current.some(item => item.key === key)) return current
      id = crypto.randomUUID()
      return [...current.slice(-3), { id, key, message: text, type }]
    })
    if (id) window.setTimeout(() => dismiss(id), durations[type] || durations.info)
  }, [dismiss])
  const value = useMemo(() => ({ notify, dismiss }), [notify, dismiss])
  return <ToastContext.Provider value={value}>{children}<div className="app-toasts" aria-label="Notifications">{items.map(item => <div className={`app-toast app-toast-${item.type}`} key={item.id} role={['error','network','validation','authentication'].includes(item.type) ? 'alert' : 'status'} aria-live={['error','network','validation','authentication'].includes(item.type) ? 'assertive' : 'polite'}><span>{item.message}</span><button type="button" onClick={() => dismiss(item.id)} aria-label="Dismiss notification">×</button></div>)}</div></ToastContext.Provider>
}
