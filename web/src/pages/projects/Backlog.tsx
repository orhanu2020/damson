import { useRef, useState } from 'react'
import { api } from '../../api'
import { act } from '../../store'
import { navigate } from '../../router'
import { Icon } from '../../components/Icon'
import { EditableText } from '../../components/ui'
import type { BacklogTask, Project } from '../../types'
import { nextSprintLabel } from './Board'
import './sprints.css'

/** "Finish in N sprints": the field can be cleared while typing; it saves a whole number from 1 to 50. */
function PlannedSprints({ project: p }: { project: Project }) {
  const [text, setText] = useState<string | null>(null)
  const save = () => {
    const n = Number(text)
    if (text !== null && Number.isInteger(n) && n >= 1 && n <= 50 && n !== p.plannedSprints) act(() => api.patch(`/api/projects/${p.id}`, { plannedSprints: n }))
    setText(null)
  }
  return (
    <label className="row small muted sprint-size-label" title="The backlog is shared over this many sprints">Finish in
      <input className="input sprint-size" type="number" min={1} max={50} value={text ?? String(p.plannedSprints)}
        onChange={e => setText(e.target.value)} onBlur={save} onKeyDown={e => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur() }} />
      sprints
    </label>
  )
}

/** Adds a task at the bottom of the backlog. */
export function AddTaskForm({ project, onDone, autoFocus }: { project: Project; onDone?: () => void; autoFocus?: boolean }) {
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const add = async () => {
    if (!title.trim()) return
    if (await act(() => api.post(`/api/projects/${project.id}/tasks`, { title, description }))) {
      setTitle(''); setDescription(''); onDone?.()
    }
  }
  return (
    <div className="col add-task">
      <input className="input" placeholder="What should the team do? For example: The goal list should show progress bars"
        value={title} autoFocus={autoFocus} onChange={e => setTitle(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') add() }} />
      <textarea className="textarea" rows={2} placeholder="Details (optional): how it should look or behave, what done means"
        value={description} onChange={e => setDescription(e.target.value)} />
      <div className="row"><span className="spacer" />
        <button className="btn primary" disabled={!title.trim()} onClick={add}><Icon name="plus" /> Add to backlog</button></div>
    </div>
  )
}

export function ReturnedBadge({ task }: { task: BacklogTask }) {
  if (task.returnedCount === 0) return null
  return <span className="pill returned" title={task.returnReason || 'A sprint gave this task back.'}>
    returned{task.returnedCount > 1 ? ` ×${task.returnedCount}` : ''}</span>
}

export function Backlog({ project: p }: { project: Project }) {
  const [dragging, setDragging] = useState<string | null>(null)
  const dragged = useRef<string | null>(null) // read in drop, which can come before a re-render
  const [over, setOver] = useState<number | null>(null)
  const backlog = p.tasks.filter(t => t.state === 'backlog')
  const inSprint = p.tasks.filter(t => t.state === 'sprint')
  const done = (p.board.done ?? []).map(id => p.tasks.find(t => t.id === id)).filter((t): t is BacklogTask => !!t)
  const url = (t: BacklogTask) => `/api/projects/${p.id}/tasks/${t.id}`
  const drop = async (index: number) => {
    const id = dragged.current
    dragged.current = null
    setDragging(null); setOver(null)
    if (!id) return
    const from = backlog.findIndex(t => t.id === id)
    await act(() => api.post(`/api/projects/${p.id}/tasks/${id}/move`, { index: from >= 0 && from < index ? index - 1 : index }))
  }

  return (
    <div className="col" style={{ gap: 16 }}>
      <div className="card col">
        <div className="section-label">New task</div>
        <AddTaskForm project={p} />
        <div className="muted small">New tasks go to the bottom of the backlog. A running sprint never changes: the team picks them up in a later sprint.</div>
      </div>

      <div className="card col">
        <div className="row">
          <div className="section-label grow">Backlog · {backlog.length}</div>
          <PlannedSprints project={p} />
        </div>
        {backlog.length > 0 && !p.sprint && <div className="muted small">Next: {nextSprintLabel(p)}. The backlog is shared over the sprints left, so tasks you add spread out by themselves.</div>}
        {backlog.length === 0 && <div className="muted small">The backlog is empty.{p.team === 'notStarted' ? ' Start the project: the kickoff turns your brief into tasks.' : ''}</div>}
        <div className="backlog-list" onDragOver={e => e.preventDefault()}>
          {backlog.map((t, i) => (
            <div key={t.id} className={`backlog-item${dragging === t.id ? ' dragging' : ''}${over === i ? ' over' : ''}`} draggable
              onDragStart={() => { dragged.current = t.id; setDragging(t.id) }} onDragEnd={() => { dragged.current = null; setDragging(null); setOver(null) }}
              onDragOver={e => { e.preventDefault(); setOver(i) }} onDrop={() => drop(i)}>
              <span className="grip" title="Drag to reorder">⋮⋮</span>
              <span className="mono small muted">{t.id}</span>
              {!p.sprint && i < p.nextSprintSize && <span className="tag next-tag" title="Goes into the next sprint">Next</span>}
              <div className="col grow" style={{ gap: 2 }}>
                <EditableText value={t.title} onSave={v => { if (v.trim()) act(() => api.patch(url(t), { title: v })) }} />
                <EditableText value={t.description} multiline placeholder="Details" className="small"
                  onSave={v => act(() => api.patch(url(t), { description: v }))} />
              </div>
              <ReturnedBadge task={t} />
              <button className="btn icon ghost danger" title="Delete this task" onClick={() => act(() => api.del(url(t)))}><Icon name="trash" /></button>
            </div>
          ))}
          {backlog.length > 0 && <div className={`backlog-end${over === backlog.length ? ' over' : ''}`}
            onDragOver={e => { e.preventDefault(); setOver(backlog.length) }} onDrop={() => drop(backlog.length)} />}
        </div>
      </div>

      {inSprint.length > 0 && <details className="card" open>
        <summary className="section-label">In sprint {p.sprint} · {inSprint.length}</summary>
        {inSprint.map(t => <TaskLine key={t.id} task={t} />)}
      </details>}

      {done.length > 0 && <details className="card">
        <summary className="section-label">Done · {done.length}</summary>
        {done.map(t => <TaskLine key={t.id} task={t} />)}
      </details>}

      {p.sprints.length > 0 && <div className="card col">
        <div className="section-label">Sprints</div>
        {[...p.sprints].reverse().map(s => (
          <div key={s.number} className="row small sprint-line">
            <span className={`dot ${s.result === 'done' ? 'done' : s.result === 'returned' ? 'failed' : 'running'}`} />
            <b>{s.number === 0 ? 'Before sprints' : `Sprint ${s.number}`}</b>
            <span className="muted">{s.taskIDs.join(', ') || 'earlier run'}</span>
            <span className="grow">{s.result === 'done' ? 'done' : s.result === 'returned' ? `returned${s.reason ? `: ${s.reason}` : ''}` : 'running'}</span>
            {s.endedAt && <span className="muted">{new Date(s.endedAt).toLocaleString()}</span>}
            {s.number > 0 && s.result && <button className="btn small ghost" onClick={() => navigate(`/projects/${p.id}/documents`)}>Reports</button>}
          </div>
        ))}
      </div>}
    </div>
  )
}

function TaskLine({ task: t }: { task: BacklogTask }) {
  return (
    <div className="row small task-line">
      <span className="mono muted">{t.id}</span>
      <span className="grow">{t.title}</span>
      {t.sprint !== undefined && t.state === 'done' && <span className="muted">Sprint {t.sprint}</span>}
    </div>
  )
}
