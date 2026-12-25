import en from './words/en.json'
import ko from './words/ko.json'

const WORDS = { ko, en }
const KEPT = 'jibar-language'
const listeners = []
const BASE = import.meta.env.BASE_URL
let current = 'ko'

/** Each language has a page of its own, so that a link shows it. A copy with relative addresses has only one. */
const addressOf = (language) => BASE + (language === 'ko' ? '' : `${language}/`)
const hasPages = BASE.startsWith('/')

/** The page's words in the language it is shown in. */
export const word = (key) => WORDS[current][key]
/** Calls `draw` now and again whenever the language changes. */
export function onLanguage(draw) { listeners.push(draw); draw() }

function show(language) {
  current = language
  const root = document.documentElement
  root.lang = language
  if (hasPages && location.pathname !== addressOf(language)) history.replaceState(history.state, '', addressOf(language) + location.search + location.hash)
  document.title = word('title')
  document.querySelector('meta[name=description]').content = word('description')
  for (const spot of document.querySelectorAll('[data-t]')) spot.textContent = word(spot.dataset.t)
  for (const spot of document.querySelectorAll('[data-t-label]')) spot.setAttribute('aria-label', word(spot.dataset.tLabel))
  for (const spot of document.querySelectorAll('[data-t-placeholder]')) spot.placeholder = word(spot.dataset.tPlaceholder)
  for (const draw of listeners) draw()
}

const isEnglishAddress = () => hasPages && location.pathname.startsWith(addressOf('en'))

/** English at the English address. The other one is where people arrive: an earlier choice, then Korean. */
function first() {
  if (isEnglishAddress()) return 'en'
  try { const kept = localStorage.getItem(KEPT); if (Object.hasOwn(WORDS, kept)) return kept } catch { /* storage may be turned off */ }
  return 'ko'
}

export function startLanguage(select) {
  select.value = first()
  select.addEventListener('change', () => {
    try { localStorage.setItem(KEPT, select.value) } catch { /* it still changes for this visit */ }
    show(select.value)
  })
  // Back and forward may lead to the other language's address.
  addEventListener('popstate', () => {
    const language = isEnglishAddress() ? 'en' : 'ko'
    if (hasPages && language !== current) { select.value = language; show(language) }
  })
  show(select.value)
}
