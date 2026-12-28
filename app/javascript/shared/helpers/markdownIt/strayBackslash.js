// FRESHDESK-SKIN: a "\" at the end of a line is a line break marker. When the
// markdown around it keeps it from being one (typed twice, or right above a
// list), it would show up as text, so it is dropped. The server does the same
// in emails (BaseMarkdownRenderer).
const BREAKS = ['softbreak', 'hardbreak'];

const dropStrayBackslashes = ({ tokens }) => {
  tokens.forEach((block, index) => {
    if (block.type !== 'inline') return;

    let dropped = false;
    block.children.forEach((token, position) => {
      const next = block.children[position + 1];
      if (token.type !== 'text' || (next && !BREAKS.includes(next.type)))
        return;
      const kept = token.content.replace(/\s*\\+\s*$/, '');
      dropped = dropped || kept !== token.content;
      token.content = kept;
    });

    const isEmpty = block.children.every(
      ({ type, content }) => type === 'text' && !content
    );
    if (dropped && isEmpty && tokens[index - 1]?.type === 'paragraph_open') {
      tokens[index - 1].hidden = true;
      tokens[index + 1].hidden = true;
    }
  });
};

export default function strayBackslashPlugin(md) {
  md.core.ruler.push('stray-backslash', dropStrayBackslashes);
}
