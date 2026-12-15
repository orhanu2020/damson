import { useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { navigate } from '../../router'
import { Icon } from '../../components/Icon'
import { Confirm, Modal } from '../../components/ui'
import { ModeMenu } from './ModeMenu'
import { Overview } from './Overview'
import { Progress } from './Progress'
import { Documents } from './Documents'
import { Board, nextSprintNumber, teamLabel } from './Board'
import { Backlog } from './Backlog'
import { ProcessEditor } from './process/ProcessEditor'
import type { Project } from '../../types'

const TABS = [['overview', 'Overview'], ['board', 'Board'], ['backlog', 'Backlog'], ['process', 'Process'], ['progress', 'Progress'], ['documents', 'Documents']] as const

export function ProjectPage({ id, tab }: { id: string; tab: string }) {
  const project = useStore(s => s.state!.projects.find(p => p.id === id))
  if (!project) return <div className="page"><div className="card empty">This project no longer exists.</div></div>
  return <ProjectView project={project} tab={tab} />
}

function ProjectView({ project: p, tab }: { project: Project; tab: string }) {
  const meta = useStore(s => s.meta)
  const [renaming, setRenaming] = useState(false)
  const [deleting, setDeleting] = useState(false)
  const missing = p.missingRoles.map(r => meta?.roles.find(x => x.id === r)?.title ?? r)
  const go = (t: string) => navigate(`/projects/${p.id}/${t}`)
  const post = (path: string) => act(() => api.post(`/api/projects/${p.id}/${path}`))
  const start = async () => { if (await post('start')) go('board') }

  return (
    <div className="page" style={tab === 'process' ? { height: '100%', paddingBottom: 12 } : undefined}>
      <div className="col" style={{ gap: 4 }}>
        <div className="row">
          <h1>{p.name}</h1>
          <button className="btn icon ghost" title="Rename the project" onClick={() => setRenaming(true)}><Icon name="pencil" /></button>
          <span className="spacer" />
          {p.team === 'notStarted' && <button className="btn primary" disabled={missing.length > 0 || p.steps.length === 0} onClick={start}>
            <Icon name="play" /> Start</button>}
          {(p.team === 'running' || p.team === 'kickoff') && <button className="btn" title="The team finishes the step it is on, then stops" onClick={() => post('pause')}><Icon name="pause" /> Pause</button>}
          {p.running && <button className="btn" title="Stop now: the step that is running is interrupted" onClick={() => post('stop')}><Icon name="stop" /> Stop</button>}
          {p.team === 'paused' && !p.running && <button className="btn primary" onClick={() => post('resume')}><Icon name="play" /> Resume</button>}
          {p.team === 'ready' && !p.running && <button className="btn primary" title={teamLabel(p)} onClick={start}><Icon name="play" /> Start sprint {nextSprintNumber(p)}</button>}
          {p.team === 'idle' && <span className="muted small">Idle: add tasks to continue</span>}
          <ModeMenu project={p} />
          <button className="btn icon" title="Show the project folder in Finder" onClick={() => act(() => api.post('/api/mac/reveal', { projectID: p.id }))}><Icon name="folder" /></button>
          <button className="btn icon danger" title="Delete from the list" disabled={p.running} onClick={() => setDeleting(true)}><Icon name="trash" /></button>
        </div>
        <div className="tiny muted mono">{p.folder}</div>
      </div>
      {missing.length > 0 && (
        <div className="banner">
          <Icon name="agents" />
          <div className="grow">No agent can do these steps yet: {missing.join(', ')}. Choose agents in the Process tab or add agents with that capability.</div>
          <button className="btn" onClick={() => act(() => api.post('/api/company/standard-agents'))}>Add standard agents</button>
        </div>
      )}
      <div><div className="tabs">{TABS.map(([k, label]) => (
        <button key={k} className={`tab${tab === k ? ' active' : ''}`} onClick={() => go(k)}>{label}</button>))}</div></div>
      {p.team === 'paused' && p.pauseReason && tab !== 'board' && (
        <div className="banner"><Icon name="hand" /><div className="grow">Paused: {p.pauseReason}</div></div>
      )}
      {tab === 'process' ? <ProcessEditor project={p} />
        : tab === 'board' ? <Board project={p} />
        : tab === 'backlog' ? <Backlog project={p} />
        : tab === 'progress' ? <Progress project={p} />
        : tab === 'documents' ? <Documents project={p} />
        : <Overview project={p} />}
      {renaming && <RenameDialog project={p} onClose={() => setRenaming(false)} />}
      {deleting && <Confirm title={`Delete project ${p.name}?`} message="It is removed from the list. The files stay on disk." action="Delete from list" danger
        onClose={() => setDeleting(false)} onConfirm={async () => { if (await act(() => api.del(`/api/projects/${p.id}`)) !== undefined) navigate('/projects') }} />}
    </div>
  )
}

function RenameDialog({ project, onClose }: { project: Project; onClose: () => void }) {
  const [name, setName] = useState(project.name)
  const save = async () => { if (await act(() => api.patch(`/api/projects/${project.id}`, { name }))) onClose() }
  return (
    <Modal title="Rename project" onClose={onClose} footer={<>
      <button className="btn" onClick={onClose}>Cancel</button>
      <button className="btn primary" disabled={!name.trim()} onClick={save}>Rename</button></>}>
      <input className="input" value={name} onChange={e => setName(e.target.value)} autoFocus onFocus={e => e.target.select()} onKeyDown={e => { if (e.key === 'Enter' && name.trim()) save() }} />
      <div className="muted small">Only the name changes. The project folder keeps its name on disk.</div>
    </Modal>
  )
}
