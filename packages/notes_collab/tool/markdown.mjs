import MarkdownIt from 'markdown-it'
import highlight from 'markdown-it-mark'
import tables from 'markdown-it-multimd-table'
import container from 'markdown-it-container'
import { tex } from '@mdit/plugin-tex'
import { Schema } from 'prosemirror-model'
import { MarkdownSerializer, defaultMarkdownSerializer as common } from 'prosemirror-markdown'
import { linkLastWord, referenceDefinitions, referenceLinks, wikiLinks } from './links.mjs'
import { details } from './details.mjs'

const optional = { default: null }
const direction = { dir: optional }
const list = { isList: { default: true }, bullet: { default: '-' } }
const linkAttrs = { href: optional, title: optional, isWikiLink: { default: false }, referenceLabel: optional, referenceType: optional }
const imageAttrs = { src: optional, alt: optional, title: optional, width: optional, height: optional, isWikiLink: { default: false } }
const cellAttrs = { ...direction, colspan: { default: 1 }, rowspan: { default: 1 }, colwidth: optional, align: optional }
const node = (content, attrs) => ({ group: 'block', content, attrs })

export const schema = new Schema({
  nodes: {
    doc: { content: 'block+' },
    text: { group: 'inline' },
    paragraph: node('inline*', direction),
    heading: node('inline*', { ...direction, level: { default: 1 } }),
    blockquote: node('block+', direction),
    bulletList: node('listItem+', list),
    orderedList: node('listItem+', { start: { default: 1 }, type: optional, isList: { default: true } }),
    listItem: { content: 'paragraph block*', attrs: direction },
    taskList: node('taskItem+', list),
    taskItem: { content: 'paragraph block*', attrs: { ...direction, checked: { default: false } } },
    horizontalRule: node('', { markup: { default: '---' } }),
    image: node('', imageAttrs),
    imageInline: { inline: true, group: 'inline', attrs: imageAttrs },
    codeBlock: { ...node('text*', { language: { default: 'plaintext' } }), marks: '' },
    hardBreak: { inline: true, group: 'inline', attrs: { syntax: { default: '  ' } } },
    table: node('tableHeadRow tableRow*'),
    tableHeadRow: { content: 'tableHeader+' },
    tableRow: { content: 'tableCell+' },
    tableHeader: { content: 'inline*', attrs: cellAttrs },
    tableCell: { content: 'paragraph', attrs: cellAttrs },
    frontMatter: { ...node('text*', { language: { default: 'yaml' } }), marks: '' },
    inlineMath: { inline: true, group: 'inline', attrs: { latex: optional } },
    blockMath: node('', { latex: optional }),
    callout: node('paragraph+', { ...direction, type: { default: 'info' } }),
    details: node('detailsSummary detailsContent', { openDetails: { default: false } }),
    detailsSummary: { content: 'text*', attrs: direction },
    detailsContent: { content: 'block+' },
  },
  marks: {
    link: { attrs: linkAttrs },
    strong: {},
    highlight: {},
    em: {},
    strike: {},
    underline: {},
    code: { excludes: 'em strike strong underline' },
    'keep-syntax': {},
  },
})

export class Unsupported extends Error {}
function reject() { throw new Unsupported('Unsupported Markdown or document structure') }

const md = new MarkdownIt('commonmark', { html: false })
  .enable(['strikethrough', 'table']).use(highlight).use(wikiLinks).use(referenceLinks)
  .use(tables, { multiline: true, rowspan: false, multibody: false }).use(details)
  .use(tex, { render: () => { throw new Error('Only Markdown tokens are used') } })
for (const kind of ['info', 'warn', 'error', 'success']) md.use(container, kind)
md.inline.ruler.before('html_inline', 'native-break', (state, silent) => {
  const tag = /^<br\s*\/?>/.exec(state.src.slice(state.pos))
  if (!tag) return false
  if (!silent) state.push('html_break', 'br', 0)
  state.pos += tag[0].length
  return true
})
// At this stage escaped punctuation is still a text_special token. Once
// markdown-it joins adjacent text, literal and unescaped markers look alike.
md.core.ruler.before('text_join', 'native-markers', state => {
  for (const token of state.tokens) {
    if (token.type !== 'inline') continue
    token.children = token.children.flatMap(child => {
      if (child.type !== 'text') return [child]
      return child.content.split(/([\x60*\\~[\]]+)/).filter(Boolean).map(part => {
        const marked = part.length === 1 && /^[\x60*\\~[\]]$/.test(part)
        const run = new state.Token(marked ? 'literal_marker' : 'text', '', 0)
        run.content = part
        return run
      })
    })
  }
})
const blocks = { paragraph: 'paragraph', heading: 'heading', blockquote: 'blockquote', bullet_list: 'bulletList', ordered_list: 'orderedList', list_item: 'listItem', table: 'table', th: 'tableHeader', td: 'tableCell', details: 'details', detailsSummary: 'detailsSummary', detailsContent: 'detailsContent' }

// Nextcloud's text direction is the first strong LTR or RTL character.
function textDirection(value) {
  const match = /[A-Za-z\u00c0-\u00d6\u00d8-\u00f6\u00f8-\u02b8\u0300-\u07ff\u0800-\u1fff\u200e\u2c00-\ufdfd\ufe00-\ufeff]/.exec(value)
  if (!match) return null
  return /[\u0591-\u07ff\ufb1d-\ufdfd\ufe70-\ufefc]/.test(match[0]) ? 'rtl' : 'ltr'
}

function textNode(text, marks) {
  return { type: 'text', text, marks: [...marks] }
}

function inline(token) {
  const out = [], marks = []
  for (const t of token.children) {
    if (t.type === 'text' || t.type === 'softbreak') {
      if (!t.content && t.type === 'text') continue
      // The web editor has extra inline parsers and URL detection.
      if (/(?:\[\[|==|@\[[^\]]+\])/i.test(t.content)) reject()
      out.push(textNode(t.type === 'softbreak' ? '\n' : t.content, marks))
    } else if (t.type === 'literal_marker') {
      out.push(textNode(t.content, [...marks, { type: 'keep-syntax' }]))
    } else if (t.type === 'image') {
      if (marks.length) reject()
      const wiki = t.attrGet('wiki') === 'true'
      const alt = wiki ? t.content : md.renderer.renderInlineAsText(t.children, md.options, {})
      out.push({ type: 'imageInline', attrs: { src: t.attrGet('src'), alt, title: t.attrGet('title'), isWikiLink: wiki } })
    } else if (t.type === 'math_inline') {
      if (marks.length) reject()
      out.push({ type: 'inlineMath', attrs: { latex: t.content } })
    } else if (t.type === 'html_break') {
      out.push({ type: 'hardBreak', attrs: { syntax: 'html' } })
    } else if (t.type === 'code_inline') {
      out.push(textNode(t.content, [...marks, { type: 'code' }]))
    } else if (t.type === 'hardbreak') {
      const parts = token.content.match(/(?: {2,}|\\)\n/g)
      if (!parts || new Set(parts.map(p => p[0])).size !== 1) reject()
      out.push({ type: 'hardBreak', attrs: { syntax: parts[0][0] === '\\' ? '\\' : '  ' } })
    } else if (t.type.endsWith('_open')) {
      const rule = t.type.slice(0, -5)
      const mark = rule === 's' ? 'strike' : rule === 'mark' ? 'highlight' :
        rule === 'strong' && t.markup === '__' ? 'underline' : rule
      if (!schema.marks[mark]) reject()
      const attrs = mark === 'link' ? { href: t.attrGet('href'), title: t.attrGet('title'), isWikiLink: t.attrGet('wiki') === 'true',
        referenceLabel: t.attrGet('referenceLabel'), referenceType: t.attrGet('referenceType') } : undefined
      if (attrs?.title === 'preview') reject()
      marks.push({ type: mark, attrs })
    } else if (t.type.endsWith('_close')) {
      marks.pop()
    } else reject()
  }
  const merged = []
  const isElement = child => child && (child.type !== 'text' || child.marks.length)
  for (const [index, child] of out.entries()) {
    // Tiptap's HTML parser drops newline-only text between two elements.
    if (child.type === 'text' && !child.marks.length && /^[ \t\r\n]*\n[ \t\r\n]*$/.test(child.text) &&
      isElement(out[index - 1]) && isElement(out[index + 1])) continue
    const previous = merged.at(-1)
    if (previous?.type === 'text' && child.type === 'text' &&
        JSON.stringify(previous.marks) === JSON.stringify(child.marks)) {
      previous.text += child.text
    } else merged.push(child)
  }
  return merged
}

function taskGroups(block) {
  if (block.type !== 'bulletList') return [block]
  const groups = []
  for (const item of block.content) {
    const para = item.content[0]
    // '[', 'x' or space, and ']' may be separate keep-syntax runs.
    const all = (para?.content ?? []).map(t => t.text ?? '').join('')
    const marker = /^\[([ xX])\] /.exec(all)
    if (marker) {
      let remove = 4
      for (const run of para.content) {
        if (!remove) break
        if (typeof run.text !== 'string') reject()
        const n = Math.min(remove, run.text.length)
        run.text = run.text.slice(n)
        remove -= n
      }
      para.content = para.content.filter(t => t.type !== 'text' || t.text)
      item.type = 'taskItem'
      item.attrs = { checked: marker[1] !== ' ' }
    }
    const kind = marker ? 'taskList' : 'bulletList'
    if (groups.at(-1)?.type !== kind) groups.push({ type: kind, attrs: block.attrs, content: [] })
    groups.at(-1).content.push(item)
  }
  return groups
}

function fitWebBlocks(block) {
  if (block.content) block.content = block.content.flatMap(fitWebBlocks)
  if (block.type === 'callout') {
    // Text's callout only accepts paragraphs. Its DOM parser closes the
    // callout before a contained list and leaves the rest as siblings.
    const i = block.content.findIndex(n => n.type !== 'paragraph')
    if (i < 0) return [block]
    if (!['bulletList', 'orderedList', 'taskList'].includes(block.content[i].type)) reject()
    const outside = block.content.splice(i)
    if (!block.content.length) block.content.push({ type: 'paragraph' })
    return [block, ...outside]
  }
  if (!['bulletList', 'orderedList'].includes(block.type) ||
      !block.content.some(item => item.content[0]?.type === 'heading')) return [block]
  // An indented bare '-' may turn the preceding line into a Setext heading.
  // A list item needs a paragraph first. The web parser fills the empty item
  // and lifts the heading and following blocks outside the enclosing list.
  const result = []
  let items = []
  for (const item of block.content) {
    items.push(item)
    if (item.content[0]?.type !== 'heading') continue
    const outside = item.content
    item.content = [{ type: 'paragraph' }]
    result.push({ ...block, content: items }, ...outside)
    items = []
  }
  if (items.length) result.push({ ...block, content: items })
  return result
}

export function parse(source) {
  const root = { type: 'doc', content: [] }
  if (/^---(?:\r?\n|$)/.test(source)) {
    const yaml = /^---(?:\r?\n([\s\S]*?)(?:\r?\n)?---(?:\r?\n|$)|$)/.exec(source)
    if (!yaml) reject()
    root.content.push({ type: 'frontMatter', content: yaml[1] ? [textNode(yaml[1], [])] : [] })
    source = source.slice(yaml[0].length)
  }
  const context = { usedLabels: new Set() }
  const tokens = md.parse(source, context)
  // Unused definitions have no XML node. Footnotes use a different Text
  // extension and cannot be represented as links.
  if (Object.keys(context.references ?? {}).some(label => label.startsWith('^') || !context.usedLabels.has(label))) reject()
  const parents = [root]
  let head = false
  for (const t of tokens) {
    if (/^(?:thead|tbody)_(?:open|close)$/.test(t.type)) {
      head = t.type === 'thead_open'
      continue
    }
    const parent = parents.at(-1)
    if (t.type.endsWith('_open')) {
      const type = t.type === 'tr_open' ? head ? 'tableHeadRow' : 'tableRow' :
        t.type.startsWith('container_') ? 'callout' : blocks[t.type.slice(0, -5)]
      if (!type) reject()
      if ((type === 'tableCell' || type === 'tableHeader') && t.attrs?.some(([key]) => key !== 'style')) reject()
      const attrs = type === 'heading' ? { level: Number(t.tag.slice(1)) }
        : type === 'bulletList' ? { bullet: t.markup }
        : type === 'orderedList' ? { start: Number(t.attrGet('start') || 1) }
        : type === 'callout' ? { type: t.type.split('_')[1] }
        : type === 'tableCell' || type === 'tableHeader' ? { align: t.attrGet('style')?.split(':')[1] ?? null } : {}
      const child = { type, attrs, content: [] }
      if (t.hidden || type === 'heading' || type === 'tableHeader') child.collapse = true
      parent.content.push(child)
      parents.push(child)
    } else if (t.type.endsWith('_close')) {
      const block = parents.pop()
      if (['callout', 'detailsContent', 'listItem'].includes(block.type) && !block.content.length) block.content.push({ type: 'paragraph' })
      if (block.type === 'tableCell') {
        block.content = [{ type: 'paragraph', content: block.content }]
      }
      if (block.type === 'bulletList') {
        const container = parents.at(-1).content
        container.splice(container.length - 1, 1, ...taskGroups(block))
      }
    } else if (t.type === 'inline') {
      parent.content.push(...inline(t))
      if (parent.collapse) {
        for (const run of parent.content) {
          if (run.type === 'text') run.text = run.text.replace(/[ \t\r\n]+/g, ' ')
        }
      }
      if (parent.type === 'paragraph' && parent.content.length === 1 && parent.content[0].type === 'imageInline') {
        const image = parent.content[0]
        parent.type = 'image'
        parent.attrs = image.attrs
        parent.content.length = 0
      }
    } else if (t.type === 'fence' || t.type === 'code_block') {
      if (/\s/.test(t.info.trim())) reject()
      const value = t.content.replace(/\n$/, '')
      parent.content.push({ type: 'codeBlock', attrs: { language: t.info.trim() || 'plaintext' },
        content: value ? [textNode(value, [])] : [] })
    } else if (t.type === 'math_block') {
      parent.content.push({ type: 'blockMath', attrs: { latex: t.content } })
    } else if (t.type === 'hr') {
      parent.content.push({ type: 'horizontalRule', attrs: { markup: t.markup } })
    } else reject()
  }
  root.content.push({ type: 'paragraph' })
  fitWebBlocks(root)
  function assignDirections(n) {
    if (n.type === 'text') return n.text
    const text = (n.content || []).map(assignDirections).join('')
    if (schema.nodes[n.type].spec.attrs?.dir) n.attrs = { ...n.attrs, dir: textDirection(text) }
    return text
  }
  assignDirections(root)
  linkLastWord(root)
  const doc = schema.nodeFromJSON(root)
  try { doc.check() } catch { reject() }
  return doc
}

const n = common.nodes
const serializer = new MarkdownSerializer({
  paragraph: n.paragraph, heading: n.heading, blockquote: n.blockquote, text: n.text,
  horizontalRule: n.horizontal_rule, bulletList: n.bullet_list, listItem: n.list_item,
  image(s, node) { renderImage(s, node); s.closeBlock(node) },
  imageInline: renderImage,
  frontMatter(s, node) { s.write('---\n'); s.text(node.textContent, false); s.write('\n---'); s.closeBlock(node) },
  table(s, node) {
    const width = node.firstChild.childCount
    node.forEach((row, _, index) => {
      if (row.childCount !== width) reject()
      const cells = row.content.content.map(cell => {
        const paragraph = cell.type.name === 'tableHeader' ? schema.nodes.paragraph.create(null, cell.content) : cell.firstChild
        const value = serializer.serialize(schema.nodes.doc.create(null, [paragraph]))
        if (value.includes('\n')) reject()
        return value.replace(/\|/g, '\\|')
      })
      s.write('| ' + cells.join(' | ') + ' |\n')
      if (!index) {
        const align = { left: ':---', right: '---:', center: ':---:' }
        s.write('| ' + row.content.content.map(cell => align[cell.attrs.align] || '---').join(' | ') + ' |\n')
      }
    })
    s.closeBlock(node)
  },
  orderedList(s, node) {
    const start = node.attrs.start
    const width = String(start + node.childCount - 1).length
    s.renderList(node, ' '.repeat(width + 2), i => String(start + i).padStart(width) + '. ')
  },
  taskList: n.bullet_list,
  taskItem(s, node) { s.write(node.attrs.checked ? '[x] ' : '[ ] '); s.renderContent(node) },
  hardBreak(s, node) { s.write(node.attrs.syntax === 'html' ? '<br>' : node.attrs.syntax + '\n') },
  inlineMath(s, node) { s.write('$' + node.attrs.latex + '$') },
  blockMath(s, node) { s.write('$$\n'); s.text(node.attrs.latex, false); s.ensureNewLine(); s.write('$$'); s.closeBlock(node) },
  callout(s, node) { s.write('::: ' + node.attrs.type + '\n'); s.renderContent(node); s.ensureNewLine(); s.write(':::'); s.closeBlock(node) },
  details(s, node) { s.write('<details>\n'); s.renderContent(node); s.ensureNewLine(); s.write('</details>'); s.closeBlock(node) },
  detailsSummary(s, node) { s.write('<summary>'); s.renderInline(node); s.write('</summary>\n') },
  detailsContent(s, node) { s.renderContent(node) },
  codeBlock(s, node) {
    const ticks = node.textContent.match(/\x60+/g) || []
    const width = Math.max(3, ...ticks.map(t => t.length + 1))
    const fence = String.fromCharCode(96).repeat(width)
    s.write(fence + (node.attrs.language === 'plaintext' ? '' : node.attrs.language) + '\n')
    s.text(node.textContent, false)
    s.write('\n' + fence)
    s.closeBlock(node)
  },
}, {
  ...common.marks,
  link: {
    ...common.marks.link,
    open(s, mark, parent, index) {
      if (mark.attrs.referenceType) return '['
      if (!mark.attrs.isWikiLink) return common.marks.link.open(s, mark, parent, index)
      const target = mark.attrs.href
      return parent.child(index).text === target ? '[[' : '[[' + target + '|'
    },
    close(s, mark, parent, index) {
      if (mark.attrs.referenceType === 'full') return '][' + mark.attrs.referenceLabel + ']'
      if (mark.attrs.referenceType === 'collapsed') return '][]'
      if (mark.attrs.referenceType === 'shortcut') return ']'
      return mark.attrs.isWikiLink ? ']]' : common.marks.link.close(s, mark, parent, index)
    },
  },
  strike: { open: '~~', close: '~~', mixable: true, expelEnclosingWhitespace: true },
  highlight: { open: '==', close: '==', mixable: true, expelEnclosingWhitespace: true },
  underline: { open: '__', close: '__', mixable: true, expelEnclosingWhitespace: true },
  'keep-syntax': { open: '', close: '', escape: false, mixable: true },
}, { hardBreakNodeName: 'hardBreak' })

function renderImage(state, node) {
  if (node.attrs.isWikiLink) state.write('![[' + node.attrs.src + ']]')
  else n.image(state, node)
}

export function serialize(doc) {
  // The last empty paragraph belongs to the web editor's trailing node.
  const blocks = doc.content.content.slice()
  if (blocks.at(-1)?.type.name === 'paragraph' && !blocks.at(-1).content.size) blocks.pop()
  const markdown = serializer.serialize(schema.nodes.doc.create(null, blocks), { tightLists: true })
  const definitions = referenceDefinitions(doc)
  return definitions ? markdown + '\n\n' + definitions : markdown
}
