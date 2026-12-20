import { useEffect, useState } from 'react'

export function useSupabaseSession(client) {
  const [state, setState] = useState({ session: null, loading: Boolean(client) })

  useEffect(() => {
    if (!client) {
      return undefined
    }

    let active = true
    let receivedAuthEvent = false
    const { data } = client.auth.onAuthStateChange((_event, session) => {
      receivedAuthEvent = true
      if (active) setState({ session, loading: false })
    })

    client.auth.getSession().then(({ data: sessionData }) => {
      if (active && !receivedAuthEvent) setState({ session: sessionData.session, loading: false })
    }).catch(() => {
      if (active && !receivedAuthEvent) setState({ session: null, loading: false })
    })

    return () => {
      active = false
      data.subscription.unsubscribe()
    }
  }, [client])

  return state
}
