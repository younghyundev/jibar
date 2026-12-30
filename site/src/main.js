import 'pretendard/dist/web/variable/pretendardvariable-dynamic-subset.css'
import { startFollower } from './follower.js'
import { drawIcons, icon } from './icons.js'
import { onLanguage, startLanguage, word } from './language.js'
import { startPlay } from './play.js'
import { startTour } from './tour.js'

const NOTICES = {
  full: () => [word('park'), word('settings'), word('comment')],
  short: () => [word('park'), word('settings'), word('bannerAdded')],
  none: () => ['Jibar', word('bannerHidden')],
}

/** Buttons of which one is chosen, with the arrow keys of a radio group. */
function choices(buttons, name, first, choose) {
  const pick = (button, focus) => {
    for (const each of buttons) { each.setAttribute('aria-checked', String(each === button)); each.tabIndex = each === button ? 0 : -1 }
    if (focus) button.focus()
    choose(button.dataset[name])
  }
  buttons.forEach((button, index) => {
    button.addEventListener('click', () => pick(button))
    button.addEventListener('keydown', (event) => {
      const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key]
      if (step) { event.preventDefault(); pick(buttons[(index + step + buttons.length) % buttons.length], true) }
    })
  })
  pick(buttons.find((button) => button.dataset[name] === first) ?? buttons[0])
}

function startCopy() {
  const button = document.getElementById('copy'), label = button.querySelector('span'), mark = button.querySelector('i')
  let timer
  const say = (text, name, isResult = true) => { label.textContent = text; mark.innerHTML = icon(name); document.getElementById('copied').textContent = isResult ? text : '' }
  button.addEventListener('click', async () => {
    try { await navigator.clipboard.writeText(document.getElementById('command').textContent); say(word('copied'), 'check') } catch { say(word('copyFailed'), 'copy') }
    clearTimeout(timer); timer = setTimeout(() => say(word('copy'), 'copy', false), 2000)
  })
  onLanguage(() => { clearTimeout(timer); say(word('copy'), 'copy', false) })
}

/** The card of a ticket: under a pointer, or for a press. */
function startPreview() {
  const row = document.getElementById('peek-row'), box = row.parentElement
  let timer
  const show = (isOn) => { clearTimeout(timer); box.classList.toggle('on', isOn); row.setAttribute('aria-expanded', String(isOn)) }
  const later = (isOn, wait) => { clearTimeout(timer); timer = setTimeout(() => show(isOn), wait) }
  for (const spot of [row, document.getElementById('peek-card')]) {
    spot.addEventListener('pointerenter', (event) => { if (event.pointerType === 'mouse') later(true, 250) })
    spot.addEventListener('pointerleave', (event) => { if (event.pointerType === 'mouse') later(false, 250) })
  }
  row.addEventListener('click', () => show(!box.classList.contains('on')))
  box.addEventListener('keydown', (event) => { if (event.key === 'Escape') show(false) })
  row.addEventListener('blur', () => show(false))
}

drawIcons()
startLanguage(document.getElementById('language'))
startTour()
startPlay()
startCopy()
startPreview()
// Whatever shows this page may have set a theme of its own: "auto" goes back to that.
const root = document.documentElement, given = root.dataset.theme
choices([...document.querySelectorAll('button[data-theme]')], 'theme', 'auto', (theme) => {
  const wanted = theme === 'auto' ? given : theme
  if (wanted) root.dataset.theme = wanted
  else delete root.dataset.theme
})
let banner = 'full'
choices([...document.querySelectorAll('[data-banner]')], 'banner', 'full', (kind) => {
  banner = kind; drawNotice()
})
function drawNotice() {
  document.getElementById('notice-text').innerHTML = NOTICES[banner]().map((line, index) => (index === 0 ? `<b>${line}</b>` : `<small>${line}</small>`)).join('')
}
onLanguage(drawNotice)
// The dinosaur follows a mouse: without one, or with motion turned off, there is none.
const moving = matchMedia('(prefers-reduced-motion: no-preference)'), startDinosaur = () => startFollower(document.getElementById('dino'))
if (matchMedia('(any-hover: hover) and (any-pointer: fine)').matches) {
  if (moving.matches) startDinosaur()
  else moving.addEventListener('change', startDinosaur, { once: true })
}
