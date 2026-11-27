import { create } from 'zustand'
import { api, ApiError, setSignedOutHandler, token } from './api'
import { applyEvent } from './events'
import type { Meta, ServerEvent, State } from './types'

export type Connection = 'connecting' | 'live' | 'reconnecting' | 'signedOut'

interface Store {
  state: State | null
  meta: Meta | null
  connection: Connection
  /** A short message shown at the bottom (errors from the server, confirmations). */
  toast: string | null
  showToast: (text: string) => void
  start: () => void
}

export const useStore = create<Store>((set, get) => {
  let socket: WebSocket | null = null
  let retry = 0

  const signedOut = () => { socket?.close(); socket = null; set({ connection: 'signedOut' }) }
  setSignedOutHandler(signedOut)

  async function load() {
    const [state, meta] = await Promise.all([api.get<State>('/api/state'), api.get<Meta>('/api/meta')])
    set({ state, meta })
  }

  function connect() {
    const t = token()
    if (!t) { signedOut(); return }
    const ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/api/events`, ['damson', `auth.${t}`])
    socket = ws
    ws.onmessage = ev => {
      const e = JSON.parse(ev.data) as ServerEvent
      if (e.type === 'hello') {
        // (Re)connected: reload everything so nothing missed while away stays stale.
        retry = 0
        load().then(() => set({ connection: 'live' })).catch(err => {
          if (!(err instanceof ApiError && err.status === 401)) set({ connection: 'reconnecting' })
        })
        return
      }
      const s = get().state
      if (s) set({ state: applyEvent(s, e) })
    }
    ws.onclose = () => {
      if (socket !== ws || get().connection === 'signedOut') return
      set({ connection: 'reconnecting' })
      // A refused upgrade (reset token) looks like a close: check whether we are still signed in.
      api.get('/api/meta').catch(() => {})
      const delay = Math.min(5000, 500 * 2 ** retry++)
      setTimeout(() => { if (get().connection !== 'signedOut') connect() }, delay)
    }
  }

  return {
    state: null,
    meta: null,
    connection: 'connecting',
    toast: null,
    showToast: text => {
      set({ toast: text })
      setTimeout(() => { if (get().toast === text) set({ toast: null }) }, 5000)
    },
    start: () => {
      if (!token()) { set({ connection: 'signedOut' }); return }
      connect()
    },
  }
})

/** Runs an API call; a refusal (e.g. 409 while running) is shown as a toast. Returns undefined on failure. */
export async function act<T>(f: () => Promise<T>): Promise<T | undefined> {
  try {
    return await f()
  } catch (e) {
    if (!(e instanceof ApiError && e.status === 401)) useStore.getState().showToast(e instanceof Error ? e.message : String(e))
    return undefined
  }
}
