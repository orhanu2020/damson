// REST calls to the Damson app. The token comes from the sign-in link (see index.html) and is kept in localStorage,
// which belongs to this port only. It is never put in a cookie or a URL.

export class ApiError extends Error {
  constructor(public status: number, message: string) { super(message) }
}

export const token = (): string | null => {
  try { return localStorage.getItem('damson.token') } catch { return null }
}

let onSignedOut: () => void = () => {}
export const setSignedOutHandler = (f: () => void) => { onSignedOut = f }

async function call<T>(method: string, path: string, body?: unknown): Promise<T> {
  const headers: Record<string, string> = {}
  const t = token()
  if (t) headers.Authorization = `Bearer ${t}`
  if (body !== undefined) headers['Content-Type'] = 'application/json'
  const res = await fetch(path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) })
  if (res.status === 401) { onSignedOut(); throw new ApiError(401, 'Open Damson from the menu bar to sign in.') }
  const text = await res.text()
  const data = text ? JSON.parse(text) : undefined
  if (!res.ok) throw new ApiError(res.status, data?.error ?? `${res.status} ${res.statusText}`)
  return (data ?? null) as T // null, not undefined: undefined means the call failed (see act)
}

export const api = {
  get: <T>(path: string) => call<T>('GET', path),
  post: <T>(path: string, body: unknown = {}) => call<T>('POST', path, body),
  put: <T>(path: string, body: unknown) => call<T>('PUT', path, body),
  patch: <T>(path: string, body: unknown) => call<T>('PATCH', path, body),
  del: <T>(path: string) => call<T>('DELETE', path),
}

/** A project file as a blob URL (files need the token, so plain <img src> cannot load them). */
export async function fileURL(projectID: string, path: string): Promise<string> {
  const t = token()
  const res = await fetch(`/api/projects/${projectID}/files/${path.split('/').map(encodeURIComponent).join('/')}`, {
    headers: t ? { Authorization: `Bearer ${t}` } : {},
  })
  if (!res.ok) throw new ApiError(res.status, 'Could not load the file.')
  return URL.createObjectURL(await res.blob())
}

export async function fileText(projectID: string, path: string): Promise<string> {
  const t = token()
  const res = await fetch(`/api/projects/${projectID}/files/${path.split('/').map(encodeURIComponent).join('/')}`, {
    headers: t ? { Authorization: `Bearer ${t}` } : {},
  })
  if (!res.ok) throw new ApiError(res.status, 'Could not load the file.')
  return res.text()
}

/** Reads files (pictures) as base64 without the data: prefix. */
export function toBase64(file: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onload = () => resolve(String(r.result).split(',')[1] ?? '')
    r.onerror = () => reject(r.error)
    r.readAsDataURL(file)
  })
}
