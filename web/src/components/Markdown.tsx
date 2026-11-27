import type { ReactNode } from 'react'

/** A small Markdown view (headings, lists, code, bold, inline code, links). Builds elements; never sets HTML. */
export function Markdown({ text }: { text: string }) {
  const out: ReactNode[] = []
  const lines = text.replace(/\r\n/g, '\n').split('\n')
  let i = 0, key = 0
  while (i < lines.length) {
    const line = lines[i]
    if (line.startsWith('```')) {
      const code: string[] = []
      i++
      while (i < lines.length && !lines[i].startsWith('```')) code.push(lines[i++])
      i++
      out.push(<pre key={key++}><code>{code.join('\n')}</code></pre>)
      continue
    }
    const h = /^(#{1,6})\s+(.*)/.exec(line)
    if (h) {
      const level = Math.min(3, h[1].length)
      const content = inline(h[2])
      out.push(level === 1 ? <h1 key={key++}>{content}</h1> : level === 2 ? <h2 key={key++}>{content}</h2> : <h3 key={key++}>{content}</h3>)
      i++; continue
    }
    if (/^\s*([-*+]|\d+\.)\s+/.test(line)) {
      const items: ReactNode[] = []
      while (i < lines.length && /^\s*([-*+]|\d+\.)\s+/.test(lines[i])) {
        items.push(<li key={items.length}>{inline(lines[i].replace(/^\s*([-*+]|\d+\.)\s+/, ''))}</li>)
        i++
      }
      out.push(<ul key={key++}>{items}</ul>)
      continue
    }
    if (line.trim() === '') { i++; continue }
    const para: string[] = []
    while (i < lines.length && lines[i].trim() !== '' && !/^(#|```|\s*([-*+]|\d+\.)\s)/.test(lines[i])) para.push(lines[i++])
    out.push(<p key={key++}>{inline(para.join(' '))}</p>)
  }
  return <div className="doc-view">{out}</div>
}

function inline(s: string): ReactNode[] {
  const parts: ReactNode[] = []
  const re = /(\*\*[^*]+\*\*|`[^`]+`|\[[^\]]+\]\([^)\s]+\))/g
  let last = 0, m: RegExpExecArray | null, k = 0
  while ((m = re.exec(s))) {
    if (m.index > last) parts.push(s.slice(last, m.index))
    const t = m[0]
    if (t.startsWith('**')) parts.push(<b key={k++}>{t.slice(2, -2)}</b>)
    else if (t.startsWith('`')) parts.push(<code key={k++}>{t.slice(1, -1)}</code>)
    else {
      const [, label, href] = /\[([^\]]+)\]\(([^)]+)\)/.exec(t)!
      parts.push(/^https?:\/\//i.test(href) ? <a key={k++} href={href} target="_blank" rel="noreferrer noopener">{label}</a> : label)
    }
    last = m.index + t.length
  }
  if (last < s.length) parts.push(s.slice(last))
  return parts
}
