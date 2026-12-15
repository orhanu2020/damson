// Shapes of the Damson API (see Sources/DamsonServer/DTO.swift).

export type StepStatus = 'pending' | 'running' | 'waiting' | 'done' | 'failed' | 'rejected' | 'skipped'
export type StepKind = 'requirements' | 'design' | 'build' | 'review' | 'approval' | 'provision' | 'deploy' | 'test' | 'task'
export type EdgeCondition = 'always' | 'pass' | 'fail'
export type FlowSide = 'top' | 'right' | 'bottom' | 'left'
export type ProjectMode = 'auto' | 'manual' | 'acceptEdits' | 'plan' | 'bypass'

export interface FlowOutput { id: string; path: string; note: string; x?: number; y?: number }
export interface FlowInput { step: string; file: string }

export interface FlowStep {
  id: string
  kind: StepKind
  env?: string
  status: StepStatus
  agentName: string
  summary: string
  error: string
  note: string
  name: string
  x: number
  y: number
  customRole?: string
  agentIDs: string[]
  extra: string
  outputName: string
  badVerdict: boolean
  round: number
  feedback: string
  about: string
  outputs: FlowOutput[]
  inputs: FlowInput[]
  docX?: number
  docY?: number
}

export interface FlowEdge {
  id?: string
  from: string
  to: string
  condition: EdgeCondition
  label: string
  loop: boolean
  rounds: number
  fromSide?: FlowSide
  toSide?: FlowSide
}

export interface FlowNote { id: string; text: string; x: number; y: number; width: number; height: number; color: 'yellow' | 'blue' | 'green' | 'pink' }
export interface EnvSettings { name: string; target: string; options: Record<string, string> }

export interface StepInfo {
  title: string
  outputFile?: string
  role?: string
  roleTitle?: string
  canFail: boolean
  crew: string[]
  gateWarning?: string
  report?: string
}

export interface Project {
  id: string
  name: string
  brief: string
  folder: string
  createdAt: string
  steps: FlowStep[]
  edges: FlowEdge[]
  environments: EnvSettings[]
  notes: FlowNote[]
  mode: ProjectMode
  running: boolean
  finished: boolean
  examples: string[]
  links: string[]
  missingRoles: string[]
  stepInfo: Record<string, StepInfo>
  order: string[]
  environmentSummaries: Record<string, string>
  tasks: BacklogTask[]
  sprints: Sprint[]
  /** In how many sprints the backlog should be done. */
  plannedSprints: number
  /** How many tasks the next sprint takes. */
  nextSprintSize: number
  team: TeamState
  kickoffDone: ('analysis' | 'design')[]
  pauseReason: string
  board: Record<BoardColumn, string[]>
  sprint?: number
  activeSteps: string[]
}

export type TeamState = 'notStarted' | 'kickoff' | 'ready' | 'running' | 'paused' | 'idle'
export type BoardColumn = 'backlog' | 'todo' | 'inProgress' | 'testing' | 'done'
export interface BacklogTask {
  id: string
  title: string
  description: string
  origin: 'kickoff' | 'user'
  state: 'backlog' | 'sprint' | 'done' | 'dropped'
  sprint?: number
  returnedCount: number
  returnReason: string
  history: string[]
}
export interface Sprint { number: number; taskIDs: string[]; result?: 'done' | 'returned'; reason: string; startedAt: string; endedAt?: string }

export interface Person {
  id: string
  name: string
  role: string
  skills: string[]
  model?: string
  disabledTools: string[]
  capability: string
}
export interface Team { id: string; name: string; members: Person[] }
export interface Company { name: string; teams: Team[]; capabilities: Record<string, string>; homeTeamID?: string }

export type PersonStatus = { working: Record<string, never> } | { replied: { _0: string } }

export interface ChatMessage {
  id: string
  kind: 'user' | 'assistant' | 'system' | 'tool'
  text: string
  date: string
  images: string[]
}

export interface ApprovalRequest { id: string; taskID: string; subtaskID: string; tool: string; summary: string; createdAt: string }

export interface ModelRoute { provider: string; model: string; thinking?: boolean }
export interface Settings {
  routing: { routes: Record<string, ModelRoute> }
  verbosity: string
  style: string
  soundsEnabled: boolean
  soundOnNeedsInput: boolean
  trustLevel: string
  workspacePath: string
  ollamaURL: string
  webPort?: number
  [key: string]: unknown
}

export interface Skill { id: string; name: string; description: string; plugin?: string }

export interface State {
  projects: Project[]
  projectLogs: Record<string, string[]>
  running: string[]
  company: Company
  personStatus: Record<string, PersonStatus>
  personChats: Record<string, ChatMessage[]>
  personResponding: string[]
  approvals: ApprovalRequest[]
  settings: Settings
  skills: Skill[]
  notice: string
  mcpLog: string[]
  ollamaModels: string[]
}

export interface Meta {
  stepKinds: { kind: StepKind; title: string; role?: string; canFail: boolean }[]
  roles: { id: string; title: string }[]
  deployTargets: { id: string; title: string; options: { key: string; label: string; placeholder: string }[] }[]
  modes: { id: ProjectMode; title: string; summary: string; detail: string }[]
  edgeConditions: { id: EdgeCondition; title: string }[]
  tools: { name: string; description: string }[]
  claudeModels: string[]
  agentRoles: { id: string; title: string }[]
}

export type ServerEvent =
  | { type: 'hello'; payload: { version: number } }
  | { type: 'project.updated'; payload: Project }
  | { type: 'project.removed'; payload: { id: string } }
  | { type: 'project.log'; payload: { projectID: string; line: string } }
  | { type: 'person.status'; payload: { personID: string; status: PersonStatus | null } }
  | { type: 'chat.message'; payload: { personID: string; message: ChatMessage } }
  | { type: 'chat.cleared'; payload: { personID: string } }
  | { type: 'company.updated'; payload: Company }
  | { type: 'approval.requested'; payload: ApprovalRequest }
  | { type: 'approval.resolved'; payload: { id: string } }
  | { type: 'settings.updated'; payload: Settings }
  | { type: 'notice'; payload: { text: string } }
