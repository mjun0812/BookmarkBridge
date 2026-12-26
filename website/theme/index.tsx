/// <reference types="@rsbuild/core/types" />
import type { FrontMatterMeta } from '@rspress/core'
import { useFrontmatter, useLang } from '@rspress/core/runtime'
import { HomeLayout as RspressHome, Link } from '@rspress/core/theme-original'
import {
  ArchiveRestore, ArrowRight, ArrowRightLeft, ArrowUpRight, BookOpen,
  ChevronDown, Folder, Puzzle, SlidersHorizontal,
} from 'lucide-react'
import './home.css'

export * from '@rspress/core/theme-original'

type Homepage = {
  hero: { actions: { text: string, link: string }[] }
  diagram: { alt: string, folders: [string, string] }
  features: { title: string, details: string, link: string }[]
} & FrontMatterMeta

const guideIcons = [Puzzle, SlidersHorizontal, ArchiveRestore]

export function HomeLayout() {
  const { frontmatter } = useFrontmatter()
  const { hero, diagram, features } = frontmatter as Homepage
  const lang = useLang()
  // Let Rspress render the original text and links for the Markdown and llms-full.txt outputs.
  if (import.meta.env.SSG_MD) return <RspressHome />

  // A language switch can leave the home URL without its trailing slash.
  const pageLink = (link: string) => link.replace(/^\.\//, lang === 'ja' ? '/ja/' : '/')
  const [install, guide] = hero.actions
  return (
    <main className="home">
      <section className="intro">
        <h1>{hero.text}</h1>
        <p>{hero.tagline}</p>
        <div className="actions">
          <Link href={pageLink(install.link)}>{install.text}<ArrowRight /></Link>
          <Link href={pageLink(guide.link)}><BookOpen />{guide.text}</Link>
        </div>
      </section>
      <div className="sync-diagram" role="img" aria-label={diagram.alt}>
        <Browser name="Safari" folder={diagram.folders[0]} />
        <div className="bridge">
          <svg viewBox="0 0 240 140" preserveAspectRatio="none" fill="none">
            <path d="M0 12H35C79 12 61 70 105 70H135C179 70 161 12 205 12H240
                     M0 70H240 M0 128H35C79 128 61 70 105 70H135C179 70 161 128 205 128H240" />
          </svg>
          <span><ArrowRightLeft /></span>
        </div>
        <Browser name="Chrome" folder={diagram.folders[1]} />
      </div>
      <div className="guides">
        {features.map(({ link, title, details }, index) => {
          const Icon = guideIcons[index]
          return (
            <Link key={link} href={pageLink(link)}>
              <Icon />
              <ArrowUpRight />
              <h2>{title}</h2>
              <p>{details}</p>
            </Link>
          )
        })}
      </div>
    </main>
  )
}

function Browser({ name, folder }: { name: string, folder: string }) {
  return (
    <div className="browser">
      <div className="browser-title">
        <span className={name === 'Safari' ? 'safari' : 'chrome'} />
        {name}
      </div>
      <div className="folder"><ChevronDown /><Folder />{folder}</div>
      <div className="bookmarks">
        <div><span className="figma" />Figma</div>
        <div><span className="linear" />Linear</div>
        <div><span className="vercel" />Vercel</div>
      </div>
    </div>
  )
}
