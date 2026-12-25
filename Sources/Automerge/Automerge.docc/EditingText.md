# Editing text

Track a word through an insertion, format it and read the result.

## Choose a unit for positions

Use an editable text object for words people can edit together. Positions are integer offsets in the document’s ``TextEncoding``. The default counts Unicode scalars. Swift’s `String.count` counts extended grapheme clusters, so the two counts can differ.

```swift
import Automerge

let prefix = "👍🏽 "
print(prefix.count, prefix.unicodeScalars.count, prefix.utf16.count)  // 2 3 5

let document = Document()
let body = try document.change { edit in
    try edit.makeText("body", "Milk")
}.result
```

If your editor gives you UTF-16 ranges, create the document with `Document(textEncoding: .utf16)` and reopen it with `try Document(data, textEncoding: .utf16)`. The file doesn’t store that choice. Check `snapshot.textEncoding` before passing offsets between views.

## Follow the first letter

A ``Cursor`` tracks the element at a position. Here the cursor follows the M as the prefix moves it from offset zero to three. A mark stores a name and a value on a range. Your app decides how to draw it.

```swift
let before = document.snapshot
let cursor = try before.cursor(at: 0, in: body)
print(try before.position(of: cursor, in: body))  // 0

try document.change { edit in
    let end = try edit.count(of: body)
    try edit.mark(0..<end, name: "bold", value: true, expand: .none, in: body)
    try edit.insert(prefix, at: 0, in: body)
    try edit.append(" and eggs", to: body)
}

let after = document.snapshot
print(try after.string(of: body))                  // 👍🏽 Milk and eggs
print(try after.position(of: cursor, in: body))    // 3
for mark in try after.marks(in: body) {
    print(mark.name, mark.range)                   // bold 3..<7
}
```

``MarkExpansion/none`` keeps both insertions outside the bold range. Use `try after.spans(in: body)` to read runs of formatted text and block markers in order. Use ``Cursor/start`` or ``Cursor/end`` for a cursor that always stays at that edge.

## Replace a range

Use the offsets from the version you are editing. Resolve a cursor again after intervening edits.

```swift
try document.change { edit in
    let start = try edit.position(of: cursor, in: body)
    let end = start + "Milk".unicodeScalars.count
    try edit.replace(start..<end, with: "Bread", in: body)
}
print(try document.snapshot.string(of: body))  // 👍🏽 Bread and eggs
```

Both ends of an edit must fall between stored elements. Splitting a UTF-16 surrogate pair throws ``AutomergeError/insideCharacter``. Text written with ``TextEncoding/graphemeCluster`` can store several scalars as one element. Reopening with scalar offsets leaves that element intact, so even a scalar boundary can be inside it. See ``ElementID``.

When you have only the finished string, `try edit.update(body, to: newString)` computes the edits. Prefer replacing the actual range when your editor supplies it.
