import { defineConfig } from 'vite'
import { pages } from './pages.js'

export default defineConfig({
  base: '/jibar/',
  // three.js alone is larger than the default limit; it is loaded last, and only where it is used.
  build: { chunkSizeWarningLimit: 900 },
  plugins: [pages()],
})
