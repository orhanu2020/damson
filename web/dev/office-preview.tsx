// Dev only: the office floor plan with sample people, to look at the drawing and the animation without the app.
import { useState } from 'react'
import { createRoot } from 'react-dom/client'
import { FloorPlan } from '../src/pages/office/FloorPlan'
import type { Company, PersonStatus } from '../src/types'
import '../src/theme.css'

const caps = ['Business Analysis', 'Design', 'Development', 'Development', 'Development', 'Test', 'Test', 'Deployment', 'Platform', 'Design']
const names = ['Emma Clarke', 'Daniel Brooks', 'Dave Hill', 'Sophie Turner', 'Liam Chen', 'Ally Ross', 'Mia Park', 'Olivia Hayes', 'Ryan Mitchell', 'Noah Reed']
const company: Company = {
  name: 'Damson A.Ş.',
  teams: [{ id: 't', name: 'All', members: names.map((n, i) => ({ id: 'p' + i, name: n, role: caps[i], skills: [], disabledTools: [], capability: caps[i] })) }],
  capabilities: Object.fromEntries(names.map((_, i) => ['p' + i, caps[i]])),
}
function Preview() {
  const [selected, setSelected] = useState<string[]>([])
  const status: Record<string, PersonStatus> = { p2: { working: {} }, p5: { working: {} }, p7: { replied: { _0: 'Deploy to qa is done.' } } }
  return <div style={{ padding: 20 }}><FloorPlan company={company} status={status} selected={selected}
    onSelect={id => setSelected(s => s.includes(id) ? [] : [id])} onSelectRoom={setSelected} /></div>
}
createRoot(document.getElementById('root')!).render(<Preview />)
