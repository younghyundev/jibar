import { icon } from './icons.js'
import { word } from './language.js'

export const STATUSES = ['todo', 'doing', 'review', 'done']

/** Made-up tickets, the same kind the app's demo mode shows. `name` and `status` are keys of the page's words. */
const tickets = [
  { key: 'DEMO-3', name: 'login', repo: 'web', status: 'todo' },
  { key: 'DEMO-4', name: 'settings', repo: 'admin', status: 'doing' },
  { key: 'DEMO-9', name: 'notes', repo: null, status: 'todo' },
  { key: 'DEMO-7', name: 'files', repo: null, status: 'review' },
]

const wordsOf = (text) => text.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean)

/** As in the app: branch tickets while it is empty, then a whole number, or the start of words in the title. */
export function search(query) {
  const text = query.trim().toLowerCase(), wanted = wordsOf(query)
  if (!text) return { byBranch: true, hits: tickets.filter((ticket) => ticket.repo) }
  return { byBranch: false, hits: tickets.filter((ticket) => { const key = ticket.key.toLowerCase(), title = wordsOf(word(ticket.name)); return text === key || text === key.split('-')[1] || (wanted.length > 0 && wanted.every((part) => title.some((each) => each.startsWith(part)))) }) }
}

/** What stands over the rows. */
export const headingOf = ({ byBranch, hits }) => (byBranch ? word('branches') : hits.length ? '' : word('nothing'))

export function rowsHTML({ byBranch, hits }, chosen, { asOptions = false } = {}) {
  const role = (index) => (asOptions ? ` role="option" id="hit-${index}" aria-selected="${index === chosen}"` : '')
  return hits.map((hit, index) => `<div class="row${index === chosen ? ' chosen' : ''}" data-index="${index}"${role(index)}>${byBranch ? icon('git-branch') : `<i class="dot ${hit.status}"></i>`}<span><b>${word(hit.name)}</b><small>${hit.key} · ${byBranch ? hit.repo : word(hit.status)}</small></span>${icon('arrow-elbow-down-left')}</div>`).join('')
}
