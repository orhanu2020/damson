import type { Company, Person } from '../../types'

/** The office floor: one room per capability, two rooms per row, a corridor between the columns and between the rows. */
export const STANDARD_ROOMS = ['Business Analysis', 'Design', 'Development', 'Test', 'Deployment', 'Platform']

export interface Pt { x: number; y: number }
export interface Desk { id: string; x: number; y: number }       // top-left of the desk
export interface Room {
  name: string
  index: number
  col: 0 | 1
  x: number; y: number; w: number; h: number
  people: Person[]
  desks: Desk[]
  /** The door is in the wall that faces the middle corridor. */
  doorX: number
  doorY: number
  /** Just inside the door. */
  insideX: number
  water: Pt
  coffee: Pt
  tint: string
}
export interface Layout {
  width: number
  height: number
  rooms: Room[]
  corridorX: number
  /** Where each person sits (their feet), by id. */
  homes: Record<string, Pt>
  roomOf: Record<string, number>
}

const MARGIN = 20, ROOM_W = 460, CORRIDOR_W = 84, CORRIDOR_H = 58
const PER_ROW = 3, DESK_W = 96, DESK_H = 44, DESK_GAP_X = 146, DESK_ROW_H = 116
const HEADER = 72, FOOTER = 92
const TINTS = ['#e9f1ea', '#eef0f7', '#f3efe6', '#eaf2f3', '#f4ece9', '#eff2e6', '#f1edf4', '#e8eff0']

export function roomsOf(company: Company): { name: string; people: Person[] }[] {
  const people = company.teams.flatMap(t => t.members)
  const by = new Map<string, Person[]>(STANDARD_ROOMS.map(n => [n, []]))
  for (const p of people) {
    const cap = company.capabilities[p.id] ?? 'General'
    by.set(cap, [...(by.get(cap) ?? []), p])
  }
  return [...by.entries()].map(([name, people]) => ({ name, people }))
}

export function layout(company: Company): Layout {
  const groups = roomsOf(company)
  const rows = Math.ceil(groups.length / 2)
  const heights = Array.from({ length: rows }, (_, r) => {
    const n = Math.max(groups[2 * r]?.people.length ?? 0, groups[2 * r + 1]?.people.length ?? 0, 1)
    return HEADER + Math.ceil(n / PER_ROW) * DESK_ROW_H + FOOTER
  })
  const corridorX = MARGIN + ROOM_W + CORRIDOR_W / 2
  const rooms: Room[] = []
  const homes: Record<string, Pt> = {}
  const roomOf: Record<string, number> = {}
  let y = MARGIN
  groups.forEach((g, i) => {
    const col = (i % 2) as 0 | 1
    const row = Math.floor(i / 2)
    if (col === 0 && row > 0) y += heights[row - 1] + CORRIDOR_H
    const x = MARGIN + col * (ROOM_W + CORRIDOR_W)
    const h = heights[row]
    const doorX = col === 0 ? x + ROOM_W : x
    const insideX = col === 0 ? x + ROOM_W - 22 : x + 22
    const desks: Desk[] = g.people.map((p, k) => {
      const dx = x + 42 + (k % PER_ROW) * DESK_GAP_X
      const dy = y + HEADER + Math.floor(k / PER_ROW) * DESK_ROW_H
      homes[p.id] = { x: dx + DESK_W / 2, y: dy + DESK_H + 44 }
      roomOf[p.id] = i
      return { id: p.id, x: dx, y: dy }
    })
    // Water and coffee along the bottom wall, near the door.
    const cornerX = col === 0 ? x + ROOM_W - 120 : x + 70
    rooms.push({
      name: g.name, index: i, col, x, y, w: ROOM_W, h, people: g.people, desks,
      doorX, doorY: y + h / 2, insideX,
      water: { x: cornerX, y: y + h - 26 }, coffee: { x: cornerX + 56, y: y + h - 26 },
      tint: TINTS[i % TINTS.length],
    })
  })
  const height = y + heights[rows - 1] + MARGIN
  return { width: MARGIN * 2 + ROOM_W * 2 + CORRIDOR_W, height, rooms, corridorX, homes, roomOf }
}

export const DESK = { w: DESK_W, h: DESK_H }
