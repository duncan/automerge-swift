import Automerge
import Foundation

// ObjectID publishes the serialized ExId only in its debugDescription.
// Validate the v0 layout and fail closed if either representation changes.
// See ExId::to_bytes in Automerge core's rust/automerge/src/exid.rs.
extension ObjectID {
    func portableID() throws -> String {
        let bytes = try Data(hex: debugDescription)
        guard bytes.first == 0x10 else { throw Invalid("Unsupported object ID tag") }
        var rest = bytes.dropFirst()
        func unsigned() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard let byte = rest.popFirst(), shift < 63 || byte <= 1 else {
                    throw Invalid("Invalid object ID integer")
                }
                value |= UInt64(byte & 0x7f) << shift
                if byte < 128 { return value }
            }
            throw Invalid("Overflow in object ID")
        }
        let size = try unsigned()
        guard size > 0, size <= rest.count else { throw Invalid("Invalid actor length") }
        let actor = rest.prefix(Int(size)).hex
        rest = rest.dropFirst(Int(size))
        _ = try unsigned()  // Actor table index is a local lookup hint.
        let counter = try unsigned()
        guard counter > 0, rest.isEmpty else { throw Invalid("Invalid object ID") }
        return "\(counter)@\(actor)"
    }
}

struct Observation {
    let doc: Snapshot
    private var objects: [String: String] = [:]
    private var conflicts: [String: [String: JSON]] = [:]
    private var marks: [String: [JSON]] = [:]
    private var spans: [String: [JSON]] = [:]

    init(_ doc: Snapshot) { self.doc = doc }

    mutating func inspect() throws -> JSON {
        let state = try map(.root, "", visible: true)
        var graph: [String: [String]] = [:]
        var actors: [String: String] = [:]
        for change in try doc.changes() {
            graph[change.hash.description] = change.deps.map(\.description).sorted()
            actors[change.hash.description] = change.actorID.description.lowercased()
        }
        return [
            "state": state, "objects": objects, "conflicts": conflicts,
            "marks": marks, "spans": spans, "graph": graph, "actors": actors,
            "heads": doc.heads.hashes.map(\.description).sorted(),
        ]
    }

    private mutating func recordConflicts(_ all: [Candidate], at ptr: String) throws {
        guard all.count > 1 else { return }
        var values: [String: JSON] = [:]
        for candidate in all { values[candidate.id.description] = try pack(candidate.value, ptr, visible: false) }
        conflicts[ptr] = values
    }

    private mutating func recordRichText(_ text: TextID, at ptr: String) throws {
        let found = try doc.marks(in: text).map { try $0.tagged() }
        if !found.isEmpty { marks[ptr] = found }
        let parts = try doc.spans(in: text).map { try $0.tagged() }
        if !parts.isEmpty { spans[ptr] = parts }
    }

    private mutating func map(_ obj: MapID, _ path: String, visible: Bool) throws -> JSON {
        var result: JSON = [:]
        for key in try doc.keys(in: obj) {
            let name = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
            let ptr = path + "/" + name
            guard result[key] == nil else { throw Invalid("Canonically equivalent map keys") }
            if visible {
                try recordConflicts(doc.candidates(key, in: obj), at: ptr)
            }
            result[key] = try pack(required(doc[key, in: obj], "Missing property \(key)"), ptr, visible: visible)
        }
        return result
    }

    private mutating func pack(_ value: Value, _ path: String, visible: Bool) throws -> JSON {
        switch value {
        case .scalar(let scalar): return try scalar.tagged()
        case .text(let id):
            if visible {
                objects[path] = try id.portableID()
                try recordRichText(id, at: path)
            }
            return ["text": try doc.string(of: id)]
        case .map(let id):
            if visible { objects[path] = try id.portableID() }
            return ["map": try map(id, path, visible: visible)]
        case .list(let id):
            if visible { objects[path] = try id.portableID() }
            var list: [JSON] = []
            for i in 0..<(try doc.count(of: id)) {
                let ptr = path + "/" + String(i)
                if visible { try recordConflicts(doc.candidates(at: i, in: id), at: ptr) }
                list.append(try pack(required(doc[i, in: id], "Missing element \(i)"), ptr, visible: visible))
            }
            return ["list": list]
        }
    }
}
