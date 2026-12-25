# Transactions and rollback

Keep part of an edit when a later step fails, or cancel the whole transaction.

## Catch an error inside a change

By default, an error that escapes ``Document/change(message:at:_:)`` rolls back the entire change. Use ``Transaction/attempt(_:)`` to group optional edits and catch the expected error **inside** the outer closure.

Here the imported list has no first item. The failed removal undoes the label in the same attempt. The earlier edit survives.

```swift
import Automerge

let document = Document()
try document.change { edit in
    try edit.set("done", to: false)
    do {
        try edit.attempt { group in
            try group.set("label", to: "Imported")
            let items = try group.makeList("items")
            try group.remove(at: 0, from: items)
        }
    } catch AutomergeError.indexOutOfRange {
        print("Skipped empty list")
    }
}
print(try document.snapshot.keys())  // ["done"]
```

## Keep a transaction open

Use ``Document/begin()`` when several calls need to contribute to the same change. The transaction sees its edits immediately. Other readers see the last committed version.

> Important: Finish the transaction before starting another one, merging, applying changes or receiving a sync message. Doing any of these while it is open stops the app. Queue incoming work until the transaction ends. Only the owner of a transaction opened with `begin()` can call `commit` or `rollback`. Calling either inside `change` or `attempt` also stops the app.

```swift
func setDone(in document: Document, confirmed: Bool) throws {
    var edit = document.begin()
    try edit.set("done", to: true)
    if confirmed {
        edit.commit()
    } else {
        edit.rollback()
    }
}

try setDone(in: document, confirmed: false)
if let done = try document.snapshot["done"]?.boolValue {
    print("After rollback:", done)  // false
}
try setDone(in: document, confirmed: true)
if let done = try document.snapshot["done"]?.boolValue {
    print("After commit:", done)  // true
}
```

Dropping an open transaction also rolls it back. In this example that covers an error thrown by `set`.
