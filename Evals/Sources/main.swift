import Automerge
import Foundation

func heads(_ field: Any?) throws -> Set<ChangeHash> {
    let hashes = try required(field as? [String], "Missing heads")
    return try required(Data(hex: hashes.joined()).heads(), "Invalid heads")
}

struct Adapter {
    let version: String
    private var docs: [String: Document] = [:]
    // The API cannot rebuild an element ID from its description, so keep each one for later requests.
    private var elements: [String: ElementId] = [:]
    // What each document knows about each peer that it has connected to.
    private var sessions: [[String]: SyncState] = [:]

    init(version: String) { self.version = version }

    // Requests that anchor to the elements of a list or text, as it was at any given heads.
    private mutating func anchor(_ op: String, _ r: JSON, in doc: Document) throws -> Any {
        let at = try r["at"].map(heads)
        let obj = try doc.sequence(r["path"], at: at)
        switch op {
        case "cursor":
            // A position past the end makes a cursor that stays at the end.
            let index = r["index"] as? UInt64 ?? UInt64(Int64.max)
            let move: MoveCursor = r["move"] as? String == "before" ? .before : .after
            let cursor = try at.map { try doc.cursor(obj: obj, position: index, heads: $0, move: move) }
                ?? doc.cursor(obj: obj, position: index, move: move)
            return cursor.description
        case "elements":
            let all = 0..<UInt64(Int64.max)
            let ids = try at.map { try doc.elementIds(obj: obj, range: all, heads: $0) }
                ?? doc.elementIds(obj: obj, range: all)
            for id in ids { elements[id.description] = id }
            return ids.map(\.description)
        default:
            if let name = r["element"] as? String {
                let id = try required(elements[name], "Unknown element")
                let found = try at.map { try doc.position(obj: obj, elementId: id, heads: $0) }
                    ?? doc.position(obj: obj, elementId: id)
                return found ?? NSNull()
            }
            let cursor = try required(Cursor(r["cursor"] as? String ?? ""), "Invalid cursor")
            return try at.map { try doc.position(obj: obj, cursor: cursor, heads: $0) }
                ?? doc.position(obj: obj, cursor: cursor)
        }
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
                    "incremental@1",
                ],
            ] as JSON
        }
        if op == "reset" {
            docs.removeAll()
            elements.removeAll()
            sessions.removeAll()
            return NSNull()
        }
        let name = try required(r["doc"] as? String)
        let from = r["from"] as? String ?? ""
        if ["create", "load", "fork"].contains(op) {
            let bytes = try Data(hex: required(r["actor"] as? String))
            let actor = try required(ActorId(data: bytes), "Invalid actor")
            let doc: Document
            switch op {
            case "fork": doc = try required(docs[from], "Missing source").fork()
            case "load":
                let data = try Data(hex: required(r["data"] as? String))
                doc = try Document(data)
            default: doc = Document(textEncoding: .unicodeScalar)
            }
            doc.actor = actor
            docs[name] = doc
            return NSNull()
        }
        let doc = try required(docs[name], "Unknown document \(name)")
        let session = [name, r["peer"] as? String ?? ""]
        switch op {
        case "edit":
            for mutation in try required(r["do"] as? [[Any]]) { try doc.edit(mutation) }
            doc.commitWith(timestamp: Date(timeIntervalSince1970: 0))
        case "merge":
            let other = try required(docs[from], "Missing source")
            if r["patches"] != nil { return try packed(doc.mergeWithPatches(other: other)) }
            try doc.merge(other: other)
        case "save": return doc.save().hex
        case "saveIncremental":
            let new = try r["since"].map { try doc.encodeChangesSince(heads: heads($0)) } ?? doc.encodeNewChanges()
            return new.isEmpty ? NSNull() : new.hex
        case "loadIncremental":
            let data = try Data(hex: required(r["data"] as? String))
            if r["patches"] != nil { return try packed(doc.applyEncodedChangesWithPatches(encoded: data)) }
            try doc.applyEncodedChanges(encoded: data)
        case "diff": return try packed(doc.difference(from: heads(r["before"]), to: heads(r["after"])))
        case "inspect":
            let view = try r["at"].map { try doc.forkAt(heads: heads($0)) } ?? doc
            var observation = Observation(view)
            return try observation.inspect()
        case "cursor", "elements", "position": return try anchor(op, r, in: doc)
        case "changes":
            // The public suffix API returns one concatenated buffer. Keep individual
            // change boundaries by subtracting the history at the requested frontier.
            let since = try heads(r["since"])
            let previous = since.isEmpty ? Set<ChangeHash>() : Set(try doc.forkAt(heads: since).getHistory())
            return try doc.getHistory().filter { !previous.contains($0) }.map {
                try required(doc.change(hash: $0), "Missing change").bytes.hex
            }
        case "apply":
            var batch = Data()
            for bytes in try required(r["data"] as? [String]) {
                batch.append(try Data(hex: bytes))
            }
            if r["patches"] != nil { return try packed(doc.applyEncodedChangesWithPatches(encoded: batch)) }
            if !batch.isEmpty { try doc.applyEncodedChanges(encoded: batch) }
        case "connect":
            sessions[session] = try (r["state"] as? String).map { try SyncState(bytes: Data(hex: $0)) } ?? SyncState()
        case "saveSync": return try required(sessions[session], "Not connected").encode().hex
        case "send":
            let state = try required(sessions[session], "Not connected")
            return doc.generateSyncMessage(state: state)?.hex ?? NSNull()
        case "receive":
            let state = try required(sessions[session], "Not connected")
            let message = try Data(hex: required(r["data"] as? String))
            if r["patches"] != nil {
                return try packed(doc.receiveSyncMessageWithPatches(state: state, message: message))
            }
            try doc.receiveSyncMessage(state: state, message: message)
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
            (try? JSONSerialization.data(withJSONObject: response))
            ?? Data(#"{"error":"Could not encode response"}"#.utf8)
        bytes.append(10)
        FileHandle.standardOutput.write(bytes)
    }
}
