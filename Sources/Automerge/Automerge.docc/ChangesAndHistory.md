# Changes and history

Look at earlier versions of a document, and find who changed what.

## Versions

A document keeps every change, each identified by a ``ChangeHash``. Like a commit in Git, a change records which changes it follows. A version of a document is named by its ``Heads``: the changes that nothing follows yet. There can be more than one, after a merge.

```swift
let before = document.heads
try document.change { try $0.set("title", to: "Later") }

let earlier = try document.snapshot(at: before)
```

``Document/snapshot(at:)`` throws ``AutomergeError/unknownHeads`` if the document doesn't have that version. To edit from an earlier version, fork its snapshot and merge the fork back.

``Snapshot/changes(since:)`` lists the changes in a version, with the actor, author, message and date of each. A change made with `at: nil` has no date.

## What changed

``Snapshot/patches(from:)`` compares two versions. Each ``Patch`` names an object and says what happened to it. Apply them in order: positions in each patch are the ones after the patches before it.

Everything that changes a document returns a ``ChangeEvent``, with the heads before and after and the patches. To follow every change that a document gets, use ``Document/events()``:

```swift
for await change in document.events() where change.origin == .remote {
    try show(change.patches())
}
```

## Authors and actors

An ``ActorID`` identifies one copy of a document. Automerge makes it for you, and every change records it. An ``AuthorID`` identifies who makes the changes: a person, an app, or whatever else you attribute changes to. One author usually has several actors, such as one for each device.

Give the document its author when you make or load it, then look up the author of any change:

```swift
let document = try Document(data, author: AuthorID(uuid: person.id))
for change in try document.snapshot.changes() {
    print(change.author, change.timestamp)
}
```

The document's own author isn't saved, because different people can load the same data. Author IDs in changes are permanent and go to everyone who gets the document, so use a UUID rather than a name or an email address.

- **An actor has one author.** Automerge stores it in the actor's first change, so ``Change/recordedAuthor`` is `nil` for the others. ``ChangeMetadata/author`` and ``Document/author(of:)`` cover every change.
- **Changing the author changes the actor.** Setting ``Document/author`` gives the document a new actor.
- **Let the document choose its actors.** ``Document/setActor(_:)`` throws if the actor's changes have a different author.
- **A fork has its own actor**, and keeps the document's author.
