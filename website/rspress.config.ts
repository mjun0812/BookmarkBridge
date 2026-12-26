import { readFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { defineConfig } from '@rspress/core'
import { slug } from 'github-slugger'

const repo = 'https://github.com/mjun0812/BookmarkBridge'
const locales = [
  { lang: 'en', label: 'English', description: 'Sync Safari and Chrome bookmarks locally on your Mac.' },
  { lang: 'ja', label: '日本語', description: 'SafariとChromeのブックマークをMacの中で双方向に同期します。' },
]

function documents(lang: string) {
  const ja = lang === 'ja'
  const prefix = ja ? '/ja' : ''
  function read(file: string) {
    const source = readFileSync(resolve('..', file + (ja ? '_ja.md' : '.md')), 'utf8')
    // Rspress provides a language switcher for the current page.
    return source.replace(/^\[(English|日本語|Japanese)\]\(.*$/m, '')
  }

  // Each guide chapter gets the same URL in both languages, even when its heading changes.
  const routes = ['guide/overview', 'guide/chrome', 'guide/window', 'guide/reading', 'guide/sync',
    'guide/exclusions', 'guide/editing', 'guide/pause', 'guide/backups', 'guide/history', 'guide/storage']
  const [intro, ...chapters] = read('docs/guide').split(/^## /m)
  if (chapters.length !== routes.length) throw new Error('Update the guide routes to match the chapter headings')
  const anchors = new Map<string, string>()
  const guide = chapters.map((chapter, i) => {
    const route = routes[i]
    const text = chapter.split('\n', 1)[0]
    anchors.set(slug(text), route)
    for (const [, heading] of chapter.matchAll(/^### (.+)$/gm)) {
      const hash = slug(heading)
      anchors.set(hash, route + '#' + hash)
    }
    const content = i === 0 ? intro + '## ' + chapter : ('# ' + chapter).replace(/^### /gm, '## ')
    return { file: 'docs/guide', route, text: i === 0 ? (ja ? '利用者ガイド' : 'User guide') : text, content }
  })

  const contents = guide.slice(1).map(({ route, text }) => '- [' + text + '](' + prefix + '/' + route + ')')
  guide[0].content += '\n## ' + (ja ? 'このガイドの内容' : 'In this guide') + '\n\n' + contents.join('\n')

  function page(file: string, text: string, route = file.replace(/^docs\//, '')) {
    return { file, route, text, content: read(file) }
  }
  const start = page('README', ja ? 'インストールと初期設定' : 'Installation and setup', 'start')
  const development = [
    page('docs/development', ja ? '開発と検証' : 'Development and testing'),
    page('docs/p0', ja ? '初期の技術検証' : 'Early experiments'),
    page('docs/p3-safari-writer', ja ? 'Safariへの書き込み' : 'Safari writer'),
    page('docs/p3-safari-plist-verification', ja ? 'plist書き戻しの検証' : 'Plist verification'),
    page('docs/adr/006-safari-plist-writer', ja ? '設計判断の記録' : 'Design decision'),
  ]

  // Resolve GitHub's relative links against the original file, including links between guide chapters.
  function link(file: string, href: string) {
    const [path, hash] = href.split('#')
    const target = path ? join(dirname(file), path) : file + '.md'
    if (!target.endsWith('.md')) return repo + '/blob/main/' + target
    const base = target.replace(/(_ja)?\.md$/, '').replace(/^docs\//, '').replace(/^README$/, 'start')
    if (base === 'guide') {
      const route = hash ? anchors.get(hash) : routes[0]
      if (!route) throw new Error('Missing guide heading: ' + href)
      return prefix + '/' + route
    }
    return prefix + '/' + base + (hash ? '#' + hash : '')
  }

  const pages = [start, ...guide, ...development]
    .map(({ file, route, content }) => ({
      routePath: prefix + '/' + route,
      content: content.replace(/\]\((?!https?:|\/)([^)]+)\)/g, (_, href) => '](' + link(file, href) + ')'),
    }))
  const item = ({ route, text }: { route: string, text: string }) => ({ text, link: prefix + '/' + route })
  const nav = [item(start), { ...item(guide[0]), activeMatch: prefix + '/guide/' }, {
    text: ja ? '開発' : 'Development', link: prefix + '/development',
    activeMatch: prefix + '/(development|p0|p3-|adr/)',
  }]
  const sidebar = { [prefix + '/']: [
    item(start),
    { text: ja ? '使い方' : 'Using BookmarkBridge', items: guide.map(item) },
    { text: ja ? '開発資料' : 'Developer resources', items: development.map(item) },
  ] }
  return { pages, nav: nav.map(item => ({ ...item, position: 'left' as const })), sidebar }
}

const site = locales.map(locale => ({ ...locale, ...documents(locale.lang) }))

export default defineConfig({
  title: 'BookmarkBridge',
  description: locales[0].description,
  lang: 'en',
  locales,
  siteOrigin: 'https://mjunya.com',
  base: '/BookmarkBridge/',
  logoText: 'BookmarkBridge',
  icon: '/bookmark.svg',
  logo: '/bookmark.svg',
  globalStyles: resolve('style.css'),
  llms: {
    // Keep the index concise. The default description may contain an entire chapter.
    llmsTxt({ title, lang, sections }) {
      const locale = locales.find(locale => locale.lang === lang)!
      const index = ['# ' + title, '> ' + locale.description]
      for (const section of sections) {
        index.push('## ' + section.title, section.pages.map(page => '- [' + page.title + '](' + page.link + ')').join('\n'))
      }
      return index.join('\n\n') + '\n'
    },
  },
  plugins: [{ name: 'repository-docs', addPages: () => site.flatMap(locale => locale.pages) }],
  themeConfig: {
    darkMode: 'light',
    locales: site.map(({ pages, ...locale }) => locale),
    socialLinks: [{ icon: 'github', mode: 'link', content: repo }],
    llmsUI: { placement: 'outline', viewOptions: ['markdownLink', 'viewMarkdown'] },
  },
})
