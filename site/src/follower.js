import { makeStage } from './dino.js'

const SIZE = 78
/** How far behind the pointer it stops. */
const LEASH = 48
const SLEEPS_AFTER = 5
const ease = (rate, seconds) => 1 - Math.exp(-rate * seconds)
const within = (value, low, high) => Math.min(high, Math.max(low, value))

/** The small dinosaur that trots after the mouse. There is none without a mouse or when motion is turned off. */
export function startFollower(canvas) {
  let stage
  try { stage = makeStage(canvas) } catch { canvas.remove(); return }
  const { renderer, scene, camera, dinosaur } = stage
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.setSize(SIZE, SIZE, false)

  const calm = matchMedia('(prefers-reduced-motion: reduce)')
  const place = { x: 0, y: 0, vx: 0, vy: 0 }, pointer = { x: 0, y: 0 }
  let here = false, facing = 1, turn = 1, climb = 0, stride = 0, run = 0, hop = 0, hopSpeed = 0, still = 0, clock = 0, last = 0, frame = 0, blink = 2

  let isLost = false

  function wake() { still = 0; if (!frame && !isLost) { last = performance.now(); frame = requestAnimationFrame(step) } }

  function step(now) {
    const passed = (now - last) / 1000, seconds = Math.min(passed, 0.04)
    last = now; clock += seconds; still += passed

    // It walks its own way to the pointer and stops a few steps short of it, on the side it came from.
    const dx = place.x - pointer.x, dy = place.y - pointer.y, away = Math.hypot(dx, dy) || 1
    const short = Math.min(LEASH / away, 1)
    const goal = { x: within(pointer.x + dx * short, SIZE * 0.42, innerWidth - SIZE * 0.42), y: within(pointer.y + dy * short, SIZE * 0.36, innerHeight - SIZE * 0.32) }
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
    stride += seconds * (7 + run * 17)
    hopSpeed -= 60 * seconds; hop = Math.max(0, hop + hopSpeed * seconds); if (hop === 0) hopSpeed = 0
    if ((blink -= seconds) < -0.12) blink = 2.5 + Math.random() * 3

    const asleep = still > SLEEPS_AFTER && speed < 2
    pose(asleep)
    canvas.style.transform = `translate3d(${place.x - SIZE / 2}px, ${place.y - SIZE / 2}px, 0)`
    renderer.render(scene, camera)
    // A sleeping dinosaur does not change, so nothing is drawn until the mouse moves again.
    frame = asleep || calm.matches || document.hidden ? 0 : requestAnimationFrame(step)
  }

  function pose(asleep) {
    const { all, body, tail, legs, face, eyes, shadow } = dinosaur
    all.rotation.y = -Math.PI / 2 + turn * (Math.PI / 2 - 0.56)
    all.rotation.z = climb * turn - run * 0.05 * turn
    body.position.y = Math.sin(clock * 2.2) * 0.05 + Math.abs(Math.sin(stride)) * run * 0.3
    all.position.y = hop
    tail.rotation.y = Math.sin(clock * (2.4 + run * 10)) * (0.18 + run * 0.25)
    for (const { hip, phase } of legs) hip.rotation.z = Math.sin(stride + phase) * run * 0.85
    face.rotation.y = -0.4 * turn
    for (const eye of eyes) eye.scale.y = asleep || blink < 0 ? 0.05 : 0.42
    shadow.scale.setScalar(1 / (1 + hop * 0.25)); shadow.material.opacity = 1 / (1 + hop * 0.6)
  }

  function follow(event) {
    if (event.pointerType !== 'mouse' || calm.matches) return
    pointer.x = event.clientX; pointer.y = event.clientY
    if (!here) {
      // The first time it runs in from the nearer side of the page.
      here = true
      const left = pointer.x < innerWidth / 2
      place.x = left ? -SIZE : innerWidth + SIZE; place.y = pointer.y + 40; turn = facing = left ? 1 : -1
      canvas.classList.add('ready')
    }
    wake()
  }
  for (const kind of ['pointermove', 'pointerover']) addEventListener(kind, follow, { passive: true })
  addEventListener('pointerdown', () => { if (here && hop === 0 && !calm.matches) { hopSpeed = 13; wake() } }, { passive: true })
  document.addEventListener('visibilitychange', () => { if (here && !document.hidden) wake() })
  addEventListener('resize', () => { if (here) wake() })
  // The browser may take the graphics away, as after sleep; three.js sets itself up again when they are back.
  canvas.addEventListener('webglcontextlost', () => { isLost = true; cancelAnimationFrame(frame); frame = 0; canvas.classList.remove('ready') })
  canvas.addEventListener('webglcontextrestored', () => { isLost = false; if (here && !calm.matches) { canvas.classList.add('ready'); wake() } })
  calm.addEventListener('change', () => { canvas.classList.toggle('ready', here && !calm.matches) })
}
