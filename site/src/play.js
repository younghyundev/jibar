import { icon } from './icons.js'
import { onLanguage, word } from './language.js'
import { headingOf, rowsHTML, search, STATUSES } from './tickets.js'

const $ = (id) => document.getElementById(id)

/** The search bar people can really type into. */
export function startPlay() {
  const query = $('query'), rows = $('live-rows'), ticket = $('ticket'), panel = $('live')
  const statuses = new Map() // What was chosen here; the tour above keeps its own.
  const find = (text) => { const { byBranch, hits } = search(text); return { byBranch, hits: hits.map((hit) => ({ ...hit, status: statuses.get(hit.key) ?? hit.status })) } }
  let chosen = 0, found = find(''), opened = null

  const focus = (element) => { element.focus({ preventScroll: true }); element.scrollIntoView({ block: 'nearest' }) }

  function draw() {
    rows.innerHTML = rowsHTML(found, chosen, { asOptions: true })
    $('live-heading').textContent = headingOf(found)
    choose(chosen)
    $('found').textContent = found.hits.length ? '' : word('nothing')
  }
  // The rows stay: a tap ends on the row it began on.
  function choose(index) {
    chosen = index
    for (const row of rows.children) { const isChosen = Number(row.dataset.index) === chosen; row.classList.toggle('chosen', isChosen); row.setAttribute('aria-selected', String(isChosen)) }
    if (found.hits.length) query.setAttribute('aria-activedescendant', `hit-${chosen}`)
    else query.removeAttribute('aria-activedescendant')
  }
  function open(hit) {
    drawTicket(hit)
    panel.hidden = true; ticket.hidden = false
    // Its name first: what comes after it is read from there on.
    focus(ticket.querySelector('h3'))
    ticket.scrollIntoView({ block: 'nearest' })
  }
  function drawTicket(hit) {
    opened = hit
    ticket.innerHTML = `<small>${hit.key}</small><h3 tabindex="-1">${word(hit.name)}</h3><p>${word(`${hit.name}Body`)}</p><div><label class="state"><i></i><select aria-label="${word('status')}">${STATUSES.map((each) => `<option value="${each}">${word(each)}</option>`).join('')}</select>${icon('caret-up-down')}</label><button type="button" class="back">${word('again')}</button></div>`
    const state = ticket.querySelector('.state')
    // Kept while the page is open, so searching for the ticket again shows it.
    const list = state.querySelector('select'), show = () => { list.value = state.dataset.kind = hit.status }
    list.addEventListener('change', () => { hit.status = list.value; statuses.set(hit.key, list.value); show() })
    ticket.querySelector('.back').addEventListener('click', close)
    show()
  }
  function close() {
    ticket.hidden = true; panel.hidden = false; opened = null
    query.value = ''; chosen = 0; found = find(''); draw()
    focus(query)
  }

  query.addEventListener('input', () => { chosen = 0; found = find(query.value); draw() })
  query.addEventListener('keydown', (event) => {
    if (event.isComposing) return
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key]
    if (step && found.hits.length) { event.preventDefault(); choose(Math.min(Math.max(chosen + step, 0), found.hits.length - 1)); $(`hit-${chosen}`).scrollIntoView({ block: 'nearest' }) }
    if (event.key === 'Enter' && found.hits[chosen]) { event.preventDefault(); open(found.hits[chosen]) }
    if (event.key === 'Escape' && query.value) { query.value = ''; chosen = 0; found = find(''); draw() }
  })
  rows.addEventListener('pointermove', (event) => {
    const row = event.pointerType === 'mouse' && event.target.closest('.row')
    if (row && Number(row.dataset.index) !== chosen) choose(Number(row.dataset.index))
  })
  rows.addEventListener('pointerdown', (event) => event.preventDefault())
  rows.addEventListener('click', (event) => { const row = event.target.closest('.row'); if (row) open(found.hits[Number(row.dataset.index)]) })
  ticket.addEventListener('keydown', (event) => { if (event.key === 'Escape') close() })
  // The app's own shortcut also works here.
  addEventListener('keydown', (event) => {
    if (!event.ctrlKey || !event.metaKey || event.code !== 'KeyJ') return
    event.preventDefault()
    $('play').scrollIntoView({ block: 'center' }); if (ticket.hidden) query.focus({ preventScroll: true }); else close()
  })
  onLanguage(() => { chosen = 0; found = find(query.value); draw(); if (opened) drawTicket(opened) })
}
