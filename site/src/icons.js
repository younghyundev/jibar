const regular = import.meta.glob('/node_modules/@phosphor-icons/core/assets/regular/{wifi-high,battery-high,magnifying-glass,caret-left,caret-right,caret-up-down,link,compass,sidebar-simple,square,app-window,gear-six,dots-three,git-branch,arrow-down,arrow-elbow-down-left,key,arrows-left-right,code,copy,check,globe,caret-down,arrow-square-out,arrow-clockwise,check-circle}.svg', { query: '?raw', import: 'default', eager: true })
const fill = import.meta.glob('/node_modules/@phosphor-icons/core/assets/fill/{check-square,cursor}-fill.svg', { query: '?raw', import: 'default', eager: true })
const byName = new Map([...Object.entries(regular), ...Object.entries(fill)].map(([path, svg]) => [path.split('/').at(-1).replace('.svg', ''), svg]))

export const icon = (name, weight = 'regular') => byName.get(weight === 'regular' ? name : `${name}-${weight}`) ?? ''

export function drawIcons(root = document) {
  for (const spot of root.querySelectorAll('[data-icon]')) {
    spot.innerHTML = icon(spot.dataset.icon, spot.dataset.weight)
    spot.setAttribute('aria-hidden', 'true')
  }
}
