import type { ServerEvent, State } from './types'

const LOG_LIMIT = 300

/** Applies one server event to the state. Pure: returns a new state. */
export function applyEvent(s: State, e: ServerEvent): State {
  switch (e.type) {
    case 'hello':
      return s
    case 'project.updated': {
      const p = e.payload
      const exists = s.projects.some(x => x.id === p.id)
      const projects = exists ? s.projects.map(x => (x.id === p.id ? p : x)) : [p, ...s.projects]
      const running = p.running ? [...new Set([...s.running, p.id])] : s.running.filter(id => id !== p.id)
      return { ...s, projects, running }
    }
    case 'project.removed': {
      const { [e.payload.id]: _gone, ...projectLogs } = s.projectLogs
      return { ...s, projects: s.projects.filter(p => p.id !== e.payload.id), projectLogs, running: s.running.filter(id => id !== e.payload.id) }
    }
    case 'project.log': {
      const { projectID, line } = e.payload
      const lines = [...(s.projectLogs[projectID] ?? []), line].slice(-LOG_LIMIT)
      return { ...s, projectLogs: { ...s.projectLogs, [projectID]: lines } }
    }
    case 'person.status': {
      const { personID, status } = e.payload
      const personStatus = { ...s.personStatus }
      if (status) personStatus[personID] = status
      else delete personStatus[personID]
      return { ...s, personStatus }
    }
    case 'chat.message': {
      const { personID, message } = e.payload
      const list = s.personChats[personID] ?? []
      const i = list.findIndex(m => m.id === message.id)
      const next = i >= 0 ? list.map((m, j) => (j === i ? message : m)) : [...list, message]
      return { ...s, personChats: { ...s.personChats, [personID]: next } }
    }
    case 'chat.cleared': {
      const { [e.payload.personID]: _gone, ...personChats } = s.personChats
      return { ...s, personChats }
    }
    case 'company.updated':
      return { ...s, company: e.payload }
    case 'approval.requested':
      return s.approvals.some(a => a.id === e.payload.id) ? s : { ...s, approvals: [...s.approvals, e.payload] }
    case 'approval.resolved':
      return { ...s, approvals: s.approvals.filter(a => a.id !== e.payload.id) }
    case 'settings.updated':
      return { ...s, settings: e.payload }
    case 'notice':
      return { ...s, notice: e.payload.text }
  }
}
