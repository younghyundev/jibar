import { gsap } from 'gsap'
import { ScrollTrigger } from 'gsap/ScrollTrigger'
import { onLanguage, word } from './language.js'
import { headingOf, rowsHTML, search } from './tickets.js'

gsap.registerPlugin(ScrollTrigger)

const DESK = { width: 1120, height: 700 }
// How much is typed goes from 0 to 1, since each language has words of its own length.
const typedPart = (text, part) => text.slice(0, Math.round(text.length * part))
const $ = (id) => document.getElementById(id)

/**
 * The Mac in the middle of the page. Scrolling moves only the pointer, the typing and the camera; everything else is a
 * switch that flips at a point of the way, so windows open at their own speed as they do in the app.
 */
export function startTour() {
  const desk = $('desk'), screen = desk.parentElement, captions = [...$('captions').children]
  const state = { scene: 0, keys: 0, panel: 0, typed: 0, enter: 0, win: 0, ticket: 0, menu: 0, over: 0, unread: 3, arrow: 0, press: 0, x: 640, y: 480, compose: 0, first: 0, picked: 0, last: 0, sent: 0, popup: 0, hot: 0, status: 0, person: 0, cx: 560, cy: 350, zoom: 1, nx: 560, seen: 700 }
  let shownQuery = null

  const flags = { keys: $('keys'), panel: $('panel'), enter: $('enter'), win: $('win'), menu: $('menu'), arrow: $('pointer'), compose: $('composer') }
  const say = (selector, text) => desk.querySelectorAll(selector).forEach((spot) => { if (spot.textContent !== text) spot.textContent = text })

  function paint() {
    const width = screen.clientWidth, height = screen.clientHeight, narrow = width < 640
    // On a phone the camera has its own middle, and a width it must keep in view.
    const scale = narrow ? Math.max(height / DESK.height, width / state.seen) : Math.max(width / DESK.width, height / DESK.height) * state.zoom
    const keep = (middle, seen, whole) => Math.min(0, Math.max(seen - whole * scale, seen / 2 - middle * scale))
    desk.style.transform = `translate(${keep(narrow ? state.nx : state.cx, width, DESK.width)}px, ${keep(state.cy, height, DESK.height)}px) scale(${scale})`

    desk.classList.toggle('narrow', narrow)
    for (const [name, element] of Object.entries(flags)) element.classList.toggle('on', state[name] > 0.5)
    const query = typedPart(word('loginQuery'), state.typed)
    if (query !== shownQuery) { shownQuery = query; $('typed').textContent = query; const found = search(query), heading = headingOf(found); $('rows').innerHTML = (heading && `<p class="label">${heading}</p>`) + rowsHTML(found, 0) }
    $('panel').classList.toggle('filled', query !== '')

    const second = state.ticket > 0.5
    $('win').classList.toggle('second', second)
    say('[data-title]', word(second ? 'settings' : 'login'))
    const status = second ? (state.status ? 'review' : 'doing') : 'todo'
    say('[data-key]', `${second ? 'DEMO-4' : 'DEMO-3'} · ${word(status)}`); say('[data-status]', word(status))
    $('status').dataset.kind = status
    $('card-status').className = `s-${status === 'todo' ? 'doing' : status}`; say('#card-status span', word(status === 'todo' ? 'doing' : status))
    say('#unread', String(state.unread)); say('[data-count]', String(state.unread)); say('#unread-line', word('appUnread').replace('{count}', state.unread))
    const person = word(state.person ? 'park' : 'lee'); say('[data-person]', person); say('[data-face]', person[0])
    desk.querySelector('[data-face]').className = `face ${state.person ? 'f1' : 'f2'}`

    $('menu-card').classList.toggle('over', state.over > 0.5)
    const first = typedPart(`${word('replyStart')}@`, state.first), last = typedPart(word('replyEnd'), state.last)
    // A name picked from the list takes the colour of a mention; one only typed would not.
    const isPicked = !state.sent && state.picked > 0.5
    say('#draft', state.sent ? '' : isPicked ? first.slice(0, -1) : first); say('#draft-name', isPicked ? `@${word('lee')}` : ''); say('#draft-end', state.sent ? '' : last)
    $('composer').classList.toggle('filled', !state.sent && first !== '')
    $('mentions').classList.toggle('on', first.endsWith('@') && !state.picked)
    $('sent').classList.toggle('on', state.sent > 0.5); say('#talk-count', state.sent > 0.5 ? '3' : '2')
    $('pop-status').classList.toggle('on', state.popup === 1); $('pop-person').classList.toggle('on', state.popup === 2)
    $('pick-status').classList.toggle('hot', state.hot === 1); $('pick-person').classList.toggle('hot', state.hot === 2)
    $('pointer').style.transform = `translate(${state.x}px, ${state.y}px)`
    $('pointer').classList.toggle('press', state.press > 0.5)
    captions.forEach((caption, index) => caption.classList.toggle('on', index === state.scene))
  }

  /** The middle of something on the desk, whatever the camera does. */
  const middle = (id, across = 0.5) => {
    let element = $(id), x = element.offsetWidth * across, y = element.offsetHeight / 2
    for (; element && element !== desk; element = element.offsetParent) { x += element.offsetLeft; y += element.offsetTop }
    return { x, y }
  }

  const story = gsap.timeline({ paused: true, defaults: { ease: 'none' }, onUpdate: paint })
  const flip = (at, values) => story.set(state, values, at)
  const look = (at, length, cx, cy, zoom, nx = 550, seen = 460) => story.to(state, { cx, cy, zoom, nx, seen, duration: length, ease: 'power2.inOut' }, at)
  const go = (at, length, id, across) => story.to(state, { x: () => middle(id, across).x, y: () => middle(id, across).y, duration: length, ease: 'power2.inOut' }, at)
  const click = (at, values) => { flip(at, { press: 1 }); flip(at + 0.25, { press: 0, ...values }) }
  const type = (at, length, name, count) => story.to(state, { [name]: count, duration: length }, at)

  flip(0.6, { keys: 1 }); flip(1.5, { keys: 0, panel: 1 }); look(0.8, 2, 560, 215, 1.45, 560, 450)
  type(2.6, 1.6, 'typed', 1); flip(4.9, { enter: 1 }); flip(5.6, { enter: 0, panel: 0, win: 1 }); look(5.4, 1.6, 560, 350, 1)

  flip(9, { scene: 1, win: 0, arrow: 1 }); go(9.3, 2.2, 'tray', 0.3); look(9.9, 1.8, 850, 90, 1.55, 853, 376)
  click(11.7, { menu: 1 }); go(12.4, 1.5, 'menu-card', 0.4); flip(13.3, { over: 1 })
  click(14.3, { menu: 0, over: 0, win: 1, ticket: 1, unread: 1 }); look(14.6, 1.6, 560, 350, 1)

  flip(18, { scene: 2 }); look(18, 1.8, 560, 570, 1.45); go(18.4, 1.6, 'composer', 0.3); click(20.1, { compose: 1 })
  type(20.6, 1.7, 'first', 1); go(22.4, 1.2, 'mention-pick'); click(23.7, { picked: 1 })
  type(24.2, 1.3, 'last', 1); go(25.3, 1.1, 'send'); click(26.5, { sent: 1, compose: 0 })
  look(26.7, 0.8, 560, 570, 1.45, 515) // On a phone: from the send button back to the comment's face.

  flip(29, { scene: 3 }); look(29, 1.8, 930, 150, 1.6, 862, 350); go(29.2, 1.7, 'status', 0.7); click(31, { popup: 1 })
  go(31.6, 0.9, 'pick-status'); flip(32.1, { hot: 1 }); click(32.6, { popup: 0, hot: 0, status: 1 }); go(33.5, 1, 'assignee'); click(34.6, { popup: 2 })
  go(35.2, 0.8, 'pick-person'); flip(35.6, { hot: 2 }); click(36.1, { popup: 0, hot: 0, person: 1 }); look(37, 1.6, 560, 350, 1); flip(40, {})
  onLanguage(() => {
    shownQuery = null
    document.querySelectorAll('[data-initial]').forEach((face) => { face.textContent = word(face.dataset.initial)[0] })
    paint()
  })
  new ResizeObserver(paint).observe(screen)

  const media = gsap.matchMedia()
  media.add('(prefers-reduced-motion: no-preference) and (min-height: 520.01px)', () => {
    const scroll = ScrollTrigger.create({ trigger: '.tour', start: 'top top', end: 'bottom bottom', scrub: 0.5, animation: story, invalidateOnRefresh: true })
    return () => scroll.kill()
  })
  // Without motion, or on a screen too low for the Mac and its caption, nothing is pinned: each caption is a button that shows how its scene ends.
  media.add('(prefers-reduced-motion: reduce), (max-height: 520px)', () => {
    const ends = [8, 13.6, 26, 36.9]
    const buttons = captions.map((caption, index) => {
      const button = document.createElement('button'), name = caption.querySelector('h2 > span')
      button.type = 'button'; name.replaceWith(button); button.append(name)
      button.addEventListener('click', () => show(index))
      return button
    })
    const show = (index) => { story.time(ends[index]); paint(); buttons.forEach((button, at) => button.setAttribute('aria-pressed', String(at === index))) }
    const undo = buttons.map((button) => () => button.replaceWith(...button.childNodes))
    show(0)
    return () => undo.forEach((each) => each())
  })
  document.fonts?.ready.then(() => ScrollTrigger.refresh())
}
