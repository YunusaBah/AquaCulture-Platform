const assertiveTypes = new Set(['error', 'network', 'validation', 'authentication'])

export function toastAccessibility(type) {
  const assertive = assertiveTypes.has(type)
  return { role: assertive ? 'alert' : 'status', 'aria-live': assertive ? 'assertive' : 'polite' }
}
