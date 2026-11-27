import { useEffect, useRef, useState, type ReactNode } from 'react'
import { Icon } from './Icon'

export function Modal({ title, onClose, children, wide, footer }: { title: string; onClose: () => void; children: ReactNode; wide?: boolean; footer?: ReactNode }) {
  useEffect(() => {
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') onClose() }
    window.addEventListener('keydown', esc)
    return () => window.removeEventListener('keydown', esc)
  }, [onClose])
  return (
    <div className="modal-back" onMouseDown={e => { if (e.target === e.currentTarget) onClose() }}>
      <div className={`modal${wide ? ' wide' : ''}`} role="dialog" aria-label={title}>
        <div className="row"><h2 className="grow">{title}</h2><button className="btn icon ghost" onClick={onClose} aria-label="Close"><Icon name="x" /></button></div>
        {children}
        {footer && <div className="row" style={{ justifyContent: 'flex-end', marginTop: 4 }}>{footer}</div>}
      </div>
    </div>
  )
}

/** Asks before something that cannot be undone. */
export function Confirm({ title, message, action, danger, onConfirm, onClose }: { title: string; message: string; action: string; danger?: boolean; onConfirm: () => void; onClose: () => void }) {
  return (
    <Modal title={title} onClose={onClose} footer={<>
      <button className="btn" onClick={onClose}>Cancel</button>
      <button className={`btn ${danger ? 'danger' : 'primary'}`} onClick={() => { onConfirm(); onClose() }} autoFocus>{action}</button>
    </>}>
      <p className="muted" style={{ margin: 0 }}>{message}</p>
    </Modal>
  )
}

/** A text box that saves on blur or Enter, not on every key. */
export function EditableText({ value, onSave, placeholder, multiline, className, disabled }: { value: string; onSave: (v: string) => void; placeholder?: string; multiline?: boolean; className?: string; disabled?: boolean }) {
  const [draft, setDraft] = useState(value)
  const focused = useRef(false)
  useEffect(() => { if (!focused.current) setDraft(value) }, [value])
  const save = () => { focused.current = false; if (draft !== value) onSave(draft) }
  const common = {
    value: draft, placeholder, disabled,
    onFocus: () => { focused.current = true },
    onChange: (e: React.ChangeEvent<HTMLInputElement & HTMLTextAreaElement>) => setDraft(e.target.value),
    onBlur: save,
  }
  return multiline
    ? <textarea className={`textarea ${className ?? ''}`} {...common} />
    : <input className={`input ${className ?? ''}`} {...common} onKeyDown={e => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur() }} />
}

export const statusLabel: Record<string, string> = {
  pending: 'Not started', running: 'Running', waiting: 'Waiting for you', done: 'Done', failed: 'Failed', rejected: 'Rejected', skipped: 'Skipped',
}
