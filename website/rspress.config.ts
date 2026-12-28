import { cpSync, mkdirSync, readFileSync, rmSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { defineConfig } from '@rspress/core'

const repo = 'https://github.com/mjun0812/BookmarkBridge'
const locales = [
  { lang: 'en', label: 'English', description: 'Sync Safari and Chrome bookmarks locally on your Mac.' },
  { lang: 'ja', label: '日本語', description: 'SafariとChromeのブックマークをMacの中で双方向に同期します。' },
]

// Copy docs/assets into website/docs/public/assets so both GitHub Markdown and Rspress serve the same files.
const publicAssets = resolve('docs/public/assets')
rmSync(publicAssets, { recursive: true, force: true })
mkdirSync(publicAssets, { recursive: true })
cpSync(resolve('../docs/assets'), publicAssets, { recursive: true })

function documents(lang: string) {
  const ja = lang === 'ja'
  const prefix = ja ? '/ja' : ''
  const pages: { routePath: string, content: string }[] = []

  function route(file: string) {
    return prefix + '/' + file
  }

  function page(file: string) {
    const link = route(file)
    const source = readFileSync(resolve('../docs', file + (ja ? '_ja.md' : '.md')), 'utf8')
    const content = source
      .replace(/^\[(English|日本語|Japanese)\]\(.*$/m, '')
      .replace(/\]\((?!https?:|\/|#)([^)]+)\)/g, (_, href) => {
        const [path, hash] = href.split('#')
        const target = join(dirname(file), path)
        if (target.startsWith('assets/')) {
          return '](/' + target + (hash ? '#' + hash : '') + ')'
        }
        const onGitHub = !target.endsWith('.md') || target.startsWith('verification/') || target.startsWith('adr/')
        const url = onGitHub
          ? repo + '/blob/main/' + join('docs', target)
          : route(target.replace(/(_ja)?\.md$/, ''))
        return '](' + url + (hash ? '#' + hash : '') + ')'
      })
    pages.push({ routePath: link, content })
    return { link, text: source.split('\n', 1)[0].slice(2) }
  }

  const start = {
    text: ja ? 'はじめに' : 'Get started',
    items: [page('start'), page('guide/chrome'), page('guide/first-sync')],
  }
  const guide = {
    text: ja ? '使い方' : 'User guide',
    items: [
      page('guide/sync'), page('guide/exclusions'),
      page('guide/editing'), page('guide/history'),
    ],
  }
  const help = {
    text: ja ? '困ったとき' : 'Help',
    items: [
      page('guide/troubleshooting'), page('guide/backups'), page('guide/update'),
    ],
  }
  const reference = {
    text: ja ? '詳細資料' : 'Reference',
    collapsed: true,
    items: [
      page('guide/window'), page('guide/rules'), page('guide/connection'),
    ],
  }
  const development = {
    text: ja ? '開発' : 'Development',
    items: [page('development')],
  }

  // Rspress also uses activeMatch to group the pages in llms.txt.
  const usage = { ...guide, items: [...guide.items, ...reference.items] }
  const nav = [start, usage, help, development].map(({ text, items }) => ({
    text, link: items[0].link, position: 'left' as const,
    activeMatch: items.map(item => item.link).join('|'),
  }))
  const sidebar = {
    [prefix + '/']: [start, guide, help, reference],
    [development.items[0].link]: [],
  }
  return { pages, nav, sidebar }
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
