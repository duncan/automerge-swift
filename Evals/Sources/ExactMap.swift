/* Adapted from duncan/automerge-evals, adapters/swift/Sources/ExactMap.swift.

Copyright (c) 2026 automerge-evals contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

import Foundation

// Swift String equality folds canonically equivalent spellings. Only protocol
// fields (fixed names, hashes, etc.) can safely use a String-keyed dictionary.
struct ExactMap {
    fileprivate var entries: [Data: Any] = [:]

    subscript(key: String) -> Any? {
        get { entries[Data(key.utf8)] }
        set { entries[Data(key.utf8)] = newValue }
    }
}

// Emit map entries directly, never bridging their keys through NSDictionary.
// Sort by bytes so observations have deterministic JSON output.
// Foundation still handles all string escaping and primitive JSON values.
func jsonBytes(_ value: Any) throws -> Data {
    var bytes = Data()
    func append(_ value: Any) throws {
        switch value {
        case let map as ExactMap:
            bytes.append(0x7b) // {
            for (i, key) in map.entries.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }).enumerated() {
                if i > 0 { bytes.append(0x2c) }
                try append(String(decoding: key, as: UTF8.self))
                bytes.append(0x3a)
                try append(map.entries[key]!)
            }
            bytes.append(0x7d) // }
        case let fields as JSON:
            var map = ExactMap()
            for (key, item) in fields { map[key] = item }
            try append(map)
        case let items as [Any]:
            bytes.append(0x5b) // [
            for (i, item) in items.enumerated() {
                if i > 0 { bytes.append(0x2c) }
                try append(item)
            }
            bytes.append(0x5d) // ]
        default:
            bytes.append(try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]))
        }
    }
    try append(value)
    return bytes
}
