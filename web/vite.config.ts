import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Dev: `npm run dev` proxies /api to the running Damson app (set DAMSON_PORT).
const port = process.env.DAMSON_PORT ?? '63441'

export default defineConfig({
  plugins: [react()],
  build: { outDir: 'dist', emptyOutDir: true, chunkSizeWarningLimit: 1500 },
  server: {
    proxy: {
      '/api': { target: `http://127.0.0.1:${port}`, ws: true, changeOrigin: true },
    },
  },
})
