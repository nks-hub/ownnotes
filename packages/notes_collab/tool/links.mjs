import { tokenize } from 'linkifyjs'
import linkRule from 'markdown-it/lib/rules_inline/link.mjs'

// Keep the spelling information that CommonMark normally drops after it
// resolves a link definition. The tokenizer still handles escapes and titles.
export function referenceLinks(md) {
  md.inline.ruler.before('link', 'native-reference', (state, silent) => {
    if (!state.env.references || state.src[state.pos] !== '[') return false
    const start = state.pos
    const close = md.helpers.parseLinkLabel(state, start, true)
    if (close < 0 || state.src[close + 1] === '(') return false
    const count = state.tokens.length
    if (!linkRule(state, silent)) return false
    if (silent) return true
    const suffix = state.src.slice(close + 1, state.pos)
    const label = suffix.length > 2 ? suffix.slice(1, -1) : state.src.slice(start + 1, close)
    const link = state.tokens.slice(count).find(t => t.type === 'link_open')
    link.attrSet('referenceLabel', label)
    link.attrSet('referenceType', !suffix ? 'shortcut' : suffix === '[]' ? 'collapsed' : 'full')
    state.env.usedLabels.add(md.utils.normalizeReference(label))
    return true
  })
}

export function referenceDefinitions(doc) {
  const definitions = new Map()
  doc.descendants(node => {
    for (const mark of node.marks) {
      const { referenceLabel: label, href, title } = mark.attrs
      if (!label || !href) continue
      const target = '<' + href.replace(/[<>\\]/g, '\\$&') + '>'
      const suffix = title ? ' "' + title.replace(/["\\]/g, '\\$&') + '"' : ''
      definitions.set(label, '[' + label + ']: ' + target + suffix)
    }
  })
  return [...definitions.values()].join('\n')
}

export function wikiLinks(markdown) {
  markdown.inline.ruler.before('image', 'wiki', (state, silent) => {
    const source = state.src.slice(state.pos)
    const match = /^(!?)\[\[([^\]\n]+)\]\]/.exec(source)
    if (!match || state.src[state.pos - 1] === '[') return false
    const name = match[2]
    const pipe = name.indexOf('|')
    const target = pipe < 0 || match[1] ? name : name.slice(0, pipe)
    if (!target || (!match[1] && /[[*]/.test(target))) return false
    if (silent) return true
    if (match[1]) {
      const image = state.push('image', 'img', 0)
      image.attrSet('src', target)
      image.attrSet('wiki', 'true')
      image.children = []
      image.content = target
    } else {
      const link = state.push('link_open', 'a', 1)
      link.attrSet('href', target)
      link.attrSet('wiki', 'true')
      state.push('text', '', 0).content = pipe < 0 ? target : name.slice(pipe + 1)
      state.push('link_close', 'a', -1)
    }
    state.pos += match[0].length
    return true
  })
}

// Tiptap autolinks the last word of the first changed text block when
// setContent loads the entire document. Ordinary URLs elsewhere remain text.
export function linkLastWord(root) {
  function firstTextBlock(node) {
    if (['paragraph', 'heading', 'tableHeader', 'codeBlock', 'frontMatter'].includes(node.type)) return node
    for (const child of node.content || []) {
      const found = firstTextBlock(child)
      if (found) return found
    }
  }
  const block = firstTextBlock(root)
  if (!block?.content || block.type === 'codeBlock' || block.type === 'frontMatter') return
  const text = block.content.map(run => run.text ?? ' ').join('')
  const word = /\S+(?=\s*$)/.exec(text)
  if (!word || !/^[(\[]?https?:\/\//i.test(word[0])) return
  const pieces = tokenize(word[0]).map(t => t.toObject('http'))
  const url = pieces.find(p => p.isLink)
  if (!url || !(pieces.length === 1 ||
      (pieces.length === 3 && ['()', '[]'].includes(pieces[0].value + pieces[2].value)))) return
  const start = word.index + url.start, end = word.index + url.end
  let offset = 0
  const runs = []
  for (const run of block.content) {
    const at = offset
    offset += run.text?.length ?? 1
    if (offset <= start || at >= end) {
      runs.push(run)
      continue
    }
    if (!run.text || run.marks?.some(m => m.type === 'link' || m.type === 'code')) return
    const a = Math.max(start - at, 0), b = Math.min(end - at, run.text.length)
    if (a) runs.push({ ...run, text: run.text.slice(0, a) })
    runs.push({ ...run, text: run.text.slice(a, b), marks: [...(run.marks || []), { type: 'link', attrs: { href: url.href } }] })
    if (b < run.text.length) runs.push({ ...run, text: run.text.slice(b) })
  }
  block.content = runs
}
