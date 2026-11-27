import { api } from '../api'
import { act, useStore } from '../store'
import { navigate } from '../router'
import { Icon } from './Icon'

/** Tool approvals (an agent wants to change something) and process gates waiting for the user. */
export function Banners() {
  const state = useStore(s => s.state)!
  const gates = state.projects.flatMap(p => p.steps.filter(s => s.status === 'waiting').map(s => ({ p, s })))
  const decide = (id: string, decision: string) => act(() => api.post(`/api/approvals/${id}`, { decision }))
  if (!state.approvals.length && !gates.length && !state.notice) return null
  return (
    <div className="top-banners">
      {state.approvals.map(a => (
        <div key={a.id} className="banner" role="alert">
          <Icon name="shield" />
          <div className="grow">
            <b>Approval needed</b> <span className="muted small">· {a.tool}</span>
            <div className="mono" style={{ wordBreak: 'break-all' }}>{a.summary}</div>
          </div>
          <button className="btn primary" onClick={() => decide(a.id, 'approveOnce')}>Approve once</button>
          <button className="btn" onClick={() => decide(a.id, 'approveForTask')}>Approve for this task</button>
          <button className="btn danger" onClick={() => decide(a.id, 'deny')}>Deny</button>
        </div>
      ))}
      {gates.map(({ p, s }) => (
        <div key={p.id + s.id} className="banner">
          <Icon name="hand" />
          <div className="grow"><b>Approval needed</b> <span className="muted">· {p.name} · {p.stepInfo[s.id]?.title ?? s.id}</span></div>
          <button className="btn" onClick={() => navigate(`/projects/${p.id}/progress`)}>Open project</button>
        </div>
      ))}
      {state.notice && <div className="banner"><Icon name="sparkles" /><div className="grow">{state.notice}</div></div>}
    </div>
  )
}
