import 'pretendard/dist/web/variable/pretendardvariable-dynamic-subset.css'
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

drawIcons()
startLanguage(document.getElementById('language'))
startTour()
startPlay()
startCopy()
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
// three.js is the heaviest part and only draws the dinosaur: it comes last, and only where there is a mouse to follow.
const later = window.requestIdleCallback ?? ((run) => setTimeout(run, 200))
const startDinosaur = () => later(() => import('./follower.js').then(({ startFollower }) => startFollower(document.getElementById('dino'))))
const moving = matchMedia('(prefers-reduced-motion: no-preference)')
if (matchMedia('(any-hover: hover) and (any-pointer: fine)').matches) {
  if (moving.matches) startDinosaur()
  else moving.addEventListener('change', startDinosaur, { once: true })
}
