import { useEffect, useRef, useState } from 'react'
import { toBase64 } from '../api'
import { Icon } from './Icon'

export interface Picture { name: string; base64: string; preview: string }

async function toPictures(files: Iterable<File>): Promise<Picture[]> {
  const out: Picture[] = []
  for (const f of files) {
    if (!f.type.startsWith('image/')) continue
    out.push({ name: f.name || 'pasted.png', base64: await toBase64(f), preview: URL.createObjectURL(f) })
  }
  return out
}

/** Pictures from a file chooser, a drop or a paste (⌘V while the page has focus). As many as wanted. */
export function usePictureInput(onAdd: (p: Picture[]) => void, enabled = true) {
  const add = useRef(onAdd)
  add.current = onAdd
  useEffect(() => {
    if (!enabled) return
    const paste = async (e: ClipboardEvent) => {
      const files = [...(e.clipboardData?.files ?? [])].filter(f => f.type.startsWith('image/'))
      if (!files.length) return
      e.preventDefault()
      add.current(await toPictures(files))
    }
    window.addEventListener('paste', paste)
    return () => window.removeEventListener('paste', paste)
  }, [enabled])
  const choose = () => {
    const input = document.createElement('input')
    input.type = 'file'; input.accept = 'image/*'; input.multiple = true
    input.onchange = async () => add.current(await toPictures(input.files ?? []))
    input.click()
  }
  const drop = async (e: React.DragEvent) => { e.preventDefault(); add.current(await toPictures(e.dataTransfer.files)) }
  return { choose, drop }
}

/** Picture tiles with remove buttons, inside a drop area. */
export function PictureField({ pictures, setPictures, hint }: { pictures: Picture[]; setPictures: (p: Picture[]) => void; hint: string }) {
  const [over, setOver] = useState(false)
  const { choose, drop } = usePictureInput(p => setPictures([...pictures, ...p]))
  return (
    <div className="col" style={{ gap: 6 }}>
      <div className="row">
        <b className="small">Example pictures</b><span className="muted small">{pictures.length}</span><span className="spacer" />
        <button type="button" className="btn small" onClick={choose}><Icon name="image" size={14} /> Add pictures</button>
      </div>
      <div className="muted tiny">{hint}</div>
      <div className={`dropzone${over ? ' over' : ''}`} onDragOver={e => { e.preventDefault(); setOver(true) }} onDragLeave={() => setOver(false)}
           onDrop={e => { setOver(false); drop(e) }} style={{ minHeight: 70 }}>
        {pictures.length === 0
          ? <div className="muted small" style={{ textAlign: 'center', padding: 18 }}>No pictures yet. Drop or paste them here.</div>
          : <div className="thumbs">{pictures.map((p, i) => (
              <div className="thumb" key={i}><img src={p.preview} alt={p.name} />
                <button type="button" className="x" aria-label="Remove" onClick={() => setPictures(pictures.filter((_, j) => j !== i))}><Icon name="x" size={12} /></button>
              </div>))}
            </div>}
      </div>
    </div>
  )
}
