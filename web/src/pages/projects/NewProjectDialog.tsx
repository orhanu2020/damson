import { useState } from 'react'
import { api } from '../../api'
import { act } from '../../store'
import { navigate } from '../../router'
import { Modal } from '../../components/ui'
import { PictureField, type Picture } from '../../components/PictureInput'
import type { Project } from '../../types'

export function NewProjectDialog({ onClose }: { onClose: () => void }) {
  const [name, setName] = useState('')
  const [brief, setBrief] = useState('')
  const [links, setLinks] = useState('')
  const [pictures, setPictures] = useState<Picture[]>([])
  const [busy, setBusy] = useState(false)
  const valid = name.trim() !== '' && brief.trim() !== ''
  const create = async () => {
    setBusy(true)
    const p = await act(() => api.post<Project>('/api/projects', {
      name: name.trim(), brief: brief.trim(), pictures: pictures.map(p => p.base64),
      links: links.split('\n').map(l => l.trim()).filter(Boolean),
    }))
    setBusy(false)
    if (p) { onClose(); navigate(`/projects/${p.id}/overview`) }
  }
  return (
    <Modal title="New project" wide onClose={onClose} footer={<>
      <button className="btn" onClick={onClose}>Cancel</button>
      <button className="btn primary" disabled={!valid || busy} onClick={create}>{busy ? 'Creating…' : 'Create'}</button>
    </>}>
      <label className="field"><span>Project name</span><input className="input" value={name} onChange={e => setName(e.target.value)} autoFocus /></label>
      <label className="field"><span>High-level requirements: what does the business need? Describe the application, who uses it and why.</span>
        <textarea className="textarea" style={{ minHeight: 150 }} value={brief} onChange={e => setBrief(e.target.value)} /></label>
      <PictureField pictures={pictures} setPictures={setPictures}
        hint="Screens, sketches or apps you like. Steps use them as examples, not exact answers. Add as many as you want: choose files, drop them here or paste (⌘V)." />
      <label className="field"><span>Example links: one per line. Agents check them for ideas; they are examples, not the exact answer.</span>
        <textarea className="textarea mono" style={{ minHeight: 60 }} value={links} onChange={e => setLinks(e.target.value)} placeholder="https://…" /></label>
      <div className="muted tiny">The project folder is created inside your workspace folder. Nothing runs until you press Start on the project.</div>
    </Modal>
  )
}
