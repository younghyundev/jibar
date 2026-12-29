/** Wide enough to see, small enough not to be in the way. */
const WIDTH = 54, HEIGHT = WIDTH * 520 / 900
/** How far behind the pointer it stops. */
const LEASH = 40
const SLEEPS_AFTER = 5
const ease = (rate, seconds) => 1 - Math.exp(-rate * seconds)
const within = (value, low, high) => Math.min(high, Math.max(low, value))

/** The small dinosaur that trots after the mouse. There is none without a mouse or when motion is turned off. */
export function startFollower(dinosaur) {
  const tail = dinosaur.querySelector('.tail'), legs = [...dinosaur.querySelectorAll('.leg')], eyes = [...dinosaur.querySelectorAll('.eye')]
  const calm = matchMedia('(prefers-reduced-motion: reduce)')
  const place = { x: 0, y: 0, vx: 0, vy: 0 }, pointer = { x: 0, y: 0 }
  let here = false, facing = 1, turn = 1, climb = 0, stride = 0, run = 0, hop = 0, hopSpeed = 0, still = 0, wag = 0, last = 0, frame = 0, blink = 2

  function wake() { if (calm.matches || document.hidden) return; still = 0; if (!frame) { last = performance.now(); frame = requestAnimationFrame(step) } }
  /** Drops the frame that a hidden page would hold back, and with it the time spent away. */
  function rest() { cancelAnimationFrame(frame); frame = 0 }

  function step(now) {
    const passed = Math.max(0, now - last) / 1000, seconds = Math.min(passed, 0.04)
    last = now; still += passed

    // It walks its own way to the pointer and stops a few steps short of it, on the side it came from.
    const dx = place.x - pointer.x, dy = place.y - pointer.y, away = Math.hypot(dx, dy) || 1
    const short = Math.min(LEASH / away, 1)
    const goal = { x: within(pointer.x + dx * short, WIDTH * 0.55, innerWidth - WIDTH * 0.55), y: within(pointer.y + dy * short, HEIGHT, innerHeight - HEIGHT * 0.6) }
    const pull = 6.5
    for (const [at, speed] of [['x', 'vx'], ['y', 'vy']]) {
      const force = pull * pull * (goal[at] - place[at]) - 2 * pull * place[speed]
      place[speed] += force * seconds; place[at] += place[speed] * seconds
    }
    if (Math.abs(pointer.x - place.x) > 14) facing = Math.sign(pointer.x - place.x)

    const speed = Math.hypot(place.vx, place.vy)
    run += (Math.min(speed / 380, 1) - run) * ease(10, seconds)
    turn += (facing - turn) * ease(9, seconds)
    climb += (within(-place.vy / 900, -0.4, 0.4) - climb) * ease(8, seconds)
    stride += seconds * (7 + run * 17); wag += seconds * (2.4 + run * 10)
    hopSpeed -= 60 * seconds; hop = Math.max(0, hop + hopSpeed * seconds); if (hop === 0 && hopSpeed < 0) hopSpeed = 0
    if ((blink -= seconds) < -0.12) blink = 2.5 + Math.random() * 3

    const asleep = still > SLEEPS_AFTER && speed < 2 && hop === 0
    pose(asleep)
    // A sleeping dinosaur does not change, so nothing is drawn until the mouse moves again.
    frame = asleep ? 0 : requestAnimationFrame(step)
  }

  function pose(asleep) {
    // It turns round like a paper figure. It never stands exactly edge on, where nothing of it would be seen.
    const flip = Math.abs(turn) < 0.12 ? 0.12 * (Math.sign(turn) || 1) : turn
    const up = hop * 7 + Math.abs(Math.sin(stride)) * run * 3, lean = (run * 3 - climb * 38) * Math.sign(flip)
    dinosaur.style.transform = `translate3d(${place.x - WIDTH / 2}px, ${place.y - HEIGHT / 2 - up}px, 0) rotate(${lean}deg) scaleX(${flip})`
    tail.setAttribute('transform', `rotate(${asleep ? 0 : Math.sin(wag) * (4 + run * 7)} 190 340)`)
    legs.forEach((leg, index) => leg.setAttribute('transform', `rotate(${Math.sin(stride + index * Math.PI) * run * 34} ${index ? 677 : 282} 370)`))
    for (const eye of eyes) eye.setAttribute('ry', asleep || blink < 0 ? 7 : 52)
  }

  function follow(event) {
    if (event.pointerType !== 'mouse' || calm.matches) return
    pointer.x = event.clientX; pointer.y = event.clientY
    if (!here) {
      // The first time it runs in from the nearer side of the page.
      here = true
      const left = pointer.x < innerWidth / 2
      place.x = left ? -WIDTH : innerWidth + WIDTH; place.y = pointer.y + 40; turn = facing = left ? 1 : -1
      dinosaur.classList.add('ready')
    }
    wake()
  }
  for (const kind of ['pointermove', 'pointerover']) addEventListener(kind, follow, { passive: true })
  addEventListener('pointerdown', () => { if (here && hop === 0 && !calm.matches) { hopSpeed = 13; wake() } }, { passive: true })
  document.addEventListener('visibilitychange', () => { rest(); if (here) wake() })
  addEventListener('resize', () => { if (here) wake() })
  calm.addEventListener('change', () => { rest(); dinosaur.classList.toggle('ready', here && !calm.matches); if (here) wake() })
}
