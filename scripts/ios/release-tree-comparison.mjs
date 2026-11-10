import {createHash} from 'node:crypto';

const sha = value => typeof value === 'string' && /^[a-f0-9]{40}$/.test(value);
const pathOK = value => typeof value === 'string' && value.length > 0
  && !/[\\\x00-\x1f\x7f]/.test(value)
  && !value.split('/').some(part => !part || part === '.' || part === '..')
  && Buffer.from(value).toString('utf8') === value;
const types = new Map([['100644', 'blob'], ['100755', 'blob'], ['120000', 'blob'], ['040000', 'tree'], ['160000', 'commit']]);
const fail = () => { throw Error('Cannot verify complete release comparison trees'); };

// Reconstruct every Git tree object, not just the provider's completeness flag.
// A dropped entry cannot retain the commit-bound root object identity.
export function verifyReleaseTree(tree, rootSha) {
  if (!sha(rootSha) || tree?.sha !== rootSha || tree.truncated !== false
    || !Array.isArray(tree.tree) || tree.tree.length > 100_000
    || Buffer.byteLength(JSON.stringify(tree.tree)) > 7 * 1024 * 1024) fail();
  const entries = new Map(), directories = new Map([['', rootSha]]), children = new Map([['', []]]);
  for (const entry of tree.tree) {
    if (!entry || !pathOK(entry.path) || !sha(entry.sha)
      || !types.has(entry.mode) || types.get(entry.mode) !== entry.type || entries.has(entry.path)) fail();
    entries.set(entry.path, entry);
    if (entry.type === 'tree') { directories.set(entry.path, entry.sha); children.set(entry.path, []); }
  }
  for (const entry of entries.values()) {
    const cut = entry.path.lastIndexOf('/'), parent = cut < 0 ? '' : entry.path.slice(0, cut);
    if (!directories.has(parent)) fail();
    const name = entry.path.slice(cut + 1);
    children.get(parent).push({entry, name, sortKey: Buffer.from(name + (entry.type === 'tree' ? '/' : '\0'))});
  }
  // Descendants are checked before their parents; no recursion or blob downloads.
  for (const [directory, expected] of [...directories].sort((a, b) => b[0].length - a[0].length)) {
    const rows = children.get(directory).sort((a, b) => Buffer.compare(a.sortKey, b.sortKey));
    const body = Buffer.concat(rows.flatMap(({entry, name}) => [
      Buffer.from((entry.mode === '040000' ? '40000' : entry.mode) + ' ' + name + '\0'), Buffer.from(entry.sha, 'hex'),
    ]));
    const actual = createHash('sha1').update(Buffer.from('tree ' + body.length + '\0')).update(body).digest('hex');
    if (actual !== expected) fail();
  }
  return new Map([...entries].filter(([, entry]) => entry.type !== 'tree'));
}

/** Existing read-only GitHub client, fixed repository and full immutable SHAs.
 * The caller must preserve its separate trusted-receipt and ancestry checks. */
export async function completeReleaseTreeChanges({baseSha, headSha, comparison, readCommit, readTree}) {
  if (!sha(baseSha) || !sha(headSha) || !['ahead', 'identical'].includes(comparison?.status)
    || comparison.base_commit?.sha !== baseSha || comparison.merge_base_commit?.sha !== baseSha
    || (comparison.status === 'identical' && baseSha !== headSha)) fail();
  const [base, head] = await Promise.all([readCommit(baseSha), readCommit(headSha)]);
  if (base?.sha !== baseSha || head?.sha !== headSha || !sha(base.tree?.sha) || !sha(head.tree?.sha)
    || comparison.base_commit?.commit?.tree?.sha !== base.tree.sha) fail();
  const baseTreeRead = readTree(base.tree.sha);
  const [baseTree, headTree] = await Promise.all([baseTreeRead,
    head.tree.sha === base.tree.sha ? baseTreeRead : readTree(head.tree.sha)]);
  const before = verifyReleaseTree(baseTree, base.tree.sha), after = verifyReleaseTree(headTree, head.tree.sha);
  const files = [];
  for (const path of [...new Set([...before.keys(), ...after.keys()])].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b)))) {
    const old = before.get(path), next = after.get(path);
    if (old && next && old.sha === next.sha && old.mode === next.mode && old.type === next.type) continue;
    files.push({filename: path, status: !old ? 'added' : !next ? 'removed' : 'modified', sha: (next || old).sha,
      ...(old ? {before: {mode: old.mode, type: old.type, sha: old.sha}} : {}),
      ...(next ? {after: {mode: next.mode, type: next.type, sha: next.sha}} : {})});
  }
  return {files, proof: {source: 'commit-bound-complete-git-trees', baseSha, headSha,
    baseTree: base.tree.sha, headTree: head.tree.sha, beforeLeaves: before.size, afterLeaves: after.size,
    changedPaths: files.length, inventorySha256: createHash('sha256').update(JSON.stringify(files)).digest('hex')}};
}
