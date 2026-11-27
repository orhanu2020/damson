import { useEffect, useRef, useState } from 'react'
import { api } from '../../api'
import { act, useStore } from '../../store'
import { Icon } from '../../components/Icon'
import { usePictureInput, type Picture } from '../../components/PictureInput'
import type { ChatMessage, Person, PersonStatus, Team } from '../../types'
import './office.css'

const initials = (name: string) => name.split(/\s+/).map(w => w[0]).join('').slice(0, 2).toUpperCase()
const reply = (s?: PersonStatus) => (s && 'replied' in s ? s.replied._0 : undefined)
const working = (s?: PersonStatus) => !!s && 'working' in s

/** The office: a room per team, a desk per agent. Click someone to chat; shift-click or a team name for several. */
export function Office() {
  const state = useStore(s => s.state)!
  const [selected, setSelected] = useState<string[]>([])
  const people = state.company.teams.flatMap(t => t.members)
  useEffect(() => { setSelected(sel => sel.filter(id => people.some(p => p.id === id))) }, [people.length]) // eslint-disable-line react-hooks/exhaustive-deps
  const chatWith = selected.length === 1 ? people.find(p => p.id === selected[0]) : undefined

  const toggle = (id: string, add: boolean) =>
    setSelected(sel => add ? (sel.includes(id) ? sel.filter(x => x !== id) : [...sel, id]) : (sel.length === 1 && sel[0] === id ? [] : [id]))
  const toggleTeam = (t: Team) => {
    const ids = t.members.map(m => m.id)
    setSelected(sel => ids.every(id => sel.includes(id)) ? sel.filter(id => !ids.includes(id)) : [...new Set([...sel, ...ids])])
  }

  return (
    <div className="office">
      <div className="floor">
        <div className="row" style={{ padding: '18px 22px 0' }}>
          <h1 className="grow">{state.company.name}</h1>
          {selected.length > 0 && <><span className="muted small">{selected.length} selected</span>
            <button className="btn small" onClick={() => setSelected([])}>Clear selection</button></>}
        </div>
        <div className="rooms">
          {state.company.teams.map(t => (
            <div key={t.id} className="room">
              <button className="room-name" onClick={() => toggleTeam(t)} title="Select the whole team">{t.name} <span className="muted tiny">{t.members.length}</span></button>
              <div className="desks">
                {t.members.map(m => (
                  <Desk key={m.id} person={m} selected={selected.includes(m.id)} status={state.personStatus[m.id]}
                        onClick={e => toggle(m.id, e.shiftKey || e.metaKey)} />))}
                {t.members.length === 0 && <div className="muted small">No one yet.</div>}
              </div>
            </div>))}
        </div>
        <CommandBar selection={selected} chatWith={chatWith} onSelection={setSelected} />
      </div>
      {chatWith && <ChatPanel person={chatWith} onClose={() => setSelected([])} />}
    </div>
  )
}

function Desk({ person, selected, status, onClick }: { person: Person; selected: boolean; status?: PersonStatus; onClick: (e: React.MouseEvent) => void }) {
  const said = reply(status)
  return (
    <button className={`desk${selected ? ' selected' : ''}${working(status) ? ' working' : ''}`} onClick={onClick} title={`${person.name} · ${person.role}`}>
      {said && <div className="bubble">{said}</div>}
      <div className="avatar">{initials(person.name)}</div>
      <div className="desk-name">{person.name}</div>
      <div className="desk-role">{working(status) ? 'Working…' : person.role}</div>
    </button>
  )
}

function CommandBar({ selection, chatWith, onSelection }: { selection: string[]; chatWith?: Person; onSelection: (s: string[]) => void }) {
  const [text, setText] = useState('')
  const [pictures, setPictures] = useState<Picture[]>([])
  const [busy, setBusy] = useState(false)
  const showToast = useStore(s => s.showToast)
  const { choose, drop } = usePictureInput(p => setPictures(x => [...x, ...p]))
  const send = async () => {
    const t = text.trim()
    if (!t && !pictures.length) return
    if (pictures.length && !chatWith) { showToast('Pictures go to one person: select someone first.'); return }
    const pics = pictures.map(p => p.base64)
    setText(''); setPictures([])
    // Same path as the app: an open chat gets the message, a name picks people, "approve"/"deny" answers a waiting approval.
    // The reply streams in as events; the request returns when the agents have answered.
    setBusy(true)
    const r = act(() => api.post<{ handled: boolean; selection: string[] }>('/api/command', { text: t, selection, pictures: pics }))
    setTimeout(() => setBusy(false), 300)
    const result = await r
    if (result) {
      if (result.selection.join() !== selection.join()) onSelection(result.selection)
      if (!result.handled) showToast('Nobody was addressed. Select people, or start with a name (for example "Anna, …").')
    }
  }
  return (
    <div className="command" onDragOver={e => e.preventDefault()} onDrop={drop}>
      {pictures.length > 0 && <div className="row wrap" style={{ marginBottom: 8 }}>{pictures.map((p, i) => (
        <div key={i} className="thumb" style={{ width: 64, height: 64 }}><img src={p.preview} alt="" />
          <button className="x" onClick={() => setPictures(pictures.filter((_, j) => j !== i))}><Icon name="x" size={10} /></button></div>))}</div>}
      <div className="row">
        <button className="btn icon" onClick={choose} title="Attach a picture. You can also paste (⌘V) or drop one here."><Icon name="image" /></button>
        <input className="input" value={text} disabled={busy} onChange={e => setText(e.target.value)} onKeyDown={e => { if (e.key === 'Enter' && !e.shiftKey) send() }}
               placeholder={chatWith ? `Message ${chatWith.name.split(' ')[0]}…` : 'Type a command for the selected people, or start with a name…'} />
        <button className="btn primary icon" onClick={send} disabled={busy} aria-label="Send"><Icon name="send" /></button>
      </div>
    </div>
  )
}

function ChatPanel({ person, onClose }: { person: Person; onClose: () => void }) {
  const messages = useStore(s => s.state!.personChats[person.id] ?? [])
  const responding = useStore(s => s.state!.personResponding.includes(person.id) || working(s.state!.personStatus[person.id]))
  const box = useRef<HTMLDivElement>(null)
  useEffect(() => { box.current?.scrollTo(0, box.current.scrollHeight) }, [messages])
  return (
    <aside className="chat">
      <div className="row" style={{ padding: '14px 16px', borderBottom: '1px solid var(--stroke)' }}>
        <div className="avatar small">{initials(person.name)}</div>
        <div className="grow"><b>{person.name}</b><div className="tiny muted">{person.role}</div></div>
        {responding && <span className="pill"><span className="dot running" /> Working</span>}
        <button className="btn icon ghost" title="Clear chat" onClick={() => act(() => api.del(`/api/people/${person.id}/chat`))}><Icon name="trash" /></button>
        <button className="btn icon ghost" title="Close" onClick={onClose}><Icon name="x" /></button>
      </div>
      <div className="messages" ref={box}>
        {messages.length === 0 && <div className="muted small" style={{ textAlign: 'center', padding: 30 }}>Say hello to {person.name.split(' ')[0]}.</div>}
        {messages.map(m => <Message key={m.id} m={m} />)}
      </div>
    </aside>
  )
}

function Message({ m }: { m: ChatMessage }) {
  if (m.kind === 'tool') return <div className="msg-tool"><Icon name="settings" size={12} /> {m.text}</div>
  return (
    <div className={`msg ${m.kind === 'user' ? 'me' : 'them'}`}>
      {m.images.map((b, i) => <img key={i} src={`data:image/png;base64,${b}`} alt="" />)}
      {m.text && m.text !== '(picture)' && <div className="prose">{m.text}</div>}
    </div>
  )
}
