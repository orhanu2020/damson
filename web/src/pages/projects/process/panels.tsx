import { useState } from 'react'
import { useStore } from '../../../store'
import { Icon } from '../../../components/Icon'
import { EditableText } from '../../../components/ui'
import type { FlowEdge, FlowNote, FlowStep, Project } from '../../../types'
import type { Op } from './ProcessEditor'

type OpFn = (body: Op) => Promise<unknown>
const ENV_KINDS = new Set(['approval', 'provision', 'deploy', 'test'])

export function StepPanel({ project: p, step: s, op, onSelect }: { project: Project; step: FlowStep; op: OpFn; onSelect: (s: null | { kind: 'step'; id: string }) => void }) {
  const meta = useStore(x => x.meta)
  const people = useStore(x => x.state!.company.teams.flatMap(t => t.members))
  const info = p.stepInfo[s.id]
  const edit = (fields: Record<string, unknown>) => op({ op: 'editStep', stepID: s.id, ...fields })
  const crew = info?.crew ?? []
  const [adding, setAdding] = useState('')
  const [input, setInput] = useState('')
  const available = p.steps.filter(o => o.id !== s.id).flatMap(o => {
    const i = p.stepInfo[o.id]
    return [...(i?.outputFile ? [i.outputFile] : []), ...o.outputs.map(x => x.path)].map(file => ({ step: o.id, file, title: i?.title ?? o.id }))
  }).filter(d => !s.inputs.some(x => x.step === d.step && x.file === d.file))

  return (
    <div className="col" style={{ gap: 12 }}>
      <div className="row"><h3 className="grow">{info?.title}</h3><span className="pill">{meta?.stepKinds.find(k => k.kind === s.kind)?.title}</span></div>
      <label className="field"><span>Name</span><EditableText value={s.name} placeholder={meta?.stepKinds.find(k => k.kind === s.kind)?.title} onSave={v => edit({ name: v })} /></label>
      <label className="field"><span>{s.kind === 'approval' ? 'What to check (shown when it waits for you)' : 'Description'}</span>
        <EditableText multiline value={s.about} onSave={v => edit({ about: v })} /></label>
      {ENV_KINDS.has(s.kind) && (
        <label className="field"><span>Environment</span>
          <select className="select" value={s.env ?? ''} onChange={e => edit({ env: e.target.value })}>
            <option value="">None</option>{p.environments.map(e => <option key={e.name} value={e.name}>{e.name}</option>)}</select></label>)}
      {s.kind === 'task' && <>
        <label className="field"><span>Team that does it</span>
          <select className="select" value={s.customRole ?? ''} onChange={e => edit({ customRole: e.target.value || undefined })}>
            <option value="">Chosen agents only</option>{meta?.roles.map(r => <option key={r.id} value={r.id}>{r.title}</option>)}</select></label>
        <label className="field"><span>Result file</span><EditableText value={s.outputName} placeholder={`reports/${s.id}.md`} onSave={v => edit({ outputName: v })} /></label>
      </>}
      {s.kind !== 'approval' && s.kind !== 'task' && (
        <label className="field"><span>Additional instructions</span><EditableText multiline value={s.extra} onSave={v => edit({ extra: v })} placeholder="Added to the step's own instructions" /></label>)}
      {s.kind === 'task' && (
        <label className="field"><span>Instructions</span><EditableText multiline value={s.extra} onSave={v => edit({ extra: v })} placeholder="What the agents should do" /></label>)}

      {s.kind !== 'approval' && <>
        <h3>Agents</h3>
        <div className="tiny muted">Several agents work one after the other; each improves on the previous one's work.</div>
        {crew.length === 0 && <div className="small" style={{ color: 'var(--warn)' }}>No agent can do this step yet.</div>}
        {crew.map((id, i) => {
          const person = people.find(x => x.id === id)
          return (
            <div key={id} className="chip-row small">
              <Icon name="agents" size={14} /><span className="grow">{i + 1}. {person?.name ?? id} <span className="muted">· {person?.role}</span></span>
              {s.agentIDs.includes(id) ? <button className="btn icon ghost small" aria-label="Remove agent" onClick={() => op({ op: 'removeStepAgent', stepID: s.id, personID: id })}><Icon name="x" size={12} /></button>
                : <span className="tiny muted">default</span>}
            </div>)
        })}
        <div className="row">
          <select className="select" value={adding} onChange={e => setAdding(e.target.value)}>
            <option value="">Add agent…</option>
            {people.filter(x => !crew.includes(x.id)).map(x => <option key={x.id} value={x.id}>{x.name} · {x.role}</option>)}</select>
          <button className="btn small" disabled={!adding} onClick={() => { op({ op: 'addStepAgent', stepID: s.id, personID: adding }); setAdding('') }}>Add</button>
        </div>

        <h3>Outputs</h3>
        {info?.outputFile && <div className="chip-row small mono"><Icon name="doc" size={14} />{info.outputFile}</div>}
        {s.outputs.map(o => (
          <div key={o.id} className="col" style={{ gap: 4 }}>
            <div className="row"><EditableText className="mono" value={o.path} onSave={v => op({ op: 'renameOutput', stepID: s.id, docID: o.id, path: v })} />
              <button className="btn icon ghost" aria-label="Remove output" onClick={() => op({ op: 'removeOutput', stepID: s.id, docID: o.id })}><Icon name="trash" size={14} /></button></div>
            <EditableText value={o.note} placeholder="What the file should contain" onSave={v => op({ op: 'editOutput', stepID: s.id, docID: o.id, note: v })} />
          </div>))}
        <div><button className="btn small" onClick={() => op({ op: 'addOutput', stepID: s.id })}><Icon name="plus" size={12} /> Add output</button></div>

        <h3>Inputs</h3>
        {s.inputs.length === 0 && <div className="tiny muted">Files written by other steps that this step reads.</div>}
        {s.inputs.map(i => (
          <div key={i.step + i.file} className="chip-row small">
            <Icon name="doc" size={14} /><span className="grow mono" title={i.file}>{i.file}</span>
            <span className="tiny muted">{p.stepInfo[i.step]?.title}</span>
            <button className="btn icon ghost small" aria-label="Remove input" onClick={() => op({ op: 'removeInput', stepID: s.id, input: i })}><Icon name="x" size={12} /></button>
          </div>))}
        <div className="row">
          <select className="select" value={input} onChange={e => setInput(e.target.value)}>
            <option value="">Add input…</option>
            {available.map(d => <option key={d.step + '|' + d.file} value={d.step + '|' + d.file}>{d.file} ({d.title})</option>)}</select>
          <button className="btn small" disabled={!input} onClick={() => { const [step, ...f] = input.split('|'); op({ op: 'addInput', stepID: s.id, from: step, file: f.join('|') }); setInput('') }}>Add</button>
        </div>
      </>}

      <div className="row" style={{ marginTop: 8 }}>
        <button className="btn small" onClick={async () => { const r = await op({ op: 'duplicateStep', stepID: s.id }) as { createdID?: string } | undefined; if (r?.createdID) onSelect({ kind: 'step', id: r.createdID }) }}>
          <Icon name="copy" size={14} /> Duplicate</button>
        <span className="spacer" />
        <button className="btn small danger" onClick={() => { op({ op: 'removeStep', stepID: s.id }); onSelect(null) }}><Icon name="trash" size={14} /> Delete step</button>
      </div>
    </div>
  )
}

export function EdgePanel({ project: p, edge: e, op, onDone }: { project: Project; edge: FlowEdge; op: OpFn; onDone: () => void }) {
  const conditions = useStore(x => x.meta?.edgeConditions ?? [])
  const id = `${e.from}->${e.to}`
  return (
    <div className="col" style={{ gap: 12 }}>
      <h3>Arrow</h3>
      <div className="small">{p.stepInfo[e.from]?.title} → {p.stepInfo[e.to]?.title}</div>
      {e.loop && <div className="small muted">A rework loop: on fail, the work goes back to {p.stepInfo[e.to]?.title} (taken {e.rounds} times).</div>}
      <label className="field"><span>Followed</span>
        <select className="select" value={e.condition} disabled={e.loop} onChange={ev => op({ op: 'setEdge', edgeID: id, condition: ev.target.value })}>
          {conditions.map(c => <option key={c.id} value={c.id}>{c.title}</option>)}</select></label>
      <label className="field"><span>Label</span><EditableText value={e.label} onSave={v => op({ op: 'setEdgeLabel', edgeID: id, label: v })} /></label>
      <div><button className="btn small danger" onClick={() => { op({ op: 'setEdge', edgeID: id, remove: true }); onDone() }}><Icon name="trash" size={14} /> Delete arrow</button></div>
    </div>
  )
}

export function NotePanel({ note: n, op, onDone }: { note: FlowNote; op: OpFn; onDone: () => void }) {
  return (
    <div className="col" style={{ gap: 12 }}>
      <h3>Note</h3>
      <EditableText multiline value={n.text} onSave={v => op({ op: 'editNote', noteID: n.id, text: v })} placeholder="Write a note" />
      <div className="row">{(['yellow', 'blue', 'green', 'pink'] as const).map(c => (
        <button key={c} className={`note-${c}`} aria-label={c} onClick={() => op({ op: 'editNote', noteID: n.id, color: c })}
                style={{ width: 26, height: 26, borderRadius: 6, border: n.color === c ? '2px solid var(--text)' : '1px solid var(--stroke)', cursor: 'pointer' }} />))}</div>
      <div><button className="btn small danger" onClick={() => { op({ op: 'removeNote', noteID: n.id }); onDone() }}><Icon name="trash" size={14} /> Delete note</button></div>
    </div>
  )
}
