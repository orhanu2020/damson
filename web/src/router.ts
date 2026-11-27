import { useEffect, useState } from 'react'

/** The current path, kept in sync with the address bar. */
export function usePath(): string {
  const [path, setPath] = useState(location.pathname)
  useEffect(() => {
    const on = () => setPath(location.pathname)
    window.addEventListener('popstate', on)
    window.addEventListener('damson:navigate', on)
    return () => { window.removeEventListener('popstate', on); window.removeEventListener('damson:navigate', on) }
  }, [])
  return path
}

export function navigate(to: string) {
  if (to === location.pathname) return
  history.pushState(null, '', to)
  window.dispatchEvent(new Event('damson:navigate'))
}
