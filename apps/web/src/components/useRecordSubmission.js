import { useCallback, useRef, useState } from 'react'

/** Shared no-refresh submission flow for future record forms. */
export function useRecordSubmission({ save, refresh, notify }) {
  const [submitting, setSubmitting] = useState(false)
  const active = useRef(false)
  const submit = useCallback(async (event, { successMessage, readValues, reset } = {}) => {
    event.preventDefault()
    if (active.current) return false
    active.current = true
    setSubmitting(true)
    try {
      const values = readValues ? readValues(event.currentTarget) : Object.fromEntries(new FormData(event.currentTarget))
      await save(values)
      reset?.(event.currentTarget)
      await refresh?.()
      notify?.(successMessage || 'Saved successfully.', 'success')
      return true
    } catch (error) {
      notify?.(error, 'error')
      return false
    } finally {
      active.current = false
      setSubmitting(false)
    }
  }, [notify, refresh, save])
  return { submitting, submit }
}
