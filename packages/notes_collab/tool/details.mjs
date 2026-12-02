// Support the explicit, balanced form of the web editor's details block.
export function details(md) {
  md.block.ruler.before('fence', 'native-details', (state, start, end, silent) => {
    const line = i => state.src.slice(state.bMarks[i] + state.tShift[i], state.eMarks[i])
    const opening = /^<details>\s*(?:<summary>(.*)<\/summary>)?\s*$/.exec(line(start))
    if (!opening) return false
    if (silent) return true
    let body = start + 1
    let summary = opening[1]
    if (summary === undefined) {
      const match = body < end && /^<summary>(.*)<\/summary>\s*$/.exec(line(body))
      if (!match) throw new Error('Unsupported details summary')
      summary = match[1]
      body++
    }
    let close = body
    for (; close < end && !/^<\/details>\s*$/.test(line(close)); close++) {
      if (/^<details>/.test(line(close))) throw new Error('Nested details')
    }
    if (close === end) throw new Error('Unclosed details')
    state.push('details_open', 'details', 1)
    state.push('detailsSummary_open', 'summary', 1)
    const heading = state.push('inline', '', 0)
    heading.content = summary.trim()
    heading.children = []
    state.push('detailsSummary_close', 'summary', -1)
    state.push('detailsContent_open', 'div', 1)
    state.md.block.tokenize(state, body, close)
    state.push('detailsContent_close', 'div', -1)
    state.push('details_close', 'details', -1)
    state.line = close + 1
    return true
  }, { alt: ['paragraph', 'reference', 'blockquote', 'list'] })
}
