import { useCallback, useEffect, useMemo, useState } from 'react'
import {
  Background, Controls, MarkerType, MiniMap, ReactFlow, ReactFlowProvider, useNodesState, useReactFlow,
  type Connection, type Edge, type Node, type NodeChange,
} from '@xyflow/react'
import '@xyflow/react/dist/style.css'
import './process.css'
import { api } from '../../../api'
import { act, useStore } from '../../../store'
import { Icon } from '../../../components/Icon'
import { Confirm } from '../../../components/ui'
import { DOC, TILE, nodeTypes } from './nodes'
import { EdgePanel, NotePanel, StepPanel } from './panels'
import type { EdgeCondition, FlowSide, FlowStep, Project, StepKind } from '../../../types'

export type Op = Record<string, unknown> & { op: string }
export const useProcessOp = (projectID: string) =>
  useCallback((body: Op) => act(() => api.post<{ createdID?: string }>(`/api/projects/${projectID}/process`, body)), [projectID])

type Selection = { kind: 'step' | 'note' | 'edge'; id: string } | null

/** Where each document of a step sits: where the user put it, else in a row under the step (as in the app). */
function docPosition(step: FlowStep, docID: string, index: number, count: number) {
  if (docID === 'main' && step.docX !== undefined && step.docY !== undefined) return { x: step.docX, y: step.docY }
  const o = step.outputs.find(x => x.id === docID)
  if (o?.x !== undefined && o?.y !== undefined) return { x: o.x, y: o.y }
  const total = count * 86 - 8
  return { x: step.x + TILE / 2 - total / 2 + index * 86, y: step.y + TILE + 78 }
}

export function ProcessEditor({ project }: { project: Project }) {
  return <ReactFlowProvider><Editor project={project} /></ReactFlowProvider>
}

function Editor({ project: p }: { project: Project }) {
  const people = useStore(s => s.state!.company.teams.flatMap(t => t.members))
  const meta = useStore(s => s.meta)
  const op = useProcessOp(p.id)
  const flow = useReactFlow()
  const [sel, setSel] = useState<Selection>(null)
  const [adding, setAdding] = useState(false)
  const [resetting, setResetting] = useState(false)

  const built = useMemo(() => {
    const nodes: Node[] = []
    const edges: Edge[] = []
    const name = (id: string) => people.find(x => x.id === id)?.name.split(' ')[0] ?? id
    for (const s of p.steps) {
      const info = p.stepInfo[s.id]
      nodes.push({ id: s.id, type: 'step', position: { x: s.x, y: s.y }, data: { step: s, info, crew: (info?.crew ?? []).map(name).join(', ') } })
      const docs = [...(info?.outputFile ? [{ id: 'main', path: info.outputFile }] : []), ...s.outputs.map(o => ({ id: o.id, path: o.path }))]
      docs.forEach((d, i) => {
        const id = `doc:${s.id}|${d.id}`
        nodes.push({ id, type: 'doc', position: docPosition(s, d.id, i, docs.length), data: { path: d.path, primary: d.id === 'main', readers: 0 }, selectable: true })
        edges.push({ id: `w:${id}`, source: s.id, sourceHandle: 'out-bottom', target: id, targetHandle: 'in', style: { strokeDasharray: '2 4', opacity: .5 }, selectable: false })
        for (const reader of p.steps.filter(r => r.inputs.some(inp => inp.step === s.id && inp.file === d.path))) {
          edges.push({ id: `r:${id}>${reader.id}`, source: id, sourceHandle: 'out', target: reader.id, targetHandle: 'in-top', selectable: false,
                       style: { stroke: 'var(--info)', strokeDasharray: '6 4' }, markerEnd: { type: MarkerType.ArrowClosed, color: 'var(--info)' } })
        }
      })
    }
    for (const n of p.notes) {
      nodes.push({ id: `note:${n.id}`, type: 'note', position: { x: n.x, y: n.y }, style: { width: n.width, height: n.height }, zIndex: -1,
                   data: { note: n, onResized: (w: number, h: number) => op({ op: 'editNote', noteID: n.id, width: w, height: h }) } })
    }
    for (const e of p.edges) {
      const from = p.steps.find(s => s.id === e.from)
      const canFail = from ? p.stepInfo[from.id]?.canFail : false
      const side = e.fromSide ?? 'right'
      const color = e.condition === 'pass' ? 'var(--pass)' : e.condition === 'fail' ? 'var(--fail)' : 'var(--muted)'
      const label = [e.condition !== 'always' ? (e.condition === 'pass' ? 'on pass' : 'on fail') : '', e.loop ? `rework${e.rounds ? ` ×${e.rounds}` : ''}` : '', e.label].filter(Boolean).join(' · ')
      edges.push({
        id: `e:${e.from}->${e.to}`, source: e.from, target: e.to,
        sourceHandle: canFail && e.condition !== 'always' && side === 'right' ? `${e.condition}-right` : `out-${side}`,
        targetHandle: `in-${e.toSide ?? 'left'}`, label, type: 'smoothstep',
        style: { stroke: color, strokeWidth: 2, strokeDasharray: e.loop ? '7 5' : undefined },
        markerEnd: { type: MarkerType.ArrowClosed, color }, labelBgStyle: { fill: 'var(--card)' }, labelStyle: { fill: color },
        selected: sel?.kind === 'edge' && sel.id === `${e.from}->${e.to}`,
      })
    }
    return { nodes, edges }
  }, [p, people, op, sel])

  const [nodes, setNodes, onNodesChangeBase] = useNodesState(built.nodes)
  // Server data wins, but keep what React Flow measured (nodes stay hidden until measured) and the selection.
  useEffect(() => {
    setNodes(prev => built.nodes.map(n => {
      const old = prev.find(o => o.id === n.id)
      return { ...n, measured: old?.measured, width: old?.width, height: old?.height,
               selected: (sel?.kind === 'step' && n.id === sel.id) || (sel?.kind === 'note' && n.id === `note:${sel.id}`) }
    }))
  }, [built.nodes, sel, setNodes])

  const onNodesChange = useCallback((changes: NodeChange[]) => onNodesChangeBase(changes.filter(c => c.type !== 'remove')), [onNodesChangeBase])

  const onNodeDragStop = useCallback((_: unknown, node: Node, dragged: Node[]) => {
    for (const n of dragged.length ? dragged : [node]) {
      const { x, y } = n.position
      if (n.type === 'step') op({ op: 'moveStep', stepID: n.id, x: Math.max(0, x), y: Math.max(0, y) })
      else if (n.type === 'note') op({ op: 'editNote', noteID: n.id.slice(5), x, y })
      else if (n.type === 'doc') { const [stepID, docID] = n.id.slice(4).split('|'); op({ op: 'moveDocument', stepID, docID, x, y }) }
    }
  }, [op])

  const onConnect = useCallback((c: Connection) => {
    if (!c.source || !c.target || c.source === c.target || c.source.startsWith('doc:') || c.target.startsWith('doc:')) return
    const [cond, fromSide] = (c.sourceHandle ?? 'out-right').split('-')
    const toSide = (c.targetHandle ?? 'in-left').split('-')[1]
    op({ op: 'connect', from: c.source, to: c.target, condition: (cond === 'out' ? 'always' : cond) as EdgeCondition,
         fromSide: fromSide as FlowSide, toSide: toSide as FlowSide })
  }, [op])

  const onDelete = useCallback(({ nodes: ns, edges: es }: { nodes: Node[]; edges: Edge[] }) => {
    for (const n of ns) {
      if (n.type === 'step') op({ op: 'removeStep', stepID: n.id })
      else if (n.type === 'note') op({ op: 'removeNote', noteID: n.id.slice(5) })
      else if (n.type === 'doc') { const [stepID, docID] = n.id.slice(4).split('|'); if (docID !== 'main') op({ op: 'removeOutput', stepID, docID }) }
    }
    for (const e of es) if (e.id.startsWith('e:')) op({ op: 'setEdge', edgeID: e.id.slice(2), remove: true })
    setSel(null)
  }, [op])

  const centre = () => {
    const el = document.querySelector('.canvas')!.getBoundingClientRect()
    return flow.screenToFlowPosition({ x: el.left + el.width / 2 - TILE / 2, y: el.top + el.height / 2 - TILE / 2 })
  }
  const addStep = async (kind: StepKind) => {
    setAdding(false)
    const pos = centre()
    const r = await op({ op: 'addStep', kind, x: Math.round(pos.x), y: Math.round(pos.y) })
    if (r?.createdID) setSel({ kind: 'step', id: r.createdID })
  }
  const addNote = async () => {
    const pos = centre()
    const r = await op({ op: 'addNote', x: Math.round(pos.x), y: Math.round(pos.y) })
    if (r?.createdID) setSel({ kind: 'note', id: r.createdID })
  }

  const step = sel?.kind === 'step' ? p.steps.find(s => s.id === sel.id) : undefined
  const note = sel?.kind === 'note' ? p.notes.find(n => n.id === sel.id) : undefined
  const edge = sel?.kind === 'edge' ? p.edges.find(e => `${e.from}->${e.to}` === sel.id) : undefined

  return (
    <div className="process">
      <div className="canvas">
        <div className="toolbar">
          <div style={{ position: 'relative' }}>
            <button className="btn small" disabled={p.running} onClick={() => setAdding(!adding)}><Icon name="plus" size={14} /> Add step</button>
            {adding && <div className="card col" style={{ position: 'absolute', top: 32, left: 0, zIndex: 10, padding: 6, gap: 2, width: 220 }}>
              {meta?.stepKinds.map(k => <button key={k.kind} className="nav small" onClick={() => addStep(k.kind)}>{k.title}</button>)}</div>}
          </div>
          <button className="btn small" onClick={addNote}><Icon name="note" size={14} /> Add note</button>
          <button className="btn small" disabled={p.running} onClick={() => op({ op: 'arrangeSteps' })}><Icon name="layout" size={14} /> Tidy up</button>
          <button className="btn small" disabled={p.running} onClick={() => setResetting(true)}><Icon name="refresh" size={14} /> Reset process</button>
        </div>
        <ReactFlow
          nodes={nodes} edges={built.edges} nodeTypes={nodeTypes}
          onNodesChange={onNodesChange} onNodeDragStop={onNodeDragStop} onConnect={onConnect} onDelete={onDelete}
          onNodeClick={(_, n) => setSel(n.type === 'step' ? { kind: 'step', id: n.id } : n.type === 'note' ? { kind: 'note', id: n.id.slice(5) } : null)}
          onEdgeClick={(_, e) => setSel(e.id.startsWith('e:') ? { kind: 'edge', id: e.id.slice(2) } : null)}
          onPaneClick={() => setSel(null)}
          deleteKeyCode={p.running ? null : ['Backspace', 'Delete']}
          fitView fitViewOptions={{ padding: 0.2 }} minZoom={0.2} maxZoom={2} proOptions={{ hideAttribution: true }}
          connectionRadius={30}
        >
          <Background gap={20} size={1} />
          <Controls showInteractive={false} />
          <MiniMap pannable zoomable nodeStrokeWidth={2} style={{ width: 150, height: 100 }} />
        </ReactFlow>
      </div>
      <div className="panel card">
        {step ? <StepPanel project={p} step={step} op={op} onSelect={setSel} />
          : note ? <NotePanel note={note} op={op} onDone={() => setSel(null)} />
          : edge ? <EdgePanel project={p} edge={edge} op={op} onDone={() => setSel(null)} />
          : <div className="col small muted">
              <h3 style={{ color: 'var(--text)' }}>Process</h3>
              <div>Drag a step to move it. Drag from a dot on one step to another step to connect them. Steps that can fail have a green (pass) and a red (fail) dot on the right.</div>
              <div><b>Documents</b> under a step are its outputs. Choose a step's inputs (files other steps wrote) in its settings. A blue dashed arrow shows a document being read by a step.</div>
              <div>Click a step, arrow or note to change it here. Select and press Delete to remove it.</div>
              {p.running && <div style={{ color: 'var(--warn)' }}>The project is running: you can move things and edit notes; other changes wait until it stops.</div>}
            </div>}
      </div>
      {resetting && <Confirm title="Reset the process?" danger action="Reset" message="Back to the standard delivery process. Your steps, arrows and progress are replaced."
        onClose={() => setResetting(false)} onConfirm={() => { op({ op: 'resetProcess' }); setSel(null) }} />}
    </div>
  )
}

export { DOC }
