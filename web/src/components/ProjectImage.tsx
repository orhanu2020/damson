import { useEffect, useState } from 'react'
import { fileURL } from '../api'

/** A picture from the project folder (loaded with the token, shown from a blob URL). */
export function ProjectImage({ projectID, path, alt, onClick, style }: { projectID: string; path: string; alt?: string; onClick?: (url: string) => void; style?: React.CSSProperties }) {
  const [url, setUrl] = useState<string>()
  useEffect(() => {
    let gone = false, made: string | undefined
    fileURL(projectID, path).then(u => { made = u; if (!gone) setUrl(u) }).catch(() => {})
    return () => { gone = true; if (made) URL.revokeObjectURL(made) }
  }, [projectID, path])
  return url ? <img src={url} alt={alt ?? path} style={style} onClick={() => onClick?.(url)} /> : <div className="muted tiny" style={{ padding: 8 }}>…</div>
}
