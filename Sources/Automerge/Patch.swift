import struct AutomergeUniffi.Patch
import enum AutomergeUniffi.PatchAction
import struct AutomergeUniffi.PathElement
import enum AutomergeUniffi.Prop

/// One step from one version of a document to another.
///
/// Apply patches in order. Each one's positions count in the object as the patches before it left it.
public struct Patch: Hashable, Sendable {
    /// The object that changed.
    public let object: AnyObjectID
    /// Where the object is, from the root down. Empty for the root.
    public let path: [PathElement]
    public let action: Action

    public enum Action: Hashable, Sendable {
        /// A key or element has a new value.
        case set(Prop, Value)
        /// A key is gone.
        case remove(key: String)
        /// Elements arrived in a list, or block markers in text.
        case insert([Value], at: Int)
        /// Text arrived, with the marks on it.
        ///
        /// If two marks have names that are equal in Swift but not in Automerge, a ``mark(_:)`` patch with the others
        /// follows this one.
        case insertText(String, at: Int, marks: [String: ScalarValue])
        /// Elements of a list, or part of a text, are gone.
        case removeRange(Range<Int>)
        case increment(Prop, by: Int64)
        /// The value at a key or element now has others that conflict with it. If the value is new too, this follows the
        /// patch that sets or inserts it.
        case conflict(Prop)
        /// Marks changed. A null value means that the mark is gone from the range.
        case mark([Mark])
    }

    private init(object: AnyObjectID, path: [PathElement], action: Action) {
        (self.object, self.path, self.action) = (object, path, action)
    }

    static func patches(ffi: [AutomergeUniffi.Patch]) -> [Patch] {
        ffi.flatMap { ffi -> [Patch] in
            let patch = Patch(ffi: ffi)
            guard case let .spliceText(_, index, _, length, marks) = ffi.action, marks.count > 1 else { return [patch] }
            let range = Int(index) ..< Int(index + length)
            var names = Set<String>()
            let others = marks.filter { !names.insert($0.name).inserted }
                .map { Mark(range, name: $0.name, value: .fromFfi(value: $0.value)) }
            return others.isEmpty
                ? [patch] : [patch, Patch(object: patch.object, path: patch.path, action: .mark(others))]
        }
    }

    private init(ffi: AutomergeUniffi.Patch) {
        path = ffi.path.map(PathElement.init(ffi:))
        switch ffi.action {
        case let .put(obj, prop, value):
            object = AnyObjectID(bytes: obj)
            action = .set(Prop(ffi: prop), Value(ffi: value))
        case let .insert(obj, index, values):
            object = AnyObjectID(bytes: obj)
            action = .insert(values.map(Value.init(ffi:)), at: Int(index))
        case let .spliceText(obj, index, value, _, marks):
            object = AnyObjectID(bytes: obj)
            action = .insertText(value, at: Int(index), marks: Dictionary(
                marks.map { ($0.name, ScalarValue.fromFfi(value: $0.value)) }, uniquingKeysWith: { first, _ in first }
            ))
        case let .increment(obj, prop, value):
            object = AnyObjectID(bytes: obj)
            action = .increment(Prop(ffi: prop), by: value)
        case let .conflict(obj, prop):
            object = AnyObjectID(bytes: obj)
            action = .conflict(Prop(ffi: prop))
        case let .deleteMap(obj, key):
            object = AnyObjectID(bytes: obj)
            action = .remove(key: key)
        case let .deleteSeq(obj, index, length):
            object = AnyObjectID(bytes: obj)
            action = .removeRange(Int(index) ..< Int(index + length))
        case let .marks(obj, marks):
            object = AnyObjectID(bytes: obj)
            action = .mark(marks.map(Mark.init(ffi:)))
        }
    }
}

/// One step on the way from the root to an object.
public struct PathElement: Hashable, Sendable {
    /// The object that this step is in.
    public let object: AnyObjectID
    /// Where the next object is in it.
    public let prop: Prop

    init(ffi: AutomergeUniffi.PathElement) {
        object = AnyObjectID(bytes: ffi.obj)
        prop = Prop(ffi: ffi.prop)
    }
}

/// A key in a map, or a position in a list or text.
public enum Prop: Hashable, Sendable {
    case key(String)
    case index(Int)

    init(ffi: AutomergeUniffi.Prop) {
        switch ffi {
        case let .key(key): self = .key(key)
        case let .index(index): self = .index(Int(index))
        }
    }
}
