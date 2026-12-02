import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import * as Y from 'yjs'
import { DocumentBridge } from './bridge.mjs'
import { Unsupported } from './markdown.mjs'

// Captured from Nextcloud Text 8.0.0 (stable34) in Chromium. Each synthetic
// source was passed to its setInitialYjsState with isRichEditor=true, then
// encoded using the web client's own Y.encodeStateAsUpdate.
const seeds = JSON.parse(readFileSync(new URL('../test/fixtures/text8_seeds.json', import.meta.url)))
test('bootstrap matches the web byte for byte and duplicate seeds are idempotent', () => {
  for (const { input, state } of seeds) {
    const native = new DocumentBridge(input, null)
    assert.equal(Buffer.from(native.state).toString('base64'), state, input)
    native.apply(Buffer.from(state, 'base64'))
    assert.equal(native.markdown, input)
    assert.equal(Buffer.from(native.state).toString('base64'), state)
    native.dispose()
  }
})

test('independent edits merge in the same paragraph without replacing a table', () => {
  const fixture = seeds.find(({ input }) => input.startsWith('before\n\n| H |'))
  const initial = Buffer.from(fixture.state, 'base64')
  const browser = new Y.Doc()
  Y.applyUpdate(browser, initial)
  const fragment = browser.getXmlFragment('default')
  const remoteText = fragment.get(0).get(0)
  const table = fragment.get(1)
  const changed = []
  browser.on('update', update => changed.push(update))
  remoteText.insert(0, 'Web ')
  const native = new DocumentBridge(fixture.input, initial)
  const update = native.edit(fixture.input.replace('before', 'before native'))
  native.apply(changed[0])
  Y.applyUpdate(browser, update)
  assert.equal(remoteText.toString(), 'Web before native')
  assert.equal(fragment.get(0).get(0), remoteText)
  assert.equal(fragment.get(1), table)
  assert.equal(native.markdown, fixture.input.replace('before', 'Web before native'))
  assert.deepEqual(native.state, Y.encodeStateAsUpdate(browser))
})

test('remote edit keeps source delimiters and the identifiers of untouched images', () => {
  const input = 'Title\n=====\n\n![icon](icon.png)\n\ntext'
  const native = new DocumentBridge(input, null)
  const peer = new Y.Doc()
  Y.applyUpdate(peer, native.state)
  const root = peer.getXmlFragment('default')
  const heading = root.get(0)
  const image = root.get(1)
  let incoming
  peer.once('update', update => { incoming = update })
  root.get(2).get(0).insert(4, ' edited')
  native.apply(incoming)
  assert.equal(native.markdown, input + ' edited')
  Y.applyUpdate(peer, native.edit(input.replace('text', 'new text edited')))
  assert.equal(root.get(0), heading)
  assert.equal(root.get(1), image)
  assert.equal(root.get(2).get(0).toString(), 'new text edited')
})

test('native edits around details and callouts preserve their web XML nodes', () => {
  for (const fixture of seeds.filter(s => s.input.startsWith('Before\n\n'))) {
    const state = Buffer.from(fixture.state, 'base64')
    const web = new Y.Doc()
    Y.applyUpdate(web, state)
    const fragment = web.getXmlFragment('default')
    const original = fragment.get(1)
    const xml = original.toString()
    const native = new DocumentBridge(fixture.input, state)
    Y.applyUpdate(web, native.edit(fixture.input.replace('Before', 'Changed')))
    assert.equal(fragment.get(1), original)
    assert.equal(original.toString(), xml)
    assert.equal(fragment.get(0).get(0).toString(), 'Changed')
    assert.deepEqual(native.state, Y.encodeStateAsUpdate(web))
  }
})

test('references and nested lists retain their structure through independent edits', () => {
  const examples = [
    { source: '[foo][ref]\n\n[ref]: https://example.org', word: 'foo', remote: '[foo edit]' },
    { source: 'Reference [term][id] here.\n\n[id]: https://example.org', word: 'term', remote: 'Web Reference' },
    { source: 'a\n\n::: info\n- row\n:::', word: 'row', remote: 'Web a' },
    { source: '- a\n  - \n  - b', word: 'b', remote: 'Web a' },
  ]
  for (const { source, word, remote } of examples) {
    const state = Buffer.from(seeds.find(s => s.input === source).state, 'base64')
    const native = new DocumentBridge(source, state)
    const web = new Y.Doc()
    Y.applyUpdate(web, state)
    const root = web.getXmlFragment('default')
    const original = root.toArray()
    const field = (source.startsWith('-') ? original[1] : original[0]).get(0)
    let update
    web.once('update', u => { update = u })
    field.insert(0, 'Web ', {})
    Y.applyUpdate(web, native.edit(source.replace(word, word + ' edit')))
    native.apply(update)
    assert.ok(native.markdown.includes(remote), native.markdown)
    assert.ok(native.markdown.includes(word + ' edit'), native.markdown)
    assert.deepEqual(native.state, Y.encodeStateAsUpdate(web))
    for (const [index, node] of original.entries()) assert.equal(root.get(index), node)
    // Re-open with no usable file copy, then use the reconstructed Markdown.
    const restored = new DocumentBridge('', native.state)
    assert.equal(restored.edit(restored.markdown).length, 0)
    assert.deepEqual(restored.state, native.state)
  }
})

test('unsupported local Markdown or remote nodes cannot be silently flattened', () => {
  const native = new DocumentBridge('Text', null)
  const before = native.state
  assert.throws(() => native.edit('Text\n\n[unused]: https://example.org'), Unsupported)
  assert.throws(() => native.edit('Footnote [^a]\n\n[^a]: note'), Unsupported)
  assert.deepEqual(native.state, before)
  const peer = new Y.Doc()
  Y.applyUpdate(peer, before)
  const root = peer.getXmlFragment('default')
  let extra
  peer.once('update', update => { extra = update })
  root.insert(0, [new Y.XmlElement('futureWidget')])
  assert.throws(() => native.apply(extra), Unsupported)
  assert.throws(() => native.state, Unsupported)
  assert.throws(() => native.edit('Text!'), Unsupported)
})

test('a missing dependency blocks snapshots until the missing update arrives', () => {
  const native = new DocumentBridge('First', null)
  const peer = new Y.Doc()
  Y.applyUpdate(peer, native.state)
  const field = peer.getXmlFragment('default').get(0).get(0)
  const updates = []
  peer.on('update', u => updates.push(u))
  field.insert(5, ' A')
  field.insert(7, ' B')
  native.apply(updates[1])
  assert.throws(() => native.state, Unsupported)
  native.apply(updates[0])
  assert.equal(native.markdown, 'First A B')
  assert.deepEqual(native.state, Y.encodeStateAsUpdate(peer))
})

test('a remote deletion waits for the insertion on which it depends', () => {
  const native = new DocumentBridge('Text', null)
  const web = new Y.Doc()
  Y.applyUpdate(web, native.state)
  const field = web.getXmlFragment('default').get(0).get(0)
  const updates = []
  web.on('update', update => updates.push(update))
  field.insert(4, ' temporary')
  field.delete(4, 10)
  native.apply(updates[1])
  assert.throws(() => native.state, Unsupported)
  native.apply(updates[0])
  assert.equal(native.markdown, 'Text')
  assert.deepEqual(native.state, Y.encodeStateAsUpdate(web))
})
