import { useMemo, useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { Modal } from '../../components/ui'
import type { Person } from '../../types'

const newID = () => Math.random().toString(16).slice(2, 10)

/** Add or edit an agent: name, role, capability, team, Claude model, skills and tools. */
export function PersonDialog({ person, onClose }: { person?: Person; onClose: () => void }) {
  const state = useStore(s => s.state)!
  const meta = useStore(s => s.meta)
  const currentTeam = person ? state.company.teams.find(t => t.members.some(m => m.id === person.id))?.id : undefined
  const [name, setName] = useState(person?.name ?? '')
  const [role, setRole] = useState(person?.role ?? '')
  const [capability, setCapability] = useState(person?.capability ?? '')
  const [teamID, setTeamID] = useState(currentTeam ?? state.company.homeTeamID ?? state.company.teams[0]?.id ?? '')
  const [model, setModel] = useState(person?.model ?? '')
  const [skills, setSkills] = useState<string[]>(person?.skills ?? [])
  const [disabled, setDisabled] = useState<string[]>(person?.disabledTools ?? [])
  const [filter, setFilter] = useState('')
  const capabilities = useMemo(() => [...new Set(Object.values(state.company.capabilities))].sort(), [state.company.capabilities])
  const shownSkills = state.skills.filter(s => (s.id + ' ' + s.description).toLowerCase().includes(filter.toLowerCase()))
  const noTeam = state.company.teams.length === 0

  const save = async () => {
    const body = { teamID, person: { id: person?.id ?? newID(), name: name.trim(), role: role.trim(), capability: capability.trim(),
      model: model || undefined, skills, disabledTools: [...disabled].sort() } }
    if (noTeam) await act(() => api.post('/api/teams', { name: 'Agents' }))
    const ok = person ? await act(() => api.put(`/api/people/${person.id}`, body)) : await act(() => api.post('/api/people', body))
    if (ok) onClose()
  }
  const toggle = (list: string[], set: (l: string[]) => void, id: string) => set(list.includes(id) ? list.filter(x => x !== id) : [...list, id])

  return (
    <Modal title={person ? `Edit ${person.name}` : 'Add agent'} wide onClose={onClose} footer={<>
      <button className="btn" onClick={onClose}>Cancel</button>
      <button className="btn primary" disabled={!name.trim() || !role.trim() || (!teamID && !noTeam)} onClick={save}>Save</button></>}>
      <div className="row" style={{ alignItems: 'flex-start' }}>
        <label className="field grow"><span>Name</span><input className="input" placeholder="Alex Morgan" value={name} onChange={e => setName(e.target.value)} autoFocus /></label>
        <label className="field grow"><span>Role</span><input className="input" placeholder="Backend Developer" value={role} onChange={e => setRole(e.target.value)} /></label>
      </div>
      <div className="row" style={{ alignItems: 'flex-start' }}>
        <label className="field grow"><span>Capability (the steps this agent can do)</span>
          <input className="input" list="capabilities" placeholder="Development" value={capability} onChange={e => setCapability(e.target.value)} />
          <datalist id="capabilities">{[...new Set([...(meta?.roles.map(r => r.title) ?? []), ...capabilities])].map(c => <option key={c} value={c} />)}</datalist></label>
        <label className="field grow"><span>Team</span>
          <select className="select" value={teamID} onChange={e => setTeamID(e.target.value)}>
            {state.company.teams.map(t => <option key={t.id} value={t.id} disabled={t.id !== currentTeam && t.members.length >= 12}>{t.name}</option>)}</select></label>
      </div>
      <label className="field"><span>Claude model (your subscription)</span>
        <select className="select" value={model} onChange={e => setModel(e.target.value)}>
          <option value="">Default (from Settings)</option>{meta?.claudeModels.map(m => <option key={m} value={m}>{m}</option>)}</select>
        <span className="tiny">Claude models run through the Claude Code app signed in with your Claude subscription, not the API.</span></label>
      <div className="col" style={{ gap: 6 }}>
        <div className="row"><b className="small grow">Skills ({skills.length} of {state.skills.length})</b>
          <input className="input" style={{ width: 200 }} placeholder="Filter" value={filter} onChange={e => setFilter(e.target.value)} />
          <button className="btn small" onClick={() => setSkills([...new Set([...skills, ...shownSkills.map(s => s.id)])])}>All</button>
          <button className="btn small" onClick={() => setSkills(skills.filter(id => !shownSkills.some(s => s.id === id)))}>None</button></div>
        <div className="card" style={{ maxHeight: 200, overflow: 'auto', padding: 8 }}>
          {shownSkills.map(s => (
            <label key={s.id} className="check small" style={{ alignItems: 'flex-start', padding: '3px 0' }} title={s.description}>
              <input type="checkbox" checked={skills.includes(s.id)} onChange={() => toggle(skills, setSkills, s.id)} />
              <span><b>{s.id}</b> <span className="muted">{s.description.slice(0, 120)}</span></span></label>))}
          {shownSkills.length === 0 && <div className="muted small">No skills match.</div>}
        </div>
      </div>
      <div className="col" style={{ gap: 6 }}>
        <b className="small">Tools</b>
        <div className="row wrap" style={{ gap: '4px 14px' }}>
          {meta?.tools.map(t => (
            <label key={t.name} className="check small" title={t.description}>
              <input type="checkbox" checked={!disabled.includes(t.name)} onChange={() => toggle(disabled, setDisabled, t.name)} />
              <span className="mono">{t.name}</span></label>))}
        </div>
      </div>
    </Modal>
  )
}
