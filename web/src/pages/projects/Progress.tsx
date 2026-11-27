import { useEffect, useRef, useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { navigate } from '../../router'
import { Icon, stepIcon } from '../../components/Icon'
import { statusLabel } from '../../components/ui'
import type { FlowStep, Project } from '../../types'

export function Progress({ project: p }: { project: Project }) {
  const steps = p.order.map(id => p.steps.find(s => s.id === id)).filter((s): s is FlowStep => !!s)
  return (
    <div className="col" style={{ gap: 10, maxWidth: 980 }}>
      {steps.map(s => s.kind === 'approval' ? <Gate key={s.id} project={p} step={s} /> : <StepRow key={s.id} project={p} step={s} />)}
      <Activity project={p} />
    </div>
  )
}

function StatusDot({ status }: { status: string }) {
  return <span className={`dot ${status}`} title={statusLabel[status]} style={{ marginTop: 6 }} />
}

function StepRow({ project: p, step: s }: { project: Project; step: FlowStep }) {
  const info = p.stepInfo[s.id]
  return (
    <div className="card row" style={{ alignItems: 'flex-start', padding: '12px 14px' }}>
      <StatusDot status={s.status} />
      <div className="grow col" style={{ gap: 3 }}>
        <div className="row"><Icon name={stepIcon(s.kind)} /><b>{info?.title}</b>
          <span className="small muted">· {info?.roleTitle ?? 'Custom'}{s.agentName ? ` (${s.agentName})` : ''}</span>
          <span className="spacer" /><span className="pill">{statusLabel[s.status]}</span></div>
        {info?.outputFile && <div className="tiny muted">Writes {info.outputFile}</div>}
        {s.error && <div className="small" style={{ color: 'var(--danger)' }}>{s.error}</div>}
        {s.summary && <div className="small muted prose">{s.summary}</div>}
      </div>
      {s.status === 'failed' && !p.running && <button className="btn small" onClick={() => act(() => api.post(`/api/projects/${p.id}/start`, { from: s.id }))}>Retry</button>}
    </div>
  )
}

/** An approval gate: only the user passes it. */
function Gate({ project: p, step: s }: { project: Project; step: FlowStep }) {
  const [note, setNote] = useState('')
  const info = p.stepInfo[s.id]
  const waiting = s.status === 'waiting'
  const warning = waiting ? info?.gateWarning : undefined
  const decide = async (what: 'approve' | 'reject') => {
    const body = what === 'approve' ? { note, anyway: true } : { note }
    if (await act(() => api.post(`/api/projects/${p.id}/gates/${s.id}/${what}`, body))) setNote('')
  }
  return (
    <div className="card col" style={{ gap: 8, padding: '12px 14px', background: waiting ? 'var(--warn-bg)' : undefined,
                                        borderColor: waiting ? 'color-mix(in srgb, var(--warn) 60%, transparent)' : undefined }}>
      <div className="row"><StatusDot status={s.status} /><Icon name="hand" /><b>{info?.title}</b><span className="small muted">· you decide</span>
        <span className="spacer" /><span className="pill">{statusLabel[s.status]}</span></div>
      {waiting && <>
        {s.about && <div className="prose">{s.about}</div>}
        {info?.report && <div><button className="btn small" onClick={() => navigate(`/projects/${p.id}/documents?file=${encodeURIComponent(info.report!)}`)}>
          <Icon name="doc" size={14} /> Read {info.report.split('/').pop()}</button></div>}
        {warning && <div className="small" style={{ color: 'var(--warn)' }}>⚠ {warning} Approving anyway is your decision.</div>}
        <input className="input" placeholder="Note (optional)" value={note} onChange={e => setNote(e.target.value)} />
        <div className="row">
          <button className="btn primary" style={warning ? { background: 'var(--warn)', borderColor: 'var(--warn)' } : undefined} onClick={() => decide('approve')}>
            {warning ? 'Approve anyway' : 'Approve'}</button>
          <button className="btn danger" onClick={() => decide('reject')}>Reject</button>
        </div>
      </>}
      {s.status === 'rejected' && <div className="row small"><span style={{ color: 'var(--danger)' }}>Rejected{s.note ? `: ${s.note}` : ''}</span>
        <button className="btn small" onClick={() => act(() => api.post(`/api/projects/${p.id}/gates/${s.id}/reopen`))}>Reopen</button></div>}
      {s.status === 'done' && s.note && <div className="small muted">Approved: {s.note}</div>}
    </div>
  )
}

function Activity({ project: p }: { project: Project }) {
  const lines = useStore(s => s.state!.projectLogs[p.id] ?? [])
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => { box.current?.scrollTo(0, box.current.scrollHeight) }, [lines.length])
  return (
    <section className="col" style={{ marginTop: 8 }}>
      <h2>Activity</h2>
      <div className="log mono" ref={box}>
        {lines.length === 0 ? <span className="muted">No activity yet.</span> : lines.map((l, i) => <div key={i}>{l}</div>)}
      </div>
    </section>
  )
}
