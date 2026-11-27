import { useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { navigate } from '../../router'
import { Icon } from '../../components/Icon'
import { Confirm } from '../../components/ui'
import { PersonDialog } from './PersonDialog'
import type { Person } from '../../types'

const STANDARD = ['Business Analysis', 'Design', 'Development', 'Test', 'Platform', 'Deployment']

/** The agent pool: grouped by capability, standard groups first. */
export function Agents() {
  const state = useStore(s => s.state)!
  const [editing, setEditing] = useState<Person | 'new' | null>(null)
  const [deleting, setDeleting] = useState<Person | null>(null)
  const people = state.company.teams.flatMap(t => t.members)
  const groups = new Map<string, Person[]>()
  for (const p of people) {
    const c = state.company.capabilities[p.id] ?? 'General'
    groups.set(c, [...(groups.get(c) ?? []), p])
  }
  const ordered = [...groups.entries()].sort(([a], [b]) => {
    const ia = STANDARD.indexOf(a), ib = STANDARD.indexOf(b)
    return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib) || a.localeCompare(b)
  })
  const usedIn = (id: string) => state.projects.filter(p => Object.values(p.stepInfo).some(i => i.crew.includes(id)))

  return (
    <div className="page" style={{ maxWidth: 1100 }}>
      <div className="row">
        <h1 className="grow">Agents <span className="muted small">{people.length} in the pool</span></h1>
        <button className="btn" onClick={() => act(() => api.post('/api/company/standard-agents'))}>Add standard agents</button>
        <button className="btn primary" onClick={() => setEditing('new')}><Icon name="plus" /> Add agent</button>
      </div>
      {people.length === 0 && <div className="card empty">No agents yet. Add the standard agents to get a team for every step of the delivery process.</div>}
      {ordered.map(([cap, list]) => (
        <section key={cap} className="col">
          <h2>{cap} <span className="muted small">· {list.length}</span></h2>
          <div className="card list" style={{ padding: '2px 14px' }}>
            {list.map(p => {
              const used = usedIn(p.id)
              return (
                <div key={p.id} className="item" style={{ alignItems: 'center' }}>
                  <div className="avatar small" style={{ width: 32, height: 32, borderRadius: '50%', background: 'var(--green)', color: 'var(--card)', display: 'grid', placeItems: 'center', fontWeight: 700, fontSize: 12 }}>
                    {p.name.split(/\s+/).map(w => w[0]).join('').slice(0, 2).toUpperCase()}</div>
                  <div className="grow">
                    <b>{p.name}</b> <span className="muted small">· {p.role}</span>
                    <div className="tiny muted">{p.model ?? 'Default model'} · {p.skills.length} skills · {used.length ? `Used in ${used.map(x => x.name).join(', ')}` : 'Not used in a project'}</div>
                  </div>
                  <button className="btn small" onClick={() => { navigate('/office') }} title="Chat in the Office"><Icon name="chat" size={14} /></button>
                  <button className="btn small" onClick={() => act(() => api.del(`/api/people/${p.id}/chat`))}>Clear chat</button>
                  <button className="btn small" onClick={() => setEditing(p)}><Icon name="pencil" size={14} /> Edit</button>
                  <button className="btn small danger" onClick={() => setDeleting(p)}><Icon name="trash" size={14} /></button>
                </div>)
            })}
          </div>
        </section>))}
      {editing && <PersonDialog person={editing === 'new' ? undefined : editing} onClose={() => setEditing(null)} />}
      {deleting && <Confirm title={`Delete ${deleting.name}?`} danger action="Delete agent" message="Their chat history is removed too. This cannot be undone."
        onClose={() => setDeleting(null)} onConfirm={() => act(() => api.del(`/api/people/${deleting.id}`))} />}
    </div>
  )
}
