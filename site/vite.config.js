import { defineConfig } from 'vite'
import { pages } from './pages.js'

export default defineConfig({
  base: '/',
  plugins: [pages()],
})
