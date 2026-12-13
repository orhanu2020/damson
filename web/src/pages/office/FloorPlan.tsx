import { useEffect, useMemo, useRef, useSyncExternalStore } from 'react'
import { DESK, layout as makeLayout, type Room } from './layout'
import { OfficeSim, type Actor } from './sim'
import type { Company, Person, PersonStatus } from '../../types'
import './floor.css'

const working = (s?: PersonStatus) => !!s && 'working' in s
const reply = (s?: PersonStatus) => (s && 'replied' in s ? s.replied._0 : undefined)

/** Stable colours per person: shirt, hair and skin. */
function looks(id: string) {
  let h = 0
  for (const c of id) h = (h * 31 + c.charCodeAt(0)) >>> 0
  const shirts = ['#3d6b55', '#4f6fa8', '#b5543c', '#7a5aa6', '#c08a2e', '#2f8a8a', '#a64d73', '#5c7a2e']
  const hairs = ['#2b1d14', '#5a3a22', '#9a6a3a', '#1c1c1c', '#c9a15d', '#6b4b3a']
  const skins = ['#f1c8a5', '#e0ac82', '#c68b62', '#8d5a3b', '#f5d6bd']
  return { shirt: shirts[h % shirts.length], hair: hairs[(h >> 3) % hairs.length], skin: skins[(h >> 6) % skins.length] }
}

export function FloorPlan({ company, status, selected, onSelect, onSelectRoom }: {
  company: Company
  status: Record<string, PersonStatus>
  selected: string[]
  onSelect: (id: string, add: boolean) => void
  onSelectRoom: (ids: string[]) => void
}) {
  const plan = useMemo(() => makeLayout(company), [company])
  const sim = useRef<OfficeSim>()
  if (!sim.current) sim.current = new OfficeSim()
  const actors = useSyncExternalStore(sim.current.subscribe, sim.current.getSnapshot)
  const pinned = useRef<(id: string) => boolean>(() => false)
  pinned.current = id => selected.includes(id) || working(status[id]) || !!reply(status[id])

  useEffect(() => {
    const s = sim.current!
    s.pinned = id => pinned.current(id)
    s.configure(plan)
    s.start()
    return () => s.stop()
  }, [plan])

  const people = company.teams.flatMap(t => t.members)
  const byId = Object.fromEntries(people.map(p => [p.id, p]))
  // Draw from back to front so people lower on the floor overlap those above.
  const order = Object.entries(actors).sort(([, a], [, b]) => a.y - b.y)

  return (
    <svg className="floorplan" viewBox={`0 0 ${plan.width} ${plan.height}`} role="img" aria-label="The office">
      <defs>
        <pattern id="tiles" width="24" height="24" patternUnits="userSpaceOnUse">
          <path d="M24 0H0V24" fill="none" stroke="rgba(0,0,0,.045)" strokeWidth="1" />
        </pattern>
        <pattern id="carpet" width="10" height="10" patternUnits="userSpaceOnUse">
          <circle cx="2" cy="2" r="0.9" fill="rgba(0,0,0,.07)" />
        </pattern>
        <filter id="soft" x="-20%" y="-20%" width="140%" height="160%"><feDropShadow dx="0" dy="1.5" stdDeviation="1.6" floodOpacity=".18" /></filter>
      </defs>
      <rect x="0" y="0" width={plan.width} height={plan.height} className="fp-corridor" />
      <rect x="0" y="0" width={plan.width} height={plan.height} fill="url(#carpet)" />
      <Corridor x={plan.corridorX} height={plan.height} />
      {plan.rooms.map(r => <RoomView key={r.name} room={r} working={id => working(status[id])}
        onSelectRoom={() => onSelectRoom(r.people.map(p => p.id))} />)}
      {order.map(([id, a]) => byId[id] && (
        <Figure key={id} person={byId[id]} actor={a} home={plan.homes[id]} status={status[id]}
                selected={selected.includes(id)} onClick={e => onSelect(id, e.shiftKey || e.metaKey)} />))}
    </svg>
  )
}

function Corridor({ x, height }: { x: number; height: number }) {
  // A runner down the middle corridor, with plants and a bench.
  return (
    <g>
      <rect x={x - 26} y={14} width={52} height={height - 28} rx={6} className="fp-runner" />
      {[0.2, 0.5, 0.8].map(f => <Plant key={f} x={x} y={14 + (height - 28) * f} />)}
    </g>
  )
}

function Plant({ x, y, big }: { x: number; y: number; big?: boolean }) {
  const s = big ? 1.25 : 1
  return (
    <g transform={`translate(${x},${y}) scale(${s})`} filter="url(#soft)">
      <circle r="11" fill="#8a6a4a" />
      <circle r="9" fill="#4f8a5a" />
      <circle cx="-5" cy="-4" r="6" fill="#5e9d68" />
      <circle cx="5" cy="-3" r="5.5" fill="#6aab73" />
      <circle cx="0" cy="5" r="5" fill="#57935f" />
    </g>
  )
}

function RoomView({ room: r, working, onSelectRoom }: { room: Room; working: (id: string) => boolean; onSelectRoom: () => void }) {
  const doorHalf = 26
  const wall = 'fp-wall'
  const doorWallX = r.doorX
  const otherX = r.col === 0 ? r.x : r.x + r.w
  return (
    <g>
      <rect x={r.x} y={r.y} width={r.w} height={r.h} fill={r.tint} className="fp-floor" />
      <rect x={r.x} y={r.y} width={r.w} height={r.h} fill="url(#tiles)" />
      {/* walls, with a door toward the middle corridor and windows on the outer wall */}
      <line x1={r.x} y1={r.y} x2={r.x + r.w} y2={r.y} className={wall} />
      <line x1={r.x} y1={r.y + r.h} x2={r.x + r.w} y2={r.y + r.h} className={wall} />
      <line x1={otherX} y1={r.y} x2={otherX} y2={r.y + r.h} className={wall} />
      <line x1={doorWallX} y1={r.y} x2={doorWallX} y2={r.doorY - doorHalf} className={wall} />
      <line x1={doorWallX} y1={r.doorY + doorHalf} x2={doorWallX} y2={r.y + r.h} className={wall} />
      <path d={r.col === 0
        ? `M${doorWallX} ${r.doorY - doorHalf} A${doorHalf * 2} ${doorHalf * 2} 0 0 0 ${doorWallX - doorHalf * 2 + 6} ${r.doorY + doorHalf}`
        : `M${doorWallX} ${r.doorY - doorHalf} A${doorHalf * 2} ${doorHalf * 2} 0 0 1 ${doorWallX + doorHalf * 2 - 6} ${r.doorY + doorHalf}`}
        className="fp-door" />
      {[0.25, 0.5, 0.75].map(f => <line key={f} x1={otherX} y1={r.y + r.h * f - 22} x2={otherX} y2={r.y + r.h * f + 22} className="fp-window" />)}
      <line x1={r.x + 40} y1={r.y} x2={r.x + r.w - 40} y2={r.y} className="fp-window" strokeDasharray="70 24" />

      <g className="fp-label" onClick={onSelectRoom}>
        <rect x={r.x + 12} y={r.y + 12} width={Math.max(110, r.name.length * 7.6 + 46)} height={26} rx={13} />
        <text x={r.x + 26} y={r.y + 29}>{r.name} · {r.people.length}</text>
      </g>
      {/* whiteboard */}
      <rect x={r.x + r.w - 128} y={r.y + 6} width={92} height={10} rx={2} className="fp-board" />

      {r.desks.map(d => <DeskView key={d.id} x={d.x} y={d.y} on={working(d.id)} />)}
      {r.people.length === 0 && <text x={r.x + r.w / 2} y={r.y + r.h / 2} className="fp-empty">No one yet</text>}

      {/* water and coffee corner */}
      <g transform={`translate(${r.water.x},${r.water.y})`} filter="url(#soft)">
        <rect x={-11} y={-8} width={22} height={22} rx={3} fill="#e8edf1" stroke="#b9c3cb" />
        <rect x={-8} y={-30} width={16} height={24} rx={6} fill="#9fd0ef" opacity=".9" />
        <rect x={-4} y={-2} width={8} height={4} rx={1} fill="#5b9bd1" />
      </g>
      <g transform={`translate(${r.coffee.x},${r.coffee.y})`} filter="url(#soft)">
        <rect x={-14} y={-24} width={28} height={36} rx={4} fill="#3b3430" />
        <rect x={-9} y={-18} width={18} height={9} rx={2} fill="#6b625b" />
        <circle cx={8} cy={-3} r={2} fill="#e0533d" className="fp-led" />
        <rect x={-5} y={2} width={10} height={7} rx={1.5} fill="#f4efe8" />
      </g>
      <Plant x={r.col === 0 ? r.x + 24 : r.x + r.w - 24} y={r.y + r.h - 24} big />
    </g>
  )
}

function DeskView({ x, y, on }: { x: number; y: number; on: boolean }) {
  return (
    <g filter="url(#soft)">
      <rect x={x} y={y} width={DESK.w} height={DESK.h} rx={5} className="fp-desk" />
      {/* monitor */}
      <rect x={x + DESK.w / 2 - 22} y={y + 4} width={44} height={22} rx={3} className={`fp-monitor${on ? ' on' : ''}`} />
      <rect x={x + DESK.w / 2 - 3} y={y + 26} width={6} height={5} fill="#555" />
      {/* keyboard, mug, papers */}
      <rect x={x + DESK.w / 2 - 16} y={y + 33} width={32} height={6} rx={1.5} fill="#d9d6d0" />
      <circle cx={x + DESK.w - 12} cy={y + 30} r={4.5} fill="#f2ede4" stroke="#c9b9a3" />
      <rect x={x + 7} y={y + 26} width={14} height={11} rx={1} fill="#fff" opacity=".8" transform={`rotate(-8 ${x + 14} ${y + 31})`} />
      {/* chair */}
      <rect x={x + DESK.w / 2 - 15} y={y + DESK.h + 14} width={30} height={26} rx={9} className="fp-chair" />
    </g>
  )
}

function Figure({ person, actor: a, home, status, selected, onClick }: {
  person: Person; actor: Actor; home: { x: number; y: number }; status?: PersonStatus; selected: boolean; onClick: (e: React.MouseEvent) => void
}) {
  const c = looks(person.id)
  const isWorking = working(status)
  const said = reply(status)
  const seated = !a.away && Math.abs(a.x - home.x) < 1 && Math.abs(a.y - home.y) < 1
  const cls = ['fp-person', a.walking && 'walking', seated && 'seated', seated && isWorking && 'typing', selected && 'selected'].filter(Boolean).join(' ')
  return (
    <g className={cls} style={{ transform: `translate(${a.x}px, ${a.y}px)`, transition: a.ms ? `transform ${a.ms}ms linear` : 'none' }}
       onClick={onClick} role="button" aria-label={`${person.name}, ${person.role}`}>
      <title>{`${person.name} · ${person.role}${isWorking ? ' · working' : ''}`}</title>
      <ellipse cx="0" cy="1" rx="13" ry="4" className="fp-shadow" />
      {selected && <ellipse cx="0" cy="1" rx="17" ry="6" className="fp-ring" />}
      <g transform={`scale(${a.facing}, 1)`}>
        <g className="fp-body">
          <rect className="fp-leg l" x="-6" y="-16" width="5" height="16" rx="2.5" fill="#3a4250" />
          <rect className="fp-leg r" x="1" y="-16" width="5" height="16" rx="2.5" fill="#3a4250" />
          <rect x="-9" y="-36" width="18" height="22" rx="7" fill={c.shirt} />
          <rect className="fp-arm l" x="-13" y="-34" width="5" height="16" rx="2.5" fill={c.shirt} />
          <rect className="fp-arm r" x="8" y="-34" width="5" height="16" rx="2.5" fill={c.shirt} />
          <circle cx="0" cy="-45" r="9" fill={c.skin} />
          <path d="M-9 -46 a9 9 0 0 1 18 0 q-4 -4 -9 -3 q-5 -1 -9 3z" fill={c.hair} />
          {a.bubble === '☕' || a.bubble === '💧' ? <rect x="9" y="-28" width="6" height="8" rx="1.5" fill={a.bubble === '☕' ? '#f4efe8' : '#cfe8f7'} stroke="#999" strokeWidth=".6" /> : null}
        </g>
      </g>
      <text y="16" className="fp-name">{person.name.split(' ')[0]}</text>
      {isWorking && seated && <text y="28" className="fp-status">working…</text>}
      {(said || a.bubble) && (
        <g className="fp-bubble" transform="translate(0,-64)">
          {said ? <>
            <rect x="-18" y="-22" width={Math.min(230, Math.min(said.length, 31) * 6.6 + 26)} height="22" rx="11" />
            <path d="M-6 -1 L-2 7 L4 -1z" className="tail" />
            <text x="-5" y="-7" className="left">{said.length > 30 ? said.slice(0, 30) + '…' : said}</text>
          </> : <>
            <rect x="-15" y="-24" width="30" height="24" rx="12" />
            <text y="-6" className="emoji">{a.bubble}</text>
          </>}
        </g>
      )}
    </g>
  )
}
