import { useEffect, useState } from 'react'
import { api, fileText } from '../../api'
import { act } from '../../store'
import { Icon } from '../../components/Icon'
import { Markdown } from '../../components/Markdown'
import { ProjectImage } from '../../components/ProjectImage'
import type { Project } from '../../types'

interface FileEntry { path: string; size: number; modified: string }
const isImage = (f: string) => /\.(png|jpe?g|gif|webp|heic)$/i.test(f)
const isText = (f: string) => /\.(md|txt|json|ya?ml|log|csv|sh|py|js|ts|swift|html?|css|xml|svg|toml|ini|env|sql)$/i.test(f) || !/\.[a-z0-9]+$/i.test(f)

export function Documents({ project: p }: { project: Project }) {
  const [files, setFiles] = useState<FileEntry[]>([])
  const [open, setOpen] = useState<string | null>(() => new URLSearchParams(location.search).get('file'))
  const [text, setText] = useState('')
  const stamp = p.steps.map(s => s.status).join()
  useEffect(() => { api.get<FileEntry[]>(`/api/projects/${p.id}/files`).then(setFiles).catch(() => {}) }, [p.id, stamp])
  useEffect(() => {
    if (!open || !isText(open)) { setText(''); return }
    fileText(p.id, open).then(setText).catch(() => setText('Could not load this file.'))
  }, [p.id, open, stamp])
  const current = open ?? files.at(-1)?.path ?? null
  useEffect(() => { if (!open && current) setOpen(current) }, [open, current])

  return (
    <div className="row" style={{ alignItems: 'flex-start', gap: 16 }}>
      <div className="card list" style={{ width: 320, padding: '4px 10px', flex: 'none' }}>
        {files.length === 0 && <div className="muted small" style={{ padding: 12 }}>Nothing written yet.</div>}
        {files.map(f => (
          <button key={f.path} className={`nav${f.path === current ? ' active' : ''}`} onClick={() => setOpen(f.path)} title={f.path}>
            <Icon name={isImage(f.path) ? 'image' : 'doc'} size={14} />
            <span className="grow small" style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{f.path}</span>
          </button>))}
      </div>
      <div className="grow col">
        {current && <>
          <div className="row"><b className="grow mono">{current}</b>
            <button className="btn small" onClick={() => act(() => api.post('/api/mac/open', { projectID: p.id, path: current }))}><Icon name="external" size={14} /> Open on Mac</button>
            <button className="btn small" onClick={() => act(() => api.post('/api/mac/reveal', { projectID: p.id, path: current }))}><Icon name="folder" size={14} /> Show in Finder</button></div>
          {isImage(current) ? <ProjectImage projectID={p.id} path={current} style={{ maxWidth: '100%', borderRadius: 8 }} />
            : !isText(current) ? <div className="muted">This file cannot be shown here. Open it on the Mac.</div>
            : /\.md$/i.test(current) ? <Markdown text={text} /> : <pre className="doc-view mono" style={{ margin: 0 }}>{text}</pre>}
        </>}
      </div>
    </div>
  )
}
