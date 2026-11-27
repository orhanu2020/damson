import { Handle, NodeResizer, Position, type NodeProps } from '@xyflow/react'
import { Icon, stepIcon } from '../../../components/Icon'
import type { FlowNote, FlowStep, StepInfo } from '../../../types'

export const TILE = 104
export const DOC = { w: 78, h: 88 }

const sides: [string, Position][] = [['top', Position.Top], ['right', Position.Right], ['bottom', Position.Bottom], ['left', Position.Left]]

export type StepData = { step: FlowStep; info?: StepInfo; crew: string }

/** A step tile: icon, title, who does it, status. Dots on every side connect; branching steps have pass and fail on the right. */
export function StepNode({ data, selected }: NodeProps & { data: StepData }) {
  const { step, info, crew } = data
  const color = { running: 'var(--info)', waiting: 'var(--warn)', done: 'var(--online)', failed: 'var(--danger)', rejected: 'var(--danger)' }[step.status as string]
  return (
    <div className={`step-node${selected ? ' selected' : ''}${step.kind === 'approval' ? ' gate' : ''}`} style={color ? { borderColor: color } : undefined}>
      {sides.map(([id, pos]) => <Handle key={'in-' + id} id={'in-' + id} type="target" position={pos} className="h-in" />)}
      {sides.map(([id, pos]) => (info?.canFail && id === 'right') ? null
        : <Handle key={'out-' + id} id={'out-' + id} type="source" position={pos} className="h-out" />)}
      {info?.canFail && <>
        <Handle id="pass-right" type="source" position={Position.Right} className="h-pass" style={{ top: '35%' }} title="On pass" />
        <Handle id="fail-right" type="source" position={Position.Right} className="h-fail" style={{ top: '68%' }} title="On fail" />
      </>}
      <Icon name={stepIcon(step.kind)} size={22} />
      <div className="step-title">{info?.title ?? step.id}</div>
      <div className="step-crew">{step.kind === 'approval' ? 'you decide' : crew || 'no agent'}</div>
      {step.status !== 'pending' && <span className={`dot ${step.status}`} style={{ position: 'absolute', top: 6, right: 6 }} />}
      {step.round > 0 && <span className="pill" style={{ position: 'absolute', top: -10, left: 6, fontSize: 10 }}>round {step.round}</span>}
    </div>
  )
}

export type DocData = { path: string; primary: boolean; readers: number }

/** A document a step writes. Drag it anywhere; a blue dashed arrow shows each step that reads it. */
export function DocNode({ data, selected }: NodeProps & { data: DocData }) {
  return (
    <div className={`doc-node${selected ? ' selected' : ''}`} title={data.path}>
      <Handle id="in" type="target" position={Position.Top} className="h-hidden" />
      <Handle id="out" type="source" position={Position.Bottom} className="h-hidden" />
      <Icon name="doc" size={26} />
      <div className="doc-name">{data.path.split('/').pop()}</div>
    </div>
  )
}

export type NoteData = { note: FlowNote; onResized: (w: number, h: number) => void }

export function NoteNode({ data, selected }: NodeProps & { data: NoteData }) {
  return (
    <>
      <NodeResizer isVisible={selected} minWidth={120} minHeight={60} onResizeEnd={(_, p) => data.onResized(p.width, p.height)} />
      <div className={`note-node note-${data.note.color}`}>{data.note.text || <span className="muted">Empty note</span>}</div>
    </>
  )
}

export const nodeTypes = { step: StepNode, doc: DocNode, note: NoteNode }
