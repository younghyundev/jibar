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

const plain = (text) => text.toLowerCase().replace(/[\s-]/g, '')

/** What the search bar lists: branch tickets while it is empty, matches by number or title otherwise. */
export function search(query) {
  const wanted = plain(query)
  if (!wanted) return { byBranch: true, hits: tickets.filter((ticket) => ticket.repo) }
  return { byBranch: false, hits: tickets.filter((ticket) => plain(ticket.key).includes(wanted) || plain(word(ticket.name)).includes(wanted)) }
}

/** What stands over the rows. */
export const headingOf = ({ byBranch, hits }) => (byBranch ? word('branches') : hits.length ? '' : word('nothing'))

export function rowsHTML({ byBranch, hits }, chosen, { asOptions = false } = {}) {
  const role = (index) => (asOptions ? ` role="option" id="hit-${index}" aria-selected="${index === chosen}"` : '')
  return hits.map((hit, index) => `<div class="row${index === chosen ? ' chosen' : ''}" data-index="${index}"${role(index)}>${byBranch ? icon('git-branch') : icon('magnifying-glass')}<span><b>${word(hit.name)}</b><small>${hit.key} · ${byBranch ? hit.repo : word(hit.status)}</small></span>${icon('arrow-elbow-down-left')}</div>`).join('')
}
