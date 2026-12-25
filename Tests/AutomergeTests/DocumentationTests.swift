import Automerge
import Testing

// The examples in the README and Automerge.docc. Keep them the same.

@Test func readmeExample() throws {
    let document = Document()
    let colors = try document.change { edit in
        try edit.makeList("colors", ["blue", "red"])
    }.result

    let other = document.snapshot.fork()
    try other.change { try $0.insert("green", at: 0, in: colors) }
    try document.change { try $0.remove(at: 0, from: colors) }

    try document.merge(other.snapshot)
    #expect(try document.snapshot.contents() == ["colors": ["green", "red"]])
}

@Test func quickstartExample() throws {
    let document = Document()
    let (title, tasks) = try document.change(message: "Start the list") { edit in
        try (edit.makeText("title", "Groceries"), edit.makeList("tasks", ["Milk", "Eggs"]))
    }.result
    try document.change { edit in
        try edit.insert(" for Friday", at: 9, in: title)
        try edit.append("Bread", to: tasks)
        try edit.set("done", to: false)
    }

    let snapshot = document.snapshot
    #expect(try snapshot.string(of: title) == "Groceries for Friday")
    #expect(try snapshot["done"] == .scalar(.bool(false)))
    #expect(try snapshot.contents(of: tasks) == ["Milk", "Eggs", "Bread"])

    let loaded = try Document(document.snapshot.save())
    #expect(loaded.heads == document.heads)

    let laptop = document.snapshot.fork()
    try laptop.change { try $0.append("Jam", to: tasks) }
    try document.change { try $0.remove(at: 0, from: tasks) }
    try document.merge(laptop.snapshot)
    #expect(try document.snapshot.contents(of: tasks) == ["Eggs", "Bread", "Jam"])
}

@Test func syncExample() throws {
    let (document, other) = (Document(), Document())
    try document.change { try $0.set("a", to: 1) }
    try other.change { try $0.set("b", to: 2) }

    let (here, there) = (SyncState(), SyncState())
    var isDone = false
    while !isDone {
        isDone = true
        if let message = document.syncMessage(for: here) {
            try other.receiveSyncMessage(message, from: there)
            isDone = false
        }
        if let message = other.syncMessage(for: there) {
            try document.receiveSyncMessage(message, from: here)
            isDone = false
        }
    }
    #expect(document.heads == other.heads)
}
