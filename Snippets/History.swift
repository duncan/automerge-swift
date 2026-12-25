import Automerge

let document = Document()
let title = try document.change { edit in
    try edit.makeText("title", "Groceries")
}.result
let before = document.snapshot
let laptop = before.fork()

// Both devices edit the same text object. Each sets a whole string for the shop.
let name = "Corner store"
try document.change { edit in
    try edit.append(" for Friday", to: title)
    try edit.set("shop", to: .string(name))
}
try laptop.change { try $0.insert("Weekend ", at: 0, in: title) }
try laptop.change { try $0.set("shop", to: "Market") }

// Subscribe before the merge. One event can bring in several changes.
let events = document.events()
try document.merge(laptop.snapshot)
for await event in events {
    let incoming = try event.snapshot.changes(since: event.before)
    print("Changes received:", incoming.count)  // 2
    print("Before:", try before.string(of: title))         // Groceries
    print("Merged:", try event.snapshot.string(of: title)) // Weekend Groceries for Friday

    // A subscript gives the visible shop. The candidates include both choices.
    let shops = try event.snapshot.candidates("shop").compactMap { $0.value.stringValue }
    print("Choices:", shops.sorted())  // ["Corner store", "Market"]
    break
}

// Once the person chooses a shop, writing it again resolves the conflict.
try document.change { try $0.set("shop", to: "Market") }
print("Choices remaining:", try document.snapshot.candidates("shop").count)  // 1
