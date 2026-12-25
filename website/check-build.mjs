import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = name => readFileSync('doc_build/' + name, 'utf8')
const origin = 'https://mjunya.com/BookmarkBridge/'
for (const lang of ['', 'ja/']) {
  const index = read(lang + 'llms.txt')
  const full = read(lang + 'llms-full.txt')
  const links = [...index.matchAll(/^- \[.+?\]\((.+?)\)/gm)].map(match => match[1])
  for (const page of ['start', 'guide/backups', 'development']) {
    assert(links.includes(origin + lang + page + '.md'), 'Missing page in ' + lang + 'llms.txt: ' + page)
  }
  for (const link of links) {
    assert(link.startsWith(origin + lang) && link.endsWith('.md'), link)
    const file = link.slice(origin.length)
    assert.equal(file.startsWith('ja/'), lang === 'ja/', link)
    assert.match(read(file), /^# .+/m, link)
    assert(full.includes('url: ' + link + '\n'), link)
  }
  console.log('Checked ' + links.length + ' links in ' + lang + 'llms.txt')
}
