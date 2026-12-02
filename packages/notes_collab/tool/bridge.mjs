import * as Y from 'yjs'
import { updateYFragment, yXmlFragmentToProsemirrorJSON } from 'y-prosemirror'
import { fromByteArray } from 'base64-js'
import { parse, schema, serialize, Unsupported } from './markdown.mjs'

const binding = () => ({ mapping: new Map(), isOMark: new Map() })

function validate(json) {
  const spec = schema.nodes[json.type]
  if (!spec || Object.keys(json.attrs || {}).some(k => !(k in (spec.spec.attrs || {})))) {
    throw new Unsupported('Unrecognized node or attribute')
  }
  for (const mark of json.marks || []) {
    const type = schema.marks[mark.type]
    if (!type || Object.keys(mark.attrs || {}).some(k => !(k in (type.spec.attrs || {})))) {
      throw new Unsupported('Unrecognized formatting')
    }
  }
  for (const child of json.content || []) validate(child)
}

function read(fragment) {
  const json = yXmlFragmentToProsemirrorJSON(fragment)
  validate(json)
  const doc = schema.nodeFromJSON(json)
  doc.check()
  return doc
}

// A web peer may leave its last line with text. Keep that shape when remapping
// the Markdown, so typing cannot insert an unrelated blank paragraph.
function matchEnd(parsed, current) {
  const last = current.lastChild
  return last?.type.name === 'paragraph' && last.content.size && parsed.childCount > 1
    ? parsed.copy(parsed.content.cut(0, parsed.content.size - parsed.lastChild.nodeSize))
    : parsed
}

function renders(raw, node) {
  try { return matchEnd(parse(raw), node).eq(node) } catch { return false }
}

// A peer may change just one word while the native source uses different
// delimiters, indentation or line endings. Transplant the spelling change
// only when it still parses to the exact received tree.
function preserveSpelling(previous, raw, next, node) {
  let start = 0, end = 0
  while (start < previous.length && start < next.length && previous[start] === next[start]) start++
  while (end < previous.length - start && end < next.length - start &&
      previous[previous.length - end - 1] === next[next.length - end - 1]) end++
  const removed = previous.slice(start, previous.length - end)
  const inserted = next.slice(start, next.length - end)
  for (const context of [64, 16, 4, 1, 0]) {
    const before = previous.slice(Math.max(0, start - context), start)
    const after = previous.slice(previous.length - end, previous.length - end + context)
    const anchor = before + removed + after
    const index = raw.indexOf(anchor)
    if (!anchor || index < 0 || raw.lastIndexOf(anchor) !== index) continue
    const offset = index + before.length
    const candidate = raw.slice(0, offset) + inserted + raw.slice(offset + removed.length)
    if (renders(candidate, node)) return candidate
  }
  return null
}

function markdownFor(node, last, previous) {
  if (renders(last, node)) return last
  const raw = serialize(node)
  if (previous) {
    const candidate = preserveSpelling(serialize(previous), last, raw, node)
    if (candidate !== null) return candidate
  }
  if (!renders(raw, node)) throw new Unsupported('Cannot represent this document without losing formatting')
  return raw
}

export class DocumentBridge {
  constructor(markdown, state) {
    this.ydoc = new Y.Doc()
    this.fragment = this.ydoc.getXmlFragment('default')
    if (state !== null) {
      Y.applyUpdate(this.ydoc, state)
      if (this.ydoc.store.pendingStructs || this.ydoc.store.pendingDs) throw new Unsupported('Incomplete state')
    } else {
      const node = parse(markdown)
      const seed = new Y.Doc({ guid: 'seed' })
      seed.clientID = 0
      updateYFragment(seed, seed.getXmlFragment('default'), node, binding())
      Y.applyUpdate(this.ydoc, Y.encodeStateAsUpdate(seed))
      seed.destroy()
    }
    this.previous = read(this.fragment)
    this.markdown = markdownFor(this.previous, markdown)
  }

  get state() {
    if (!this.previous || this.ydoc.store.pendingStructs || this.ydoc.store.pendingDs) throw new Unsupported('Incomplete state')
    return Y.encodeStateAsUpdate(this.ydoc)
  }

  edit(markdown) {
    const current = this.previous
    // Refuse to reconcile a lossy Markdown view with collaborative XML.
    if (!current || this.ydoc.store.pendingStructs || this.ydoc.store.pendingDs) throw new Unsupported('Cannot modify this document')
    const next = matchEnd(parse(markdown), current)
    let change = new Uint8Array()
    const collect = update => { change = update }
    this.ydoc.on('update', collect)
    try {
      updateYFragment(this.ydoc, this.fragment, next, binding())
      this.previous = next
      this.markdown = markdown
      return change
    } finally { this.ydoc.off('update', collect) }
  }

  apply(update) {
    if (!update.length) return
    const previous = this.previous
    this.previous = null
    Y.applyUpdate(this.ydoc, update)
    const node = read(this.fragment)
    this.markdown = markdownFor(node, this.markdown, previous)
    this.previous = node
  }
  dispose() { this.ydoc.destroy() }
}

// Only data crosses the boundary into the JS runtime.
let live
if (typeof btoa === 'undefined') globalThis.btoa = input => fromByteArray(Uint8Array.from(input, c => c.charCodeAt(0)))
export function call(name, argument, entropy) {
  globalThis.entropy = entropy
  globalThis.cursor = 0
  switch (name) {
    case 'open':
      live = new DocumentBridge(argument.markdown, argument.state)
      return live.markdown
    case 'edit': return live.edit(argument)
    case 'apply': live.apply(argument); return live.markdown
    case 'state': return live.state
    case 'dispose': live?.dispose(); live = null; return null
    default: throw new Error('Unknown document operation')
  }
}
