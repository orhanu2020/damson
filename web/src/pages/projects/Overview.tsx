import { useEffect, useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { Icon, stepIcon } from '../../components/Icon'
import { Modal } from '../../components/ui'
import { usePictureInput } from '../../components/PictureInput'
import { ProjectImage } from '../../components/ProjectImage'
import type { EnvSettings, Project } from '../../types'

export function Overview({ project: p }: { project: Project }) {
  return (
    <div className="col" style={{ gap: 18, maxWidth: 980 }}>
      <Requirements project={p} />
      <Examples project={p} />
      <Crew project={p} />
      <Environments project={p} />
    </div>
  )
}

function Requirements({ project: p }: { project: Project }) {
  const [draft, setDraft] = useState(p.brief)
  useEffect(() => { setDraft(p.brief) }, [p.brief])
  const changed = draft.trim() !== p.brief
  return (
    <section className="col">
      <h2>High-level requirements</h2>
      <div className="muted small">What the business needs. The business analysis agent turns this into detailed requirements, and the other steps follow from them.</div>
      <textarea className="textarea" style={{ minHeight: 170 }} value={draft} disabled={p.running} onChange={e => setDraft(e.target.value)} />
      <div className="row">
        <button className="btn" disabled={!changed || p.running} onClick={() => act(() => api.patch(`/api/projects/${p.id}`, { brief: draft.trim() }))}>Save requirements</button>
        {changed && <span className="small" style={{ color: 'var(--warn)' }}>Not saved yet</span>}
      </div>
    </section>
  )
}

function Examples({ project: p }: { project: Project }) {
  const [over, setOver] = useState(false)
  const [big, setBig] = useState<string>()
  const [links, setLinks] = useState(p.links.join('\n'))
  useEffect(() => { setLinks(p.links.join('\n')) }, [p.links.join('\n')]) // eslint-disable-line react-hooks/exhaustive-deps
  const parsed = links.split('\n').map(l => l.trim()).filter(Boolean)
  const linksChanged = parsed.join('\n') !== p.links.join('\n')
  const { choose, drop } = usePictureInput(pics => {
    if (pics.length) act(() => api.post(`/api/projects/${p.id}/examples`, { pictures: pics.map(x => x.base64) }))
  }, !p.running)
  return (
    <section className="col" onDragOver={e => { e.preventDefault(); setOver(true) }} onDragLeave={() => setOver(false)}
             onDrop={e => { setOver(false); if (!p.running) drop(e) }}>
      <div className="row"><h2 className="grow">Examples</h2>
        <button className="btn" disabled={p.running} onClick={choose}><Icon name="image" /> Add pictures</button></div>
      <div className="muted small">Pictures and links the agents use as examples. They take ideas from them and decide for themselves; they are not the exact answer.</div>
      <div className={`dropzone${over ? ' over' : ''}`}>
        {p.examples.length === 0
          ? <div className="muted small" style={{ padding: 14 }}>No example pictures. Add some, drop them here or paste (⌘V).</div>
          : <div className="thumbs">{p.examples.map(f => (
              <div key={f} className="thumb">
                <ProjectImage projectID={p.id} path={f} onClick={setBig} />
                {!p.running && <button className="x" aria-label="Remove" onClick={() => act(() => api.del(`/api/projects/${p.id}/examples/${encodeURIComponent(f.split('/').pop()!)}`))}><Icon name="x" size={12} /></button>}
              </div>))}</div>}
      </div>
      <h3 style={{ marginTop: 6 }}>Links</h3>
      {p.links.map(l => (
        <div key={l} className="row small">
          <Icon name="link" size={14} />
          {/^https?:\/\//i.test(l) ? <a href={l} target="_blank" rel="noreferrer noopener">{l}</a> : <span className="muted">{l}</span>}
        </div>))}
      <textarea className="textarea mono" style={{ minHeight: 60 }} placeholder="One link per line" value={links} disabled={p.running} onChange={e => setLinks(e.target.value)} />
      <div className="row">
        <button className="btn" disabled={!linksChanged || p.running} onClick={() => act(() => api.put(`/api/projects/${p.id}/links`, { links: parsed }))}>Save links</button>
        {linksChanged && <span className="small" style={{ color: 'var(--warn)' }}>Not saved yet</span>}
      </div>
      {big && <Modal title="Example" wide onClose={() => setBig(undefined)}><img src={big} alt="" style={{ maxWidth: '100%', borderRadius: 8 }} /></Modal>}
    </section>
  )
}

function Crew({ project: p }: { project: Project }) {
  const people = useStore(s => s.state!.company.teams.flatMap(t => t.members))
  const name = (id: string) => people.find(x => x.id === id)?.name ?? id
  return (
    <section className="col">
      <h2>Agents</h2>
      <div className="muted small">Agents come from the shared pool. Choose who does each step in the Process tab: click a step and use Add agent.</div>
      <div className="card list" style={{ padding: '4px 14px' }}>
        {p.order.map(id => p.steps.find(s => s.id === id)!).filter(s => s && s.kind !== 'approval').map(s => {
          const crew = p.stepInfo[s.id]?.crew ?? []
          return (
            <div key={s.id} className="item" style={{ alignItems: 'center' }}>
              <Icon name={stepIcon(s.kind)} />
              <b style={{ width: 220 }}>{p.stepInfo[s.id]?.title}</b>
              <span className="small" style={{ color: crew.length ? 'var(--muted)' : 'var(--warn)' }}>{crew.length ? crew.map(name).join(', ') : 'no agent'}</span>
            </div>)
        })}
      </div>
    </section>
  )
}

function Environments({ project: p }: { project: Project }) {
  const [editing, setEditing] = useState<EnvSettings>()
  return (
    <section className="col">
      <h2>Environments</h2>
      <div className="muted small">Platform and Deployment work from these settings. Click Edit to choose where each environment runs.</div>
      {p.environments.map(e => (
        <div key={e.name} className="card row" style={{ padding: '10px 14px' }}>
          <Icon name="server" /><b style={{ width: 90 }}>{e.name}</b>
          <span className="small muted grow">{p.environmentSummaries[e.name]}</span>
          <button className="btn small" disabled={p.running} onClick={() => setEditing(e)}>Edit</button>
        </div>))}
      {editing && <EnvironmentDialog project={p} env={editing} onClose={() => setEditing(undefined)} />}
    </section>
  )
}

function EnvironmentDialog({ project, env, onClose }: { project: Project; env: EnvSettings; onClose: () => void }) {
  const targets = useStore(s => s.meta?.deployTargets ?? [])
  const [target, setTarget] = useState(env.target)
  const [options, setOptions] = useState<Record<string, string>>(env.options)
  const t = targets.find(x => x.id === target)
  const save = async () => {
    const keys = new Set(t?.options.map(o => o.key) ?? [])
    const kept = Object.fromEntries(Object.entries(options).filter(([k, v]) => keys.has(k) && v.trim() !== ''))
    if (await act(() => api.put(`/api/projects/${project.id}/environments/${encodeURIComponent(env.name)}`, { name: env.name, target, options: kept }))) onClose()
  }
  return (
    <Modal title={`Environment: ${env.name}`} onClose={onClose} footer={<>
      <button className="btn" onClick={onClose}>Cancel</button><button className="btn primary" onClick={save}>Save</button></>}>
      <label className="field"><span>Runs on</span>
        <select className="select" value={target} onChange={e => setTarget(e.target.value)}>
          {targets.map(x => <option key={x.id} value={x.id}>{x.title}</option>)}</select></label>
      {t?.options.map(o => (
        <label key={o.key} className="field"><span>{o.label}</span>
          <input className="input" placeholder={o.placeholder} value={options[o.key] ?? ''} onChange={e => setOptions({ ...options, [o.key]: e.target.value })} /></label>))}
      <div className="muted tiny">Platform and Deployment use these settings to provision and deploy. Empty fields are chosen by the agent. Cloud targets need the cloud's command-line tool installed and signed in on this Mac.</div>
    </Modal>
  )
}
