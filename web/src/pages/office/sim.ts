import type { Layout, Pt } from './layout'

export interface Actor {
  x: number
  y: number
  /** How long the move to (x, y) takes, in ms (0: jump). */
  ms: number
  walking: boolean
  facing: 1 | -1
  bubble?: string
  away: boolean
}

type Listener = () => void
const sleep = (ms: number) => new Promise(r => setTimeout(r, ms))
const pick = <T,>(a: T[]): T | undefined => a[Math.floor(Math.random() * a.length)]
const SPEED = 85 // px per second

/**
 * The office's little life: free people get water or coffee, visit a teammate's desk, or meet someone in the corridor.
 * People who are working or selected stay (or go back) to their desks.
 */
export class OfficeSim {
  private actors: Record<string, Actor> = {}
  private snapshot: Record<string, Actor> = {}
  private listeners = new Set<Listener>()
  private busy = new Set<string>()
  private timer: ReturnType<typeof setInterval> | null = null
  private layout: Layout | null = null
  /** Set by the page: true for people who must stay at their desk (working, selected). */
  pinned: (id: string) => boolean = () => false

  subscribe = (l: Listener) => { this.listeners.add(l); return () => { this.listeners.delete(l) } }
  getSnapshot = () => this.snapshot
  private emit() { this.snapshot = { ...this.actors }; this.listeners.forEach(l => l()) }
  private set(id: string, patch: Partial<Actor>) { this.actors[id] = { ...this.actors[id], ...patch }; this.emit() }

  configure(l: Layout) {
    this.layout = l
    for (const [id, home] of Object.entries(l.homes)) {
      const a = this.actors[id]
      // A new person, or someone whose desk moved while they sat: go straight to the (new) desk.
      if (!a || (!this.busy.has(id) && (a.x !== home.x || a.y !== home.y))) {
        this.actors[id] = { x: home.x, y: home.y, ms: 0, walking: false, facing: 1, away: false }
      }
    }
    for (const id of Object.keys(this.actors)) if (!l.homes[id]) delete this.actors[id]
    this.emit()
  }

  start() {
    if (this.timer) return
    this.timer = setInterval(() => this.trigger(), 3800)
  }

  stop() {
    if (this.timer) clearInterval(this.timer)
    this.timer = null
  }

  private trigger() {
    const l = this.layout
    if (!l || this.busy.size >= 4 || document.hidden) return
    const free = Object.keys(l.homes).filter(id => !this.busy.has(id) && !this.pinned(id))
    const a = pick(free)
    if (!a) return
    const roll = Math.random() * 100
    const mates = free.filter(b => b !== a && l.roomOf[b] === l.roomOf[a])
    if (roll < 38) this.drink(a)
    else if (roll < 68) { const b = pick(free.filter(b => b !== a)); if (b) this.meet(a, b); else this.drink(a) }
    else if (mates.length) this.visit(a, pick(mates)!)
    else this.drink(a)
  }

  /** Walks through the points; stops early if the person gets work or is selected (when abortable). Returns the points reached. */
  private async walk(id: string, points: Pt[], abortable: boolean): Promise<Pt[]> {
    const reached: Pt[] = []
    for (const p of points) {
      if (abortable && this.pinned(id)) break
      const a = this.actors[id]
      if (!a) break
      const dist = Math.hypot(p.x - a.x, p.y - a.y)
      const ms = Math.max(150, (dist / SPEED) * 1000)
      this.set(id, { x: p.x, y: p.y, ms, walking: true, away: true, facing: Math.abs(p.x - a.x) > 1 ? (p.x > a.x ? 1 : -1) : a.facing })
      await sleep(ms + 30)
      reached.push(p)
    }
    if (this.actors[id]) this.set(id, { walking: false })
    return reached
  }

  private async goHome(id: string, via: Pt[]) {
    const home = this.layout?.homes[id]
    if (!home) return
    await this.walk(id, [...via.slice(0, -1).reverse(), home], false)
    if (this.actors[id]) this.set(id, { away: false, facing: 1 })
  }

  /** Out of the chair into the aisle below the desk row, then along it toward the door side. */
  private toDoorSide(id: string): Pt[] {
    const l = this.layout!, home = l.homes[id], room = l.rooms[l.roomOf[id]]
    const aisle = home.y + 18
    return [{ x: home.x, y: aisle }, { x: room.insideX, y: aisle }]
  }

  private async drink(a: string) {
    const l = this.layout!, room = l.rooms[l.roomOf[a]]
    const coffee = Math.random() < 0.5
    const spot = coffee ? room.coffee : room.water
    const path = [...this.toDoorSide(a), { x: room.insideX, y: spot.y - 6 }, { x: spot.x, y: spot.y - 6 }]
    this.busy.add(a)
    const reached = await this.walk(a, path, true)
    if (reached.length === path.length) {
      this.set(a, { bubble: coffee ? '☕' : '💧' })
      await sleep(3000 + Math.random() * 2500)
      this.set(a, { bubble: undefined })
    }
    await this.goHome(a, reached)
    this.busy.delete(a)
  }

  /** Two people meet in the middle corridor (from rooms in any row) and chat. */
  private async meet(a: string, b: string) {
    const l = this.layout!
    const ra = l.rooms[l.roomOf[a]], rb = l.rooms[l.roomOf[b]]
    // Somewhere along the corridor between their doors, away from the doorways.
    const y = (ra.doorY + rb.doorY) / 2 + (Math.random() < 0.5 ? -1 : 1) * (50 + Math.random() * 40)
    const route = (id: string, r: typeof ra, dx: number): Pt[] =>
      [...this.toDoorSide(id), { x: r.insideX, y: r.doorY }, { x: l.corridorX, y: r.doorY }, { x: l.corridorX + dx, y }]
    const pa = route(a, ra, -15), pb = route(b, rb, 15)
    this.busy.add(a); this.busy.add(b)
    const [va, vb] = await Promise.all([this.walk(a, pa, true), this.walk(b, pb, true)])
    if (va.length === pa.length && vb.length === pb.length) {
      this.set(a, { bubble: '💬', facing: 1 }); this.set(b, { bubble: '💬', facing: -1 })
      await sleep(4000 + Math.random() * 4000)
      this.set(a, { bubble: undefined }); this.set(b, { bubble: undefined })
    }
    await Promise.all([this.goHome(a, va), this.goHome(b, vb)])
    this.busy.delete(a); this.busy.delete(b)
  }

  /** Walk over to a teammate's desk for a word. */
  private async visit(a: string, b: string) {
    const l = this.layout!, ha = l.homes[a], hb = l.homes[b]
    const side = ha.x <= hb.x ? -38 : 38
    const aisle = Math.max(ha.y, hb.y) + 18
    const path = [{ x: ha.x, y: aisle }, { x: hb.x + side, y: aisle }, { x: hb.x + side, y: hb.y + 6 }]
    this.busy.add(a); this.busy.add(b)
    const reached = await this.walk(a, path, true)
    if (reached.length === path.length) {
      this.set(a, { bubble: '💬', facing: side < 0 ? 1 : -1 }); this.set(b, { bubble: '💬' })
      await sleep(3000 + Math.random() * 3000)
      this.set(a, { bubble: undefined }); this.set(b, { bubble: undefined })
    }
    await this.goHome(a, reached)
    this.busy.delete(a); this.busy.delete(b)
  }
}
