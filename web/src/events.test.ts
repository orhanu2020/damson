import { describe, expect, it } from 'vitest'
import { applyEvent } from './events'
import type { ChatMessage, Project, State } from './types'

const project = (id: string, name = id): Project => ({
  id, name, brief: '', folder: '/tmp/' + id, createdAt: '', steps: [], edges: [], environments: [], notes: [],
  mode: 'auto', running: false, finished: false, examples: [], links: [], missingRoles: [], stepInfo: {}, order: [], environmentSummaries: {},
  tasks: [], sprints: [], plannedSprints: 3, nextSprintSize: 0, team: 'notStarted', kickoffDone: [], pauseReason: '',
  board: { backlog: [], todo: [], inProgress: [], testing: [], done: [] }, activeSteps: [],
})
const msg = (id: string, text: string): ChatMessage => ({ id, kind: 'assistant', text, date: '', images: [] })
const base = (): State => ({
  projects: [project('a')], projectLogs: {}, running: [], company: { name: 'C', teams: [], capabilities: {} }, personStatus: {},
  personChats: {}, personResponding: [], approvals: [], settings: {} as State['settings'], skills: [], notice: '',
  mcpLog: [], ollamaModels: [],
})

describe('applyEvent', () => {
  it('replaces a project by id and prepends a new one', () => {
    let s = applyEvent(base(), { type: 'project.updated', payload: project('a', 'renamed') })
    expect(s.projects.map(p => p.name)).toEqual(['renamed'])
    s = applyEvent(s, { type: 'project.updated', payload: { ...project('b'), running: true } })
    expect(s.projects.map(p => p.id)).toEqual(['b', 'a'])
    expect(s.running).toEqual(['b'])
  })

  it('removes a project and its log', () => {
    let s = applyEvent(base(), { type: 'project.log', payload: { projectID: 'a', line: 'x' } })
    s = applyEvent(s, { type: 'project.removed', payload: { id: 'a' } })
    expect(s.projects).toEqual([])
    expect(s.projectLogs.a).toBeUndefined()
  })

  it('appends log lines and keeps the last 300', () => {
    let s = base()
    for (let i = 0; i < 305; i++) s = applyEvent(s, { type: 'project.log', payload: { projectID: 'a', line: String(i) } })
    expect(s.projectLogs.a.length).toBe(300)
    expect(s.projectLogs.a[299]).toBe('304')
  })

  it('upserts chat messages by id so a streaming reply stays one bubble', () => {
    let s = applyEvent(base(), { type: 'chat.message', payload: { personID: 'p', message: msg('m1', 'Hel') } })
    s = applyEvent(s, { type: 'chat.message', payload: { personID: 'p', message: msg('m1', 'Hello there') } })
    s = applyEvent(s, { type: 'chat.message', payload: { personID: 'p', message: msg('m2', 'More') } })
    expect(s.personChats.p.map(m => m.text)).toEqual(['Hello there', 'More'])
    s = applyEvent(s, { type: 'chat.cleared', payload: { personID: 'p' } })
    expect(s.personChats.p).toBeUndefined()
  })

  it('sets and clears person status', () => {
    let s = applyEvent(base(), { type: 'person.status', payload: { personID: 'p', status: { working: {} } } })
    expect(s.personStatus.p).toEqual({ working: {} })
    s = applyEvent(s, { type: 'person.status', payload: { personID: 'p', status: null } })
    expect(s.personStatus.p).toBeUndefined()
  })

  it('tracks approvals without duplicates', () => {
    const a = { id: 'x', taskID: 't', subtaskID: 's', tool: 'shell', summary: 'ls', createdAt: '' }
    let s = applyEvent(base(), { type: 'approval.requested', payload: a })
    s = applyEvent(s, { type: 'approval.requested', payload: a })
    expect(s.approvals.length).toBe(1)
    s = applyEvent(s, { type: 'approval.resolved', payload: { id: 'x' } })
    expect(s.approvals).toEqual([])
  })

  it('replaces settings, company and notice', () => {
    let s = applyEvent(base(), { type: 'settings.updated', payload: { workspacePath: '/w' } as State['settings'] })
    s = applyEvent(s, { type: 'company.updated', payload: { name: 'New', teams: [], capabilities: {} } })
    s = applyEvent(s, { type: 'notice', payload: { text: 'hi' } })
    expect([s.settings.workspacePath, s.company.name, s.notice]).toEqual(['/w', 'New', 'hi'])
  })
})
