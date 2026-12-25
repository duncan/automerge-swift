import Automerge
import Foundation

extension Prop {
    var json: Any {
        switch self {
        case .key(let key): return key
        case .index(let i): return i
        }
    }
}

extension Value {
    // A new object starts empty. Later patches fill it.
    func patched() throws -> JSON {
        switch self {
        case .list: return ["list": [Any]()]
        case .map: return ["map": JSON()]
        case .text: return ["text": ""]
        case .scalar(let scalar): return try scalar.tagged()
        }
    }
}

extension Mark {
    func tagged() throws -> JSON {
        ["name": name, "start": range.lowerBound, "end": range.upperBound, "value": try value.tagged()]
    }
}

// Positions count Unicode scalars, the unit of every document that this adapter opens.
func packed(_ patches: [Patch]) throws -> JSON {
    var out: [[Any]] = []
    for patch in patches {
        let path = patch.path.map(\.prop.json)
        switch patch.action {
        case .set(let prop, let value): out.append(["put", path + [prop.json], try value.patched()])
        case .insert(let values, let index):
            out.append(["insert", path + [index], try values.map { try $0.patched() }])
        case .insertText(let value, let index, let marks):
            out.append(["splice", path, index, value, try marks.mapValues { try $0.tagged() }])
        case .increment(let prop, let delta): out.append(["inc", path + [prop.json], String(delta)])
        case .remove(let key): out.append(["del", path + [key]])
        case .removeRange(let gone): out.append(["del", path + [gone.lowerBound], gone.count])
        case .mark(let marks): out.append(["mark", path, try marks.map { try $0.tagged() }])
        case .conflict: break
        }
    }
    return ["unit": "scalar", "patches": out]
}
