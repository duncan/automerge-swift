import Automerge
import AutomergeCodable

struct Stop: Codable {
    let id: String
    var place: String
}

struct Trip: Codable {
    var title: String
    var notes: AutomergeText
    var votes: Counter
    var stops: [Stop]
}

let document = Document()
let trip = Trip(title: "Portugal", notes: "Pack light", votes: 0,
                stops: [Stop(id: "1", place: "Porto")])
try document.change { try $0.encode(trip) }

// The form opens. Keep the version that supplied the initial values.
let base = document.snapshot
var draft = try base.decode(Trip.self)
draft.votes += 1
draft.notes.value += ". Bring a jacket."

// Two more votes arrive from a different device while the form is open.
let other = base.fork()
try other.change { try $0.increment("votes", by: 2) }
try document.merge(other.snapshot)

// Save the edits relative to the version the person actually saw.
try document.encode(draft, changedFrom: base.heads)
let saved = try document.snapshot.decode(Trip.self)
print(saved.votes.value)  // 3
print(saved.notes.value)  // Pack light. Bring a jacket.
