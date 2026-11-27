import { useState } from 'react'
import { useStore } from '../../store'
import { navigate } from '../../router'
import { Icon } from '../../components/Icon'
import { projectStatus } from '../../components/Sidebar'
import { NewProjectDialog } from './NewProjectDialog'

export function ProjectsHome() {
  const state = useStore(s => s.state)!
  const [creating, setCreating] = useState(false)
  return (
    <div className="page">
      <div className="row"><h1 className="grow">Projects</h1>
        <button className="btn primary" onClick={() => setCreating(true)}><Icon name="plus" /> New project</button></div>
      {state.projects.length === 0
        ? <div className="card empty">No projects yet. Create one to describe what you need; agents take it from requirements to deployment.</div>
        : <div className="card list">{state.projects.map(p => {
            const st = projectStatus(p)
            const done = p.steps.filter(s => s.status === 'done' || s.status === 'skipped').length
            return (
              <div key={p.id} className="item" style={{ cursor: 'pointer', alignItems: 'center' }} onClick={() => navigate(`/projects/${p.id}/overview`)}>
                <span className={`dot ${st.dot}`} />
                <div className="grow"><b>{p.name}</b><div className="muted small" style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{p.brief}</div></div>
                <span className="pill">{st.label}</span><span className="muted small">{done}/{p.steps.length} steps</span>
              </div>)
          })}</div>}
      {creating && <NewProjectDialog onClose={() => setCreating(false)} />}
    </div>
  )
}
