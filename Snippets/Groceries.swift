import Automerge

// A document starts as an empty map. Give the list a key in that map.
let phone = Document()
let start = try phone.change { edit in
    try edit.makeList("groceries", ["Milk", "Eggs"])
}
let groceries = start.result  // The ListID returned by the closure.
let original = phone.snapshot

// Both devices start with the same list. Each can edit it offline.
let laptop = original.fork()
try laptop.change { try $0.insert("Bread", at: 0, in: groceries) }
try phone.change { try $0.remove(at: 0, from: groceries) }

// A merge updates the receiver. Send the combined history back to the laptop.
try phone.merge(laptop.snapshot)
try laptop.merge(phone.snapshot)
print("Same history:", phone.heads == laptop.heads)  // true

// The phone removed Milk. Bread survives even though it also went in at zero.
func items(in snapshot: Snapshot) throws -> [String] {
    try snapshot.values(in: groceries).compactMap(\.stringValue)
}

print("Before:", try items(in: original))       // ["Milk", "Eggs"]
print("After:", try items(in: phone.snapshot))  // ["Bread", "Eggs"]

// save() returns Data. Your app chooses where to store it.
let data = phone.save()
let reopened = try Document(data)

// On the next launch, look up the list by key to get its ID again.
if let list = try reopened.snapshot["groceries"]?.listID {
    try reopened.change { try $0.append("Tea", to: list) }
    print("Reopened:", try reopened.snapshot.values(in: list).compactMap(\.stringValue))
    // ["Bread", "Eggs", "Tea"]
}
