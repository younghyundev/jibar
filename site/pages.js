import en from './src/words/en.json' with { type: 'json' }
import ko from './src/words/ko.json' with { type: 'json' }

const WORDS = { ko, en }
const LOCALES = { ko: 'ko_KR', en: 'en_US' }
const SITE = 'https://younghyundev.github.io'
const SLOT = '<!-- head -->'

const safe = (text) => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('"', '&quot;')
const isPlaced = (base) => base.startsWith('/')
const folderOf = (language) => (language === 'ko' ? '' : `${language}/`)

/** What search engines and link previews read: they may not run the page's script. */
function headOf(language, base) {
  const { title, description, shareAlt } = WORDS[language], address = (of) => SITE + base + folderOf(of)
  const shared = {
    'og:type': 'website', 'og:site_name': 'Jibar', 'og:title': title, 'og:description': description, 'og:url': address(language), 'og:locale': LOCALES[language],
    'og:image': `${SITE}${base}share-${language}.png`, 'og:image:width': '1200', 'og:image:height': '630', 'og:image:alt': shareAlt,
  }
  const own = `<title>${safe(title)}</title>\n<meta name="description" content="${safe(description)}">`
  // A copy with relative addresses, as for a preview, does not know where it will be.
  if (!isPlaced(base)) return own
  return [
    own,
    '<meta name="twitter:card" content="summary_large_image">',
    ...Object.entries(shared).map(([name, content]) => `<meta property="${name}" content="${safe(content)}">`),
    `<link rel="canonical" href="${address(language)}">`,
    ...Object.keys(WORDS).map((of) => `<link rel="alternate" hreflang="${of}" href="${address(of)}">`),
    `<link rel="alternate" hreflang="x-default" href="${address('ko')}">`,
  ].join('\n')
}

/** The page's own text in another language, wherever an element names its word. */
function translated(html, language) {
  const word = (key) => { if (!Object.hasOwn(WORDS[language], key)) throw new Error(`no ${language} word: ${key}`); return safe(WORDS[language][key]) }
  let left = html.match(/\sdata-t(-label|-placeholder)?="/g).length
  const put = (pattern) => { html = html.replace(pattern, (_, before, key, after) => { left -= 1; return before + word(key) + after }) }
  put(/(<[^>]*\sdata-t="(\w+)"[^>]*>)[^<]*(<)/g)
  put(/(<[^>]*\saria-label=")[^"]*(?="[^>]*\sdata-t-label="(\w+)")(")/g)
  put(/(<[^>]*\splaceholder=")[^"]*(?="[^>]*\sdata-t-placeholder="(\w+)")(")/g)
  html = html.replace(/(<[^>]*\sdata-initial="(\w+)"[^>]*>)[^<]*(<)/g, (_, before, name, after) => before + word(name)[0] + after)
  if (left) throw new Error(`${left} words of index.html were not put into ${language}`)
  return html.replace('<html lang="ko">', `<html lang="${language}">`).replace(`<option value="${language}"`, `<option value="${language}" selected`)
}

/** Fills in the head, and builds the English page beside the Korean one. */
export function pages() {
  let base
  return {
    name: 'jibar-pages',
    enforce: 'post',
    configResolved(config) { base = config.base },
    transformIndexHtml: { order: 'post', handler: (html) => html.replace(SLOT, headOf('ko', base)) },
    generateBundle(_, bundle) {
      if (!isPlaced(base)) return
      const page = translated(String(bundle['index.html'].source), 'en').replace(headOf('ko', base), headOf('en', base))
      this.emitFile({ type: 'asset', fileName: `${folderOf('en')}index.html`, source: page })
    },
  }
}
