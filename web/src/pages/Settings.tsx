import { api } from '../api'
import { act, useStore } from '../store'
import { Icon } from '../components/Icon'
import { EditableText } from '../components/ui'
import type { ModelRoute, Settings as S } from '../types'

/** Settings without voice: models, personality, notifications, workspace and trust, MCP. */
export function Settings() {
  const state = useStore(s => s.state)!
  const meta = useStore(s => s.meta)
  const s = state.settings
  const save = (patch: Partial<S>) => act(() => api.put('/api/settings', { ...s, ...patch }))
  const route = (role: string): ModelRoute => s.routing.routes[role] ?? { provider: 'claude-subscription', model: 'claude-haiku-5-5' }
  const setRoute = (role: string, r: ModelRoute) => save({ routing: { routes: { ...s.routing.routes, [role]: r } } })
  const providerChange = (role: string, provider: string) => {
    const r = { ...route(role), provider }
    if (provider === 'ollama' && r.model.startsWith('claude')) r.model = state.ollamaModels[0] ?? ''
    if (provider !== 'ollama' && !r.model.startsWith('claude')) r.model = 'claude-sonnet-5-5'
    r.thinking = provider === 'ollama' ? (role === 'conversation' ? false : undefined) : undefined
    setRoute(role, r)
  }

  return (
    <div className="page" style={{ maxWidth: 820 }}>
      <h1>Settings</h1>

      <section className="card col">
        <h2>Models by role</h2>
        {meta?.agentRoles.map(r => {
          const rt = route(r.id)
          const choices = rt.provider === 'ollama' ? state.ollamaModels : meta.claudeModels
          return (
            <div key={r.id} className="row wrap">
              <b style={{ width: 120 }}>{r.title}</b>
              <select className="select" style={{ width: 190 }} value={rt.provider} onChange={e => providerChange(r.id, e.target.value)}>
                <option value="claude-subscription">Claude (subscription)</option><option value="ollama">Ollama (local)</option></select>
              <select className="select grow" value={rt.model} onChange={e => setRoute(r.id, { ...rt, model: e.target.value })}>
                {!choices.includes(rt.model) && <option value={rt.model}>{rt.model || '—'}</option>}
                {choices.map(m => <option key={m} value={m}>{m}</option>)}</select>
              {rt.provider === 'ollama' && <label className="check small"><input type="checkbox" checked={rt.thinking ?? true}
                onChange={e => setRoute(r.id, { ...rt, thinking: e.target.checked })} /> Think</label>}
            </div>)
        })}
        <div className="row wrap">
          <button className="btn" onClick={() => act(() => api.post('/api/settings/local-models'))}>Use local models only</button>
          <button className="btn" onClick={() => save({ routing: { routes: { conversation: { provider: 'claude-subscription', model: 'claude-haiku-5-5' } } } })}>Use Claude defaults</button>
        </div>
        <label className="field"><span>Ollama address</span>
          <div className="row"><EditableText value={s.ollamaURL} onSave={v => save({ ollamaURL: v })} />
            <button className="btn" onClick={() => act(() => api.post('/api/settings/ollama/refresh'))}><Icon name="refresh" size={14} /> Refresh local models</button></div></label>
        <div className="tiny muted">{state.ollamaModels.length ? `Local models: ${state.ollamaModels.join(', ')}` : 'No local models found.'}</div>
      </section>

      <section className="card col">
        <h2>Personality</h2>
        <div className="row">
          <label className="field grow"><span>Style</span>
            <select className="select" value={s.style} onChange={e => save({ style: e.target.value })}>
              {['formal', 'friendly'].map(v => <option key={v} value={v}>{v[0].toUpperCase() + v.slice(1)}</option>)}</select></label>
          <label className="field grow"><span>Answer detail</span>
            <select className="select" value={s.verbosity} onChange={e => save({ verbosity: e.target.value })}>
              {['brief', 'normal', 'detailed'].map(v => <option key={v} value={v}>{v[0].toUpperCase() + v.slice(1)}</option>)}</select></label>
        </div>
      </section>

      <section className="card col">
        <h2>Notifications</h2>
        <label className="check"><input type="checkbox" checked={s.soundsEnabled} onChange={e => save({ soundsEnabled: e.target.checked })} /> Sounds</label>
        <label className="check"><input type="checkbox" checked={s.soundOnNeedsInput} onChange={e => save({ soundOnNeedsInput: e.target.checked })} /> Chime when Damson needs your input or approval</label>
        <div className="tiny muted">The Mac app also shows a notification when an approval is waiting.</div>
      </section>

      <section className="card col">
        <h2>Workspace and trust</h2>
        <label className="field"><span>Workspace folder (new projects are created here)</span>
          <div className="row"><EditableText value={s.workspacePath} placeholder="~/Projects" onSave={v => save({ workspacePath: v })} />
            <button className="btn" onClick={() => act(() => api.post('/api/mac/choose-workspace'))}>Choose on Mac…</button></div></label>
        <label className="field"><span>Trust</span>
          <select className="select" value={s.trustLevel} onChange={e => save({ trustLevel: e.target.value })}>
            <option value="ask">Ask for every change</option><option value="workspace">Trusted workspace</option><option value="full">Full trust</option></select></label>
      </section>

      <section className="card col">
        <h2>MCP tools</h2>
        <div className="row"><button className="btn" onClick={() => act(() => api.post('/api/mcp/reload'))}><Icon name="refresh" size={14} /> Reload MCP servers</button>
          <span className="tiny muted">Config file: ~/Library/Application Support/Damson/mcp.json</span></div>
        {state.mcpLog.length > 0 && <div className="log mono">{state.mcpLog.map((l, i) => <div key={i}>{l}</div>)}</div>}
      </section>
    </div>
  )
}
