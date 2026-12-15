import { useState } from 'react'
import { api } from '../../api'
import { act } from '../../store'
import { Icon } from '../../components/Icon'
import { Modal } from '../../components/ui'
import { AddTaskForm, ReturnedBadge } from './Backlog'
import type { BacklogTask, BoardColumn, Project } from '../../types'
import './sprints.css'

const COLUMNS: [BoardColumn, string][] = [['backlog', 'Backlog'], ['todo', 'To do'], ['inProgress', 'In progress'], ['testing', 'Testing'], ['done', 'Done']]

/** The number the next sprint will get. */
export const nextSprintNumber = (p: Project) => Math.max(0, ...p.sprints.map(s => s.number)) + 1

/** The next sprint in words, e.g. "Sprint 2 of 3 · 5 tasks" or "Sprint 4 (plan: 3) · 2 tasks". */
export function nextSprintLabel(p: Project): string {
  const n = nextSprintNumber(p)
  const plan = n <= p.plannedSprints ? `of ${p.plannedSprints}` : `(plan: ${p.plannedSprints})`
  return `Sprint ${n} ${plan} · ${p.nextSprintSize} task${p.nextSprintSize === 1 ? '' : 's'}`
}

/** What the team is doing, in words. */
export function teamLabel(p: Project): string {
  switch (p.team) {
    case 'ready': return `Ready: ${nextSprintLabel(p)}. Add tasks if you like, then start it.`
    case 'notStarted': return 'Not started'
    case 'kickoff': return 'Kickoff: turning the brief into a backlog'
    case 'paused': return 'Paused'
    case 'idle': return 'Idle: the backlog is empty'
    case 'running': return p.steps.some(s => s.status === 'waiting') ? 'Waiting for your approval' : 'Running'
  }
}

export function Board({ project: p }: { project: Project }) {
  const [adding, setAdding] = useState(false)
  const [open, setOpen] = useState<BacklogTask | null>(null)
  const task = (id: string) => p.tasks.find(t => t.id === id)
  const active = p.activeSteps.map(id => p.steps.find(s => s.id === id)).filter(s => !!s)
  const agent = active.find(s => s!.status === 'running')?.agentName

  return (
    <div className="col" style={{ gap: 12 }}>
      <div className="row board-head">
        <span className={`dot ${p.team === 'running' || p.team === 'kickoff' ? (p.running ? 'running' : 'waiting') : p.team === 'paused' ? 'failed' : p.team === 'ready' ? 'waiting' : ''}`} />
        <b>{p.sprint ? `Sprint ${p.sprint}` : 'No sprint open'}</b>
        <span>· {teamLabel(p)}</span>
        {active.length > 0 && <span className="muted">· {active.map(s => p.stepInfo[s!.id]?.title ?? s!.id).join(', ')}</span>}
        <span className="spacer" />
        {(p.team === 'running' || p.team === 'kickoff') && <button className="btn" onClick={() => act(() => api.post(`/api/projects/${p.id}/pause`))}><Icon name="pause" /> Pause</button>}
        {p.team === 'ready' && !p.running && <button className="btn primary" onClick={() => act(() => api.post(`/api/projects/${p.id}/start`))}><Icon name="play" /> Start sprint {nextSprintNumber(p)}</button>}
        {p.team === 'paused' && !p.running && <button className="btn primary" onClick={() => act(() => api.post(`/api/projects/${p.id}/resume`))}><Icon name="play" /> Resume</button>}
      </div>
      {p.team === 'paused' && p.pauseReason && <div className="banner"><Icon name="hand" /><div className="grow">{p.pauseReason}</div></div>}
      <div className="board">
        {COLUMNS.map(([col, label]) => {
          const ids = p.board[col] ?? []
          return (
            <div key={col} className={`board-col col-${col}`}>
              <div className="board-col-head row">
                <span className="grow">{label}</span><span className="muted small">{ids.length}</span>
                {col === 'backlog' && <button className="btn icon ghost" title="Add a task" onClick={() => setAdding(true)}><Icon name="plus" /></button>}
              </div>
              <div className="board-cards">
                {ids.map(id => task(id)).filter((t): t is BacklogTask => !!t).map((t, i) => {
                  const next = col === 'backlog' && !p.sprint && i < p.nextSprintSize
                  return (
                  <button key={t.id} className={`board-card${next ? ' next' : ''}`} onClick={() => setOpen(t)}>
                    <div className="row small"><span className="mono muted">{t.id}</span><span className="spacer" />
                      {next && <span className="tag next-tag">Next sprint</span>}<ReturnedBadge task={t} /></div>
                    <div className="board-card-title">{t.title}</div>
                    {(col === 'inProgress' || col === 'testing') && agent && <div className="tiny muted">{agent}</div>}
                    {col === 'done' && t.sprint !== undefined && <div className="tiny muted">Sprint {t.sprint}</div>}
                  </button>
                  )
                })}
              </div>
            </div>
          )
        })}
      </div>
      {adding && <Modal title="Add a task" onClose={() => setAdding(false)}><AddTaskForm project={p} autoFocus onDone={() => setAdding(false)} /></Modal>}
      {open && <Modal title={`${open.id} ${open.title}`} onClose={() => setOpen(null)}>
        <div className="col">
          {open.description ? <div className="prose small" style={{ whiteSpace: 'pre-wrap' }}>{open.description}</div> : <div className="muted small">No details.</div>}
          {open.returnReason && <div className="small"><b>Last returned:</b> {open.returnReason}</div>}
          {open.history.length > 0 && <div className="col small"><div className="section-label">History</div>{open.history.map((h, i) => <div key={i}>{h}</div>)}</div>}
        </div>
      </Modal>}
    </div>
  )
}
