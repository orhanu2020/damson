import { useEffect } from 'react'
import { useStore } from './store'
import { navigate, usePath } from './router'
import { Sidebar } from './components/Sidebar'
import { Banners } from './components/Banners'
import { Office } from './pages/office/Office'
import { ProjectsHome } from './pages/projects/ProjectsHome'
import { ProjectPage } from './pages/projects/ProjectPage'
import { Agents } from './pages/agents/Agents'
import { Settings } from './pages/Settings'

export function App() {
  const { state, connection, toast, start } = useStore()
  const path = usePath()
  useEffect(() => { start() }, [start])
  useEffect(() => { if (path === '/' || path === '') navigate('/office') }, [path])

  if (connection === 'signedOut') return <SignedOut />
  if (!state) return <div className="empty">Connecting to Damson…</div>

  const [, section, id, tab] = path.split('/')
  let page
  if (section === 'projects' && id) page = <ProjectPage id={id} tab={tab || 'overview'} />
  else if (section === 'projects') page = <ProjectsHome />
  else if (section === 'agents') page = <Agents />
  else if (section === 'settings') page = <Settings />
  else page = <Office />

  return (
    <div className="app">
      <Sidebar path={path} />
      <main className="main">
        <Banners />
        {page}
      </main>
      {connection === 'reconnecting' && <div className="conn pill"><span className="dot waiting" /> Reconnecting…</div>}
      {toast && <div className="toast" role="status">{toast}</div>}
    </div>
  )
}

function SignedOut() {
  return (
    <div style={{ display: 'grid', placeItems: 'center', height: '100%' }}>
      <div className="card col" style={{ maxWidth: 420, textAlign: 'center', gap: 12 }}>
        <h1>Open Damson from the menu bar</h1>
        <p className="muted" style={{ margin: 0 }}>
          This page is not signed in. Click the Damson icon in the menu bar and choose <b>Open in browser</b>.
          If you reset browser access, every open tab has to be opened again that way.
        </p>
      </div>
    </div>
  )
}
