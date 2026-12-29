import Automerge
import Foundation

struct Observation {
    let doc: Snapshot
    private var objects = ExactMap()
    private var conflicts = ExactMap()
    private var marks = ExactMap()
    private var spans = ExactMap()

    init(_ doc: Snapshot) { self.doc = doc }

    mutating func inspect() throws -> JSON {
        let state = try map(.root, "", visible: true)
        var graph: [String: [String]] = [:]
        var actors: [String: String] = [:]
        var metadata: [String: JSON] = [:]
        for change in try doc.changes() {
            let time = change.timestamp?.timeIntervalSince1970 ?? 0
            var about: JSON = ["time": String(try required(Int64(exactly: time), "Inexact time"))]
            if let message = change.message { about["message"] = message }
            if let author = change.author { about["author"] = author.data.hex }
            metadata[change.hash.description] = about
            graph[change.hash.description] = change.deps.map(\.description).sorted()
            actors[change.hash.description] = change.actorID.description.lowercased()
        }
        return [
            "state": state, "objects": objects, "conflicts": conflicts,
            "marks": marks, "spans": spans, "graph": graph, "actors": actors,
            "metadata": metadata,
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

    private mutating func map(_ obj: MapID, _ path: String, visible: Bool) throws -> ExactMap {
        var result = ExactMap()
        for key in try doc.keys(in: obj) {
            let name = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
            let ptr = path + "/" + name
            guard result[key] == nil else { throw Invalid("Duplicate map key") }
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
                objects[path] = id.description
                try recordRichText(id, at: path)
            }
            return ["text": try doc.string(of: id)]
        case .map(let id):
            if visible { objects[path] = id.description }
            return ["map": try map(id, path, visible: visible)]
        case .list(let id):
            if visible { objects[path] = id.description }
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
