import { useState } from 'react'
import { useStore } from '../store'
import { navigate } from '../router'
import { Icon } from './Icon'
import { NewProjectDialog } from '../pages/projects/NewProjectDialog'
import type { Project } from '../types'

export function projectStatus(p: Project): { dot: string; label: string } {
  if (p.running) return { dot: 'running', label: 'Running' }
  if (p.steps.some(s => s.status === 'waiting')) return { dot: 'waiting', label: 'Waiting for you' }
  if (p.steps.some(s => s.status === 'failed' || s.status === 'rejected')) return { dot: 'failed', label: 'Stopped' }
  if (p.finished) return { dot: 'done', label: 'Finished' }
  if (p.steps.every(s => s.status === 'pending')) return { dot: '', label: 'Not started' }
  return { dot: '', label: 'Paused' }
}

export function Sidebar({ path }: { path: string }) {
  const state = useStore(s => s.state)!
  const [creating, setCreating] = useState(false)
  const people = state.company.teams.reduce((n, t) => n + t.members.length, 0)
  const item = (to: string, icon: string, label: string, count?: number) => (
    <button className={`nav${path.startsWith(to) && (to !== '/projects' || path === '/projects') ? ' active' : ''}`} onClick={() => navigate(to)}>
      <Icon name={icon} /> {label}{count !== undefined && <span className="count">{count}</span>}
    </button>
  )
  return (
    <nav className="sidebar">
      <div className="brand"><Icon name="leaf" size={20} /> Damson</div>
      {item('/office', 'office', 'Office')}
      {item('/projects', 'projects', 'Projects', state.projects.length)}
      {state.projects.map(p => {
        const st = projectStatus(p)
        return (
          <button key={p.id} className={`nav nav-sub${path.startsWith(`/projects/${p.id}`) ? ' active' : ''}`} title={st.label}
                  onClick={() => navigate(`/projects/${p.id}/overview`)}>
            <span className={`dot ${st.dot}`} /> <span className="grow" style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{p.name}</span>
          </button>
        )
      })}
      <button className="nav nav-sub muted" onClick={() => setCreating(true)}><Icon name="plus" size={14} /> New project</button>
      {item('/agents', 'agents', 'Agents', people)}
      {item('/settings', 'settings', 'Settings')}
      <div className="spacer" />
      <div className="tiny muted" style={{ padding: '8px 10px' }}>Runs on this Mac · {location.host}</div>
      {creating && <NewProjectDialog onClose={() => setCreating(false)} />}
    </nav>
  )
}
