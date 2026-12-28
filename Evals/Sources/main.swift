import Automerge
import Foundation

func heads(_ field: Any?) throws -> Heads {
    let hashes = try required(field as? [String], "Missing heads")
    return Heads(try hashes.map { try required(ChangeHash($0), "Invalid heads") })
}

struct Adapter {
    let version: String
    private var docs: [String: Document] = [:]
    // The API cannot rebuild an element ID from its description, so keep each one for later requests.
    private var elements: [String: ElementID] = [:]
    // The version of each document that the last incremental save reached.
    private var saved: [String: Heads] = [:]
    // What each document knows about each peer that it has connected to.
    private var sessions: [[String]: SyncState] = [:]

    init(version: String) { self.version = version }

    // Requests that anchor to the elements of a list or text, as it was at any given heads.
    private mutating func anchor(_ op: String, _ r: JSON, in doc: Document) throws -> Any {
        let version = try r["at"].map { try doc.snapshot(at: heads($0)) } ?? doc.snapshot
        switch try version.object(props(r["path"])) {
        case .list(let list): return try anchor(op, r, version, in: list)
        case .text(let text): return try anchor(op, r, version, in: text)
        case .map: throw Invalid("Expected a list or text")
        }
    }

    private mutating func anchor<Kind: SequenceObject>(
        _ op: String, _ r: JSON, _ version: Snapshot, in object: ObjectID<Kind>
    ) throws -> Any {
        switch op {
        case "cursor":
            // A position past the end makes a cursor that stays at the end.
            let bias: CursorBias = r["move"] as? String == "before" ? .before : .after
            return try version.cursor(at: r["index"] as? Int ?? .max, in: object, bias: bias).description
        case "elements":
            let ids = try version.elementIDs(0..<version.count(of: object), in: object)
            for id in ids { elements[id.description] = id }
            return ids.map(\.description)
        default:
            if let name = r["element"] as? String {
                return try version.position(of: required(elements[name], "Unknown element"), in: object) ?? NSNull()
            }
            let cursor = try required(Cursor(r["cursor"] as? String ?? ""), "Invalid cursor")
            return try version.position(of: cursor, in: object)
        }
    }

    // The patches, when the request asks for them.
    private func answer(_ r: JSON, _ change: ChangeEvent) throws -> Any {
        r["patches"] == nil ? NSNull() : try packed(change.patches())
    }

    mutating func request(_ r: JSON) throws -> Any {
        let op = try required(r["op"] as? String)
        if op == "hello" {
            return [
                "protocol": 2, "version": version,
                "capabilities": [
                    "core@1", "list@1", "text@1", "list-text@1", "counter@1", "numeric64@1",
                    "binary@1", "changes@1", "queue@1", "history@1", "conflicts@1",
                    "conflict-values@1",
                    "marks@1", "spans@1", "cursors@1", "cursor-before@1", "list-cursors@1",
                    "cursor-exchange@1", "elements@1", "sync@1", "patches@1",
                    "incremental@1", "edit-at@1",
                ],
            ] as JSON
        }
        if op == "reset" {
            docs.removeAll()
            saved.removeAll()
            elements.removeAll()
            sessions.removeAll()
            return NSNull()
        }
        let name = try required(r["doc"] as? String)
        let from = r["from"] as? String ?? ""
        if ["create", "load", "fork"].contains(op) {
            let bytes = try Data(hex: required(r["actor"] as? String))
            let actor = try required(ActorID(data: bytes), "Invalid actor")
            let doc: Document
            switch op {
            case "fork": doc = try required(docs[from], "Missing source").snapshot.fork()
            case "load":
                let data = try Data(hex: required(r["data"] as? String))
                doc = try Document(data)
            default: doc = Document(textEncoding: .unicodeScalar)
            }
            try doc.setActor(actor)
            docs[name] = doc
            saved[name] = nil  // Opening a file or a copy doesn't count as saving it.
            return NSNull()
        }
        let doc = try required(docs[name], "Unknown document \(name)")
        let session = [name, r["peer"] as? String ?? ""]
        switch op {
        case "edit":
            let mutations = try required(r["do"] as? [[Any]])
            // An edit to a past version happens in a fork of it, which has its own actor.
            let past = try r["at"].map { try doc.snapshot(at: heads($0)).fork() }
            try (past ?? doc).change(at: Date(timeIntervalSince1970: 0)) { edit in
                for mutation in mutations { try edit.edit(mutation) }
            }
            if let past { try doc.merge(past.snapshot) }
        case "merge":
            let other = try required(docs[from], "Missing source")
            return try answer(r, doc.merge(other.snapshot))
        case "save":
            saved[name] = doc.heads
            return doc.save().hex
        case "saveIncremental":
            let new = try doc.snapshot.encodedChanges(since: r["since"].map(heads) ?? saved[name] ?? .empty)
            if r["since"] == nil { saved[name] = doc.heads }
            return new.isEmpty ? NSNull() : new.hex
        case "loadIncremental":
            // Rust and JavaScript recover the changes before any damage here, and `apply` is strict.
            return try answer(r, doc.applyChangesBeforeDamage(Data(hex: required(r["data"] as? String))).event)
        case "diff": return try packed(doc.snapshot(at: heads(r["after"])).patches(from: heads(r["before"])))
        case "inspect":
            let view = try r["at"].map { try doc.snapshot(at: heads($0)) } ?? doc.snapshot
            var observation = Observation(view)
            return try observation.inspect()
        case "cursor", "elements", "position": return try anchor(op, r, in: doc)
        case "changes":
            return try doc.snapshot.changes(since: heads(r["since"])).map {
                try required(doc.change(with: $0.hash), "Missing change").bytes.hex
            }
        case "apply":
            var batch = Data()
            for bytes in try required(r["data"] as? [String]) {
                batch.append(try Data(hex: bytes))
            }
            return try answer(r, doc.apply(batch))
        case "connect":
            sessions[session] = try (r["state"] as? String).map { try SyncState(bytes: Data(hex: $0)) } ?? SyncState()
        case "saveSync": return try required(sessions[session], "Not connected").encode().hex
        case "send":
            let state = try required(sessions[session], "Not connected")
            return doc.syncMessage(for: state)?.hex ?? NSNull()
        case "receive":
            let state = try required(sessions[session], "Not connected")
            let message = try Data(hex: required(r["data"] as? String))
            return try answer(r, doc.receiveSyncMessage(message, from: state))
        default: throw Invalid("Unknown operation \(op)")
        }
        return NSNull()
    }
}

// scripts/evals.sh builds this executable, then passes the core version and package commit.
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: automerge-eval-swift VERSION\n".utf8))
    exit(2)
}

var adapter = Adapter(version: CommandLine.arguments[1])
while let line = readLine() {
    autoreleasepool {
        let response: JSON
        do {
            let message = try JSONSerialization.jsonObject(with: Data(line.utf8))
            response = ["ok": try adapter.request(required(message as? JSON))]
        } catch {
            response = ["error": String(describing: error)]
        }
        var bytes =
            (try? jsonBytes(response))
            ?? Data(#"{"error":"Could not encode response"}"#.utf8)
        bytes.append(10)
        FileHandle.standardOutput.write(bytes)
    }
}
