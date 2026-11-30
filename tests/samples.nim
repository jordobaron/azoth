## Sample notes for the tests, from the design. `seedNotes` writes them
## into a folder.

import std/[algorithm, os, strutils, times]
import azoth/[markup, state, store, workspace]

type
  SampleNote* = tuple
    title: string
    daysAgo: int ## The age of the file, which orders the list of notes.
    body: string

func startsBlock(line: string): bool =
  let text = line.strip(trailing = false)
  text.len == 0 or text[0] in {'#', '>'} or fenceOf(text).len > 0 or
    listMarker(text).len > 0

func unwrap*(text: string): string =
  ## Joins the lines that wrap a paragraph or a list item. Thus a line break in
  ## the source of a sample is not in its note. Code stays as it is.
  var fence = ""
  var joins = false
  for line in text.split('\n'):
    if joins and fence.len == 0 and not line.startsBlock:
      result.add ' ' & line.strip
      continue
    if result.len > 0: result.add '\n'
    result.add line
    let mark = fenceOf(line)
    if fence.len > 0:
      if mark.len >= fence.len and line.strip == mark: fence = ""
    elif mark.len > 0: fence = mark
    joins = fence.len == 0 and mark.len == 0 and
      not line.isEmptyOrWhitespace and not line.startsWith('#')

const
  sampleNotes*: array[6, SampleNote] = [
    ("Hash maps", 0, unwrap"""
A hash map turns a key into a bucket index with `hash(key) % size`. Two keys can
land in the same bucket, and how the map handles that is most of its design.

## Separate chaining

Each bucket holds a list. `put` replaces a matching key or appends; `get` walks
the list. Simple, and it degrades gently as the table fills.

```
def put(self, key, value):
    bucket = self.buckets[self._index(key)]
    for i, (k, _) in enumerate(bucket):
        if k == key:
            bucket[i] = (key, value)
            return
    bucket.append((key, value))
```

## Open addressing

One entry per slot. On a collision, probe for another slot. Deleting needs a
tombstone so later probes keep going.

- Linear probing: cache-friendly, but runs of full slots form
- Quadratic probing: fewer runs, can skip free slots
- Double hashing: a second hash picks the step

> Both slow down as the table fills; resize before that happens.

More in [[Load factor]]."""),
    ("Load factor", 0, unwrap"""
Load factor is entries divided by buckets, `n / m`. It predicts how long chains,
or probe sequences, get.

## When to resize

- Chaining: around 1.0
- Open addressing: around 0.7
- Grow by doubling, so rehashing costs amortised O(1) per insert

Back to [[Hash maps]]."""),
    ("Reading list", 2, unwrap"""
- *Crafting Interpreters*, Robert Nystrom
- *Designing Data-Intensive Applications*, Martin Kleppmann
- *The Art of Computer Programming*, vol. 3, Donald Knuth

Start with the first; its hash table chapter pairs with [[Hash maps]]."""),
    ("Rust lifetimes", 2, unwrap"""
A lifetime names how long a reference stays valid. The borrow checker uses them
to prove no reference outlives the data it points to.

```
fn longest<'a>(x: &'a str, y: &'a str) -> &'a str {
    if x.len() > y.len() { x } else { y }
}
```

The result is valid for as long as the shorter-lived of `x` and `y`."""),
    ("Azoth", 2, unwrap"""
What this should be, and nothing more:

- A sidebar of notes
- A page to write on
- Markdown that renders as you type, with the syntax shown only on the line you
  are on
- Links between notes, written `[[Note name]]`"""),
    ("Dijkstra's algorithm", 30, unwrap"""
Shortest paths from one source, on a graph with non-negative edge weights.

- Set every distance to infinity, and the source to 0
- Take the closest node not yet visited
- Relax every edge leaving it
- Repeat until every node is visited

With a binary heap it runs in `O((V + E) log V)`.""")]

proc seedNotes*(dir: string) =
  ## Makes the folder with the sample notes in it, when it does not exist.
  if dirExists(dir): return
  createDir(dir)
  let now = getTime()
  for i, sample in sampleNotes:
    let path = dir / sample.title & ".md"
    writeFile(path, sample.body & "\n")
    # The first sample is the newest, thus it opens in the first tab. It is
    # a minute old, thus a note of a test is newer on a coarse clock too.
    let age = initDuration(days = sample.daysAgo, minutes = i + 1)
    setLastModificationTime(path, now - age)

proc useTrash*(dir: string) =
  ## Gives the tests an empty trash of their own in `dir`, through
  ## `XDG_DATA_HOME`. Thus a test does not fill the trash of the user.
  removeDir(dir)
  putEnv("XDG_DATA_HOME", dir)

proc restoreTrash*(dir, dataHome: string) =
  ## Removes the trash of the tests in `dir`, and gives `XDG_DATA_HOME` its
  ## value `dataHome` again.
  removeDir(dir)
  if dataHome.len > 0: putEnv("XDG_DATA_HOME", dataHome)
  else: delEnv("XDG_DATA_HOME")

proc openNewest*(ws: Workspace, count = 3) =
  ## Opens the newest notes in tabs, with the newest on screen, as the tests
  ## of a note start. The first one takes the place of the Home tab.
  let newest = ws.notes.sortedByIt(-it.modified.toUnixFloat)
  for note in newest[0 ..< min(count, newest.len)]:
    ws.open(note.id)
  if newest.len > 0: ws.open(newest[0].id)

proc freshWorkspace*(dir: string): Workspace =
  ## A workspace of a new folder of the sample notes at `dir`, with the
  ## newest notes in tabs.
  removeDir(dir)
  seedNotes(dir)
  result = newWorkspace(openState(":memory:"))
  result.openFolder(dir)
  result.openNewest()
