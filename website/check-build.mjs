import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'

const read = name => readFileSync('doc_build/' + name, 'utf8')
const origin = 'https://mjunya.com/BookmarkBridge/'
for (const lang of ['', 'ja/']) {
  const index = read(lang + 'llms.txt')
  const full = read(lang + 'llms-full.txt')
  const links = [...index.matchAll(/^- \[.+?\]\((.+?)\)/gm)].map(match => match[1])
  for (const page of ['start', 'guide/first-sync', 'guide/sync', 'guide/troubleshooting', 'guide/backups', 'development']) {
    assert(links.includes(origin + lang + page + '.md'), 'Missing page in ' + lang + 'llms.txt: ' + page)
  }
  for (const link of links) {
    assert(link.startsWith(origin + lang) && link.endsWith('.md'), link)
    const file = link.slice(origin.length)
    assert.equal(file.startsWith('ja/'), lang === 'ja/', link)
    const markdown = read(file)
    assert.match(markdown, /^# .+/m, link)
    for (const [, href] of markdown.matchAll(/\]\(([^)]+)\)/g)) {
      const [target, hash] = new URL(href, link).href.split('#')
      if (!target.startsWith(origin)) continue
      const rel = target.slice(origin.length)
      if (rel.startsWith('assets/')) {
        assert(existsSync('doc_build/' + rel), file + ' references a missing asset: ' + rel)
        continue
      }
      assert(links.includes(target), file + ' links to an unlisted page: ' + target)
      if (hash) {
        const html = read(rel.replace(/\.md$/, '.html'))
        assert(html.includes('id="' + decodeURIComponent(hash) + '"'), file + ' links to a missing heading: ' + href)
      }
    }
    assert(full.includes('url: ' + link + '\n'), link)
  }
  console.log('Checked ' + links.length + ' links in ' + lang + 'llms.txt')
}
