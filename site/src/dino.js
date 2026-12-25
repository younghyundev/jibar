import {
  CanvasTexture, CapsuleGeometry, CatmullRomCurve3, Color, DirectionalLight, Group, HemisphereLight, Mesh, MeshBasicMaterial,
  MeshPhysicalMaterial, MeshStandardMaterial, PerspectiveCamera, PlaneGeometry, Scene, SphereGeometry, TubeGeometry, Vector3, WebGLRenderer,
} from 'three'

// The app icon's dinosaur: one unit is 100 of the icon's grid, the middle of the bar is the origin and it looks along +x.
const RADIUS = 1.6
const FRONT = 2.5
const FLOOR = -2.45

/** A tube whose thickness goes from one radius to another. */
function taperedTube(points, from, to) {
  const curve = new CatmullRomCurve3(points.map(([x, y, z = 0]) => new Vector3(x, y, z)))
  const rings = 28, sides = 24
  const geometry = new TubeGeometry(curve, rings, 1, sides)
  const place = geometry.attributes.position, centre = new Vector3(), point = new Vector3()
  for (let ring = 0; ring <= rings; ring++) {
    curve.getPointAt(ring / rings, centre)
    const radius = from + (to - from) * (ring / rings)
    for (let side = 0; side <= sides; side++) {
      const index = ring * (sides + 1) + side
      point.fromBufferAttribute(place, index).sub(centre).multiplyScalar(radius).add(centre)
      place.setXYZ(index, point.x, point.y, point.z)
    }
  }
  geometry.computeVertexNormals()
  return geometry
}

function softShadow() {
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 128
  const context = canvas.getContext('2d'), fill = context.createRadialGradient(64, 64, 0, 64, 64, 64)
  fill.addColorStop(0, 'rgba(60,20,20,.42)'); fill.addColorStop(1, 'rgba(60,20,20,0)')
  context.fillStyle = fill; context.fillRect(0, 0, 128, 128)
  const mesh = new Mesh(new PlaneGeometry(9.4, 1.5), new MeshBasicMaterial({ map: new CanvasTexture(canvas), transparent: true, depthWrite: false }))
  mesh.position.set(0, FLOOR - 0.02, -1)
  return mesh
}

export function buildDinosaur() {
  const skin = new MeshPhysicalMaterial({ color: new Color('#ff8488'), roughness: 0.52, clearcoat: 0.22, clearcoatRoughness: 0.5 })
  const ink = new MeshStandardMaterial({ color: new Color('#2a2422'), roughness: 0.38 })
  const all = new Group(), body = new Group()
  all.add(body)

  const bar = new Mesh(new CapsuleGeometry(RADIUS, FRONT * 2, 24, 56), skin)
  bar.rotation.z = Math.PI / 2
  body.add(bar)
  for (const [x, y] of [[-1.9, 1.38], [0, 1.6], [1.85, 1.38]]) {
    const hump = new Mesh(new SphereGeometry(1.08, 40, 28), skin)
    hump.position.set(x, y, 0)
    body.add(hump)
  }

  const tail = new Group(), tailLine = [[1.5, -0.1], [0.3, -0.1], [-0.75, 0.75], [-1.12, 1.95]]
  tail.add(new Mesh(taperedTube(tailLine, 0.95, 0.42), skin))
  const tip = new Mesh(new SphereGeometry(0.42, 24, 18), skin)
  tip.position.set(...tailLine.at(-1), 0)
  tail.add(tip); tail.position.set(-3.45, -0.55, 0)
  body.add(tail)

  const legs = [[-2.1, 0.72, 0], [1.85, 0.72, Math.PI], [-2.1, -0.72, Math.PI], [1.85, -0.72, 0]].map(([x, z, phase]) => {
    const hip = new Group(), leg = new Mesh(new CapsuleGeometry(0.62, 0.75, 12, 28), skin)
    leg.position.y = -0.78; hip.add(leg); hip.position.set(x, -0.67, z); all.add(hip)
    return { hip, phase }
  })

  // The face lies on the round front and can slide over it, so it can look somewhere without turning the body.
  const face = new Group()
  face.position.x = FRONT
  const on = (azimuth, elevation, lift = 0) => new Vector3(Math.cos(elevation) * Math.cos(azimuth), Math.sin(elevation), Math.cos(elevation) * Math.sin(azimuth)).multiplyScalar(RADIUS + lift)
  const eyes = [-0.43, 0.43].map((azimuth) => {
    const eye = new Mesh(new SphereGeometry(1, 28, 20), ink)
    eye.position.copy(on(azimuth, 0.24, -0.02)); eye.scale.set(0.27, 0.42, 0.1)
    eye.lookAt(on(azimuth, 0.24, 5)); face.add(eye)
    return eye
  })
  const smile = Array.from({ length: 13 }, (_, i) => { const t = i / 6 - 1; return on(t * 0.27, -0.27 + 0.13 * t * t, 0.01) })
  face.add(new Mesh(new TubeGeometry(new CatmullRomCurve3(smile), 28, 0.095, 12), ink))
  for (const end of [smile[0], smile.at(-1)]) { const dot = new Mesh(new SphereGeometry(0.095, 12, 10), ink); dot.position.copy(end); face.add(dot) }
  body.add(face)

  const shadow = softShadow()
  return { all, body, tail, legs, face, eyes, shadow }
}

export function makeStage(canvas) {
  const renderer = new WebGLRenderer({ canvas, alpha: true, antialias: true, powerPreference: 'low-power' })
  const scene = new Scene(), camera = new PerspectiveCamera(20, 1, 1, 100)
  camera.position.set(0, 1.6, 33); camera.lookAt(0, 0.05, 0)
  scene.add(new HemisphereLight('#fff6f4', '#f08a90', 2.1))
  const key = new DirectionalLight('#ffffff', 2.1); key.position.set(-5, 9, 9); scene.add(key)
  const rim = new DirectionalLight('#ffd9d6', 0.8); rim.position.set(7, 3, -4); scene.add(rim)
  const dinosaur = buildDinosaur()
  scene.add(dinosaur.all, dinosaur.shadow)
  return { renderer, scene, camera, dinosaur }
}
