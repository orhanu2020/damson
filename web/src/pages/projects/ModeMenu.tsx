import { useEffect, useRef, useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { Icon } from '../../components/Icon'
import { Confirm } from '../../components/ui'
import type { Project, ProjectMode } from '../../types'

const modeIcon: Record<string, string> = { auto: 'sparkles', manual: 'hand', acceptEdits: 'pencil', plan: 'list', bypass: 'shield' }

/** How agents may work in this project (like Claude Code's permission modes). */
export function ModeMenu({ project }: { project: Project }) {
  const modes = useStore(s => s.meta?.modes ?? [])
  const [open, setOpen] = useState(false)
  const [confirmBypass, setConfirmBypass] = useState(false)
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const close = (e: MouseEvent) => { if (!ref.current?.contains(e.target as Node)) setOpen(false) }
    window.addEventListener('mousedown', close)
    return () => window.removeEventListener('mousedown', close)
  }, [])
  const current = modes.find(m => m.id === project.mode)
  const choose = (m: ProjectMode) => {
    setOpen(false)
    if (m === 'bypass' && project.mode !== 'bypass') { setConfirmBypass(true); return }
    act(() => api.patch(`/api/projects/${project.id}`, { mode: m }))
  }
  return (
    <div ref={ref} style={{ position: 'relative' }}>
      <button className="btn" onClick={() => setOpen(!open)} title={current?.detail}>
        <Icon name={modeIcon[project.mode]} /> {current?.title ?? project.mode} <Icon name="chevron" size={12} />
      </button>
      {open && (
        <div className="card col" style={{ position: 'absolute', right: 0, top: 38, width: 330, zIndex: 20, gap: 2, padding: 6 }}>
          {modes.map((m, i) => (
            <button key={m.id} className="nav" style={{ alignItems: 'flex-start' }} onClick={() => choose(m.id)} title={m.detail}>
              <Icon name={modeIcon[m.id]} />
              <div className="grow"><b>{m.title}</b><div className="small muted">{m.summary}</div></div>
              {m.id === project.mode ? <Icon name="check" /> : <span className="tiny muted">{i + 1}</span>}
            </button>
          ))}
        </div>
      )}
      {confirmBypass && <Confirm title="Bypass permissions?" danger action="Use Bypass permissions"
        message={modes.find(m => m.id === 'bypass')?.detail ?? ''} onClose={() => setConfirmBypass(false)}
        onConfirm={() => act(() => api.patch(`/api/projects/${project.id}`, { mode: 'bypass' }))} />}
    </div>
  )
}
