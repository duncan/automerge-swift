import class AutomergeUniffi.Doc
import protocol AutomergeUniffi.DocProtocol
import Foundation

/// An Automerge document that provides an interface to the document-structured data it contains.
///
/// Store your data in the document-based data structure that Automerge provides, similar to representing it with JSON.
/// Like JSON, you structure data with a combination of nested dictionaries and arrays, each of which store values or
/// other container objects.
/// For more detailed information about the types that Automerge stores, see <doc:ModelingData>.
///
/// Use methods on `Document` to save, load, fork, merge, and sync Automerge documents.
/// In addition to working with the low-level methods, this library provides ``AutomergeEncoder`` and
/// ``AutomergeDecoder``, which provide support for mapping your own `Codable` types into an Automerge document.
public final class Document: @unchecked Sendable {
    private var doc: WrappedDoc

    let lock = NSRecursiveLock()
    fileprivate func lock<T>(execute work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }
    
    #if canImport(Combine)
    private let objectDidChangeSubject: PassthroughSubject<(), Never> = .init()

    /// A publisher that emits after the document has changed.
    ///
    /// This publisher and `objectWillChange()` are always paired. Unlike that
    /// publisher, this one fires after the document update is complete, allowing you to
    /// read any changed values.
    ///
    /// An example that uses this publisher to observe granular patch changes:
    ///
    /// ```swift
    /// var observedHeads = doc.heads()
    /// doc.objectDidChange.sink {
    ///     let changes = doc.difference(since: observedHeads)
    ///     observedHeads = doc.heads()
    ///     if !changes.isEmpty {
    ///         processChanges(changes)
    ///     }
    /// }.store(in: &cancellables)
    /// ```
    ///
    /// Reading ``heads()`` or a difference commits any open edits. So while an observer like this one is attached,
    /// every edit is committed as you make it, and ``rollback()`` can't undo it.
    public lazy var objectDidChange: AnyPublisher<(), Never> = {
        objectDidChangeSubject.eraseToAnyPublisher()
    }()
    #endif

    var reportingLogLevel: LogVerbosity

    /// The actor ID of this document.
    ///
    /// Usually, let the document choose its actor. An actor belongs to the author of its first change, or to no
    /// author. Assigning one whose changes don't match this document's ``author`` leaves the actor as it is.
    /// To find out when that happens, use ``setActor(_:)``.
    public var actor: ActorId {
        get {
            lock {
                ActorId(ffi: self.doc.wrapErrors { $0.actorId() })
            }
        }
        set {
            try? setActor(newValue)
        }
    }

    /// Sets the actor ID of this document, or throws if the actor belongs to a different author.
    ///
    /// - Parameter actor: The actor to make changes as from now on. If it has already made changes in this
    /// document, they must have the same author as ``author``, or none if that is `nil`.
    public func setActor(_ actor: ActorId) throws {
        try lock {
            try self.doc.wrapErrors { try $0.setActor(actor: [UInt8](actor.data)) }
        }
    }

    /// The author this document attributes its changes to, if any.
    ///
    /// Provide an author when you create or load a document, or change it with ``setAuthor(_:)``. The
    /// author isn't saved with the document, so a document you load has none until you provide one.
    ///
    /// This is the author you asked for. To see the author that changes actually recorded, use
    /// ``author(of:)`` or ``author(for:)``.
    public var author: AuthorId? {
        lock {
            self.doc.wrapErrors { $0.author() }.map(AuthorId.init(ffi:))
        }
    }

    /// Sets the author this document attributes its changes to.
    ///
    /// ```swift
    /// let doc = try Document(savedData)
    /// doc.setAuthor(AuthorId(uuid: currentUser.id))
    /// ```
    ///
    /// Changing the author does more than store a value:
    ///
    /// - It saves any changes made so far under the previous author.
    /// - It gives the document a new, random ``actor``, because an actor has one author for all its changes.
    ///
    /// Setting the author the document already has does nothing. Pass `nil` to stop attributing changes.
    ///
    /// > Important: Set the author first, and let the document choose its ``actor``. An actor that has made
    /// changes under one author can't make them under another.
    ///
    /// For more, see <doc:ChangesAndHistory#Authors-and-actors>.
    ///
    /// - Parameter author: The author of the changes the document makes from now on, or `nil` for none.
    public func setAuthor(_ author: AuthorId?) {
        lock {
            self.doc.wrapErrors { $0.setAuthor(author: author.map { [UInt8]($0.data) }) }
        }
    }

    /// The authors of the changes in the document, including changes from other peers, sorted by their bytes.
    ///
    /// An author appears once the document has saved or synced a change it made. A change that is still
    /// in progress isn't included.
    public var authors: [AuthorId] {
        lock {
            self.doc.wrapErrors { $0.authors() }.map(AuthorId.init(ffi:))
        }
    }

    /// Returns the author of the change you provide.
    ///
    /// Use this rather than ``Change/recordedAuthor``, which is set only on the first change each actor makes.
    ///
    /// - Parameter change: A change from this document.
    /// - Returns: The author of the change, or `nil` if it has none.
    public func author(of change: Change) -> AuthorId? {
        author(for: change.actorId)
    }

    /// Returns the author of the changes made by the actor you provide.
    ///
    /// - Parameter actor: The actor to look up.
    /// - Returns: The author of the actor's changes, or `nil` if they have none, or if the document hasn't
    /// yet saved or synced a change by the actor.
    public func author(for actor: ActorId) -> AuthorId? {
        lock {
            self.doc.wrapErrors { $0.authorForActor(actor: [UInt8](actor.data)) }.map(AuthorId.init(ffi:))
        }
    }

    /// Returns the actors that made changes for the author you provide.
    ///
    /// An author has one actor for each copy of the document they changed, such as one for each device.
    ///
    /// - Parameter author: The author to look up.
    /// - Returns: The author's actors, or an empty array if no saved or synced change in the document is
    /// theirs.
    public func actors(for author: AuthorId) -> [ActorId] {
        lock {
            self.doc.wrapErrors { $0.actorsForAuthor(author: [UInt8](author.data)) }.map(ActorId.init(ffi:))
        }
    }

    /// Retrieve the current text encoding used by the document.
    public var textEncoding: TextEncoding {
        lock {
            self.doc.wrapErrors { $0.textEncoding().textEncoding }
        }
    }

    /// Creates an new, empty Automerge document.
    /// - Parameters:
    ///   - textEncoding: The encoding type for text within the document. Defaults to ``TextEncoding/unicodeScalar``.
    ///   - author: The author to attribute this document's changes to. See ``setAuthor(_:)``.
    ///   - logLevel: The level at which to generate logs into unified logging from actions within this document.
    public init(
        textEncoding: TextEncoding = .unicodeScalar,
        author: AuthorId? = nil,
        logLevel: LogVerbosity = .errorOnly
    ) {
        doc = WrappedDoc(Doc.newWithTextEncoding(
            textEncoding: textEncoding.ffi_textEncoding,
            author: author.map { [UInt8]($0.data) }
        ))
        self.reportingLogLevel = logLevel
    }

    /// Creates a new document from the data that you provide.
    ///
    /// Generate the data for a document by calling ``save()``,
    /// The raw data format of an Automerge document is a series of changes, as such, you can concatenate multiple calls
    /// of
    /// ``encodeChangesSince(heads:)``, ``encodeNewChanges()``, or
    /// any sequence of bytes containing valid encodings of automerge changes.
    ///
    /// The document uses the default text encoding, ``TextEncoding/unicodeScalar``, because the data doesn't record
    /// the encoding a document was created with. To load a document with another encoding, use
    /// ``init(_:textEncoding:author:logLevel:)``.
    /// - Parameters:
    ///   - bytes: A data buffer of encoded automerge changes.
    ///   - author: The author to attribute this document's changes to. It isn't stored in the data, so provide
    ///   it each time you load the document. See ``setAuthor(_:)``.
    ///   - logLevel: The level at which to generate logs into unified logging from actions within this document.
    public convenience init(_ bytes: Data, author: AuthorId? = nil, logLevel: LogVerbosity = .errorOnly) throws {
        try self.init(bytes, textEncoding: .unicodeScalar, author: author, logLevel: logLevel)
    }

    /// Creates a new document from the data that you provide, using the text encoding you choose.
    ///
    /// The text encoding determines the units of every text position and length, such as the indices you pass to
    /// ``spliceText(obj:start:delete:value:)`` and the bounds of each ``Mark``. It isn't stored in the document's
    /// data, so load a document with the encoding it was created with to keep those positions the same. For example,
    /// a document created with ``TextEncoding/utf16``, to match `NSString` and `NSRange`, keeps UTF-16 positions only
    /// if you load it with ``TextEncoding/utf16``.
    /// - Parameters:
    ///   - bytes: A data buffer of encoded automerge changes.
    ///   - textEncoding: The encoding type for text within the document.
    ///   - author: The author to attribute this document's changes to. It isn't stored in the data, so provide
    ///   it each time you load the document. See ``setAuthor(_:)``.
    ///   - logLevel: The level at which to generate logs into unified logging from actions within this document.
    public convenience init(
        _ bytes: Data,
        textEncoding: TextEncoding,
        author: AuthorId? = nil,
        logLevel: LogVerbosity = .errorOnly
    ) throws {
        try self.init(
            bytes,
            textEncoding: textEncoding,
            author: author,
            allowMissingChanges: false,
            logLevel: logLevel
        )
    }

    /// Creates a new document from data that can be incomplete.
    ///
    /// Saved data can be a whole document followed by newer changes, such as the results of ``encodeNewChanges()`` that
    /// you appended to a file. If the end of that file is damaged, the other initializers throw an error. This one
    /// keeps the first part, which is the whole document, and leaves out all the changes after it.
    ///
    /// It also loads changes whose dependencies are missing. The document holds those without applying them until the
    /// missing changes arrive. Use ``missingDependencies(heads:)`` to find out which ones to ask for.
    ///
    /// This still throws an error if the first part is damaged. In that case, use
    /// ``init(rescuing:textEncoding:logLevel:)``.
    /// - Parameters:
    ///   - bytes: A data buffer of encoded automerge changes.
    ///   - textEncoding: The encoding type for text within the document.
    ///   - author: The author to attribute this document's changes to. It isn't stored in the data, so provide
    ///   it each time you load the document. See ``setAuthor(_:)``.
    ///   - allowMissingChanges: Whether to load what it can from incomplete data, or throw an error.
    ///   - logLevel: The level at which to generate logs into unified logging from actions within this document.
    public init(
        _ bytes: Data,
        textEncoding: TextEncoding = .unicodeScalar,
        author: AuthorId? = nil,
        allowMissingChanges: Bool,
        logLevel: LogVerbosity = .errorOnly
    ) throws {
        doc = try WrappedDoc {
            try Doc.loadWithTextEncoding(
                bytes: Array(bytes),
                textEncoding: textEncoding.ffi_textEncoding,
                author: author.map { [UInt8]($0.data) },
                allowMissingChanges: allowMissingChanges
            )
        }
        self.reportingLogLevel = logLevel
    }

    /// Recovers the current contents of a document that ``init(_:author:logLevel:)`` can't load.
    ///
    /// Use this only after loading a document fails. It recovers what it can from data that
    /// automerge rejects when loading, such as a document containing a mark that older versions of
    /// automerge wrote incorrectly, and throws if the data can't be read at all.
    ///
    /// The result is a new document, not the original one repaired. It has a new actor and a single
    /// change holding the recovered contents, so:
    ///
    /// - The original history is lost, including the ability to read the document at earlier heads.
    /// - Text keeps its characters but loses its marks.
    /// - Where a key or list element had conflicting values, only the winning value is kept.
    /// - It can't sync or merge with other copies of the original document, because its changes share
    ///   no history with theirs. Merging them duplicates content rather than combining it.
    ///
    /// Treat the rescued document as a new document: save it in place of the original, and share it with
    /// peers as a new document rather than syncing it with their copies of the original.
    ///
    /// The text encoding isn't stored in the document's data, so rescue a document with the encoding it was
    /// created with to keep its text positions in the same units.
    ///
    /// - Parameters:
    ///   - data: The saved document that failed to load.
    ///   - textEncoding: The encoding type for text within the rescued document.
    ///   - logLevel: The level at which to generate logs into unified logging from actions within this document.
    public init(
        rescuing data: Data,
        textEncoding: TextEncoding = .unicodeScalar,
        logLevel: LogVerbosity = .errorOnly
    ) throws {
        doc = try WrappedDoc {
            try Doc.rescue(bytes: Array(data), textEncoding: textEncoding.ffi_textEncoding)
        }
        self.reportingLogLevel = logLevel
        commitWith(message: "Rescued from a document that failed to load")
    }

    private init(doc: Doc, logLevel: LogVerbosity = .errorOnly) {
        self.doc = WrappedDoc(doc)
        self.reportingLogLevel = logLevel
    }

    /// Set or update a value within a dictionary object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object to update.
    ///   - key: The key of the property to update.
    ///   - value: The value to set for the key you provide.
    ///
    /// If the object you update is a ``ScalarValue/Counter(_:)``, calling this function uniformly sets the value
    /// and ignores any previous increments or decrements of the value. If you intent to update the counter by a fixed
    /// amount,
    /// use the method ``increment(obj:key:by:)`` instead.
    public func put(obj: ObjId, key: String, value: ScalarValue) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.putInMap(obj: obj.bytes, key: key, value: value.toFfi())
            }
        }
    }

    /// Set or update a value within an array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object to update.
    ///   - index: The index value of the array to update.
    ///   - value: The value to set for the index you provide.
    ///
    /// If the index position doesn't yet exist within the array, this method will throw an error.
    /// To add an object that extends the array, use the method ``insert(obj:index:value:)``
    ///
    /// If the object you update is a ``ScalarValue/Counter(_:)``, calling this function uniformly sets the value
    /// and ignores any previous increments or decrements of the value. If you intent to update the counter by a fixed
    /// amount,
    /// use the method ``increment(obj:key:by:)`` instead.
    public func put(obj: ObjId, index: UInt64, value: ScalarValue) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.putInList(obj: obj.bytes, index: index, value: value.toFfi())
            }
        }
    }

    /// Set or update an object within a dictionary object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object to update.
    ///   - key: The key of the property to update.
    ///   - ty: The type of object to add to the dictionary.
    /// - Returns: The object Id that references the object added.
    public func putObject(obj: ObjId, key: String, ty: ObjType) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.putObjectInMap(obj: obj.bytes, key: key, objType: ty.toFfi()))
            }
        }
    }

    /// Set or update an object within an array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object to update.
    ///   - index: The index value of the array to update.
    ///   - ty: The type of object to add to the array.
    /// - Returns: The object Id that references the object added.
    ///
    /// If the index position doesn't yet exist within the array, this method will throw an error.
    /// To add an object that extends the array, use the method ``insertObject(obj:index:ty:)``.
    public func putObject(obj: ObjId, index: UInt64, ty: ObjType) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.putObjectInList(obj: obj.bytes, index: index, objType: ty.toFfi()))
            }
        }
    }

    /// Insert a value, at the index you provide, into the array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object to update.
    ///   - index: The index value of the array to update.
    ///   - value: The value to insert for the index you provide.
    public func insert(obj: ObjId, index: UInt64, value: ScalarValue) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.insertInList(obj: obj.bytes, index: index, value: value.toFfi())
            }
        }
    }

    /// Insert an object, at the index you provide, into the array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object to update.
    ///   - index: The index value of the array to update.
    ///   - ty: The type of object to add to the array.
    /// - Returns: The object Id that references the object added.
    ///
    /// This method extends the array by inserting a new object.
    /// If you want to change an existing index, use the ``putObject(obj:index:ty:)`` to put in an object or
    /// ``put(obj:index:value:)`` to put in a value.
    public func insertObject(obj: ObjId, index: UInt64, ty: ObjType) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.insertObjectInList(obj: obj.bytes, index: index, objType: ty.toFfi()))
            }
        }
    }

    /// Deletes the key you provide, and its associated value or object, from the dictionary object you specify.
    /// - Parameters:
    ///   - obj: The identifier of the dictionary to update.
    ///   - key: The key to delete.
    public func delete(obj: ObjId, key: String) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.deleteInMap(obj: obj.bytes, key: key)
            }
        }
    }

    /// Deletes the object or value at the index you provide from the array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array to update.
    ///   - index: The index position to remove.
    ///
    /// This method shrinks the length of the array object.
    public func delete(obj: ObjId, index: UInt64) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.deleteInList(obj: obj.bytes, index: index)
            }
        }
    }

    /// Increment or decrement the counter referenced by the key you provide in the dictionary object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object that holds the counter.
    ///   - key: The key in the dictionary object that references the counter.
    ///   - by: The amount to increment, or decrement, the counter.
    public func increment(obj: ObjId, key: String, by: Int64) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.incrementInMap(obj: obj.bytes, key: key, by: by)
            }
        }
    }

    /// Increment or decrement a counter refrerenced at the index you provide in the array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object that holds the counter.
    ///   - index: The index position in the array object that references the counter.
    ///   - by: The amount to increment, or decrement, the counter.
    public func increment(obj: ObjId, index: UInt64, by: Int64) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.incrementInList(obj: obj.bytes, index: index, by: by)
            }
        }
    }

    /// Get the value of the key you provide from the dictionary object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    /// - Returns: The value of the key, or `nil` if the key doesn't exist in the dictionary.
    ///
    /// Inspect the ``Value`` returned to determine if the value represents an object or a scalar value.
    ///
    /// > Tip: Note that if there are multiple conflicting values this method
    /// will return one of them  arbitrarily (but deterministically). If you
    /// need all the conflicting values see ``getAll(obj:key:)``
    public func get(obj: ObjId, key: String) throws -> Value? {
        try lock {
            let val = try self.doc.wrapErrors { try $0.getInMap(obj: obj.bytes, key: key) }
            return val.map(Value.fromFfi)
        }
    }

    /// Get the value at the index position you provide from the array or text object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    /// - Returns: The value at the index, or `nil` if the index is beyond the end of the array or text.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and the value is the character at that
    /// index as a ``ScalarValue/String(_:)``, or a block marker as a ``Value/Object(_:_:)`` map. An index inside a
    /// character returns that character.
    ///
    /// > Tip: Note that if there are multiple conflicting values this method
    /// will return one of them  arbitrarily (but deterministically). If you
    /// need all the conflicting values see ``getAll(obj:index:)``
    public func get(obj: ObjId, index: UInt64) throws -> Value? {
        try lock {
            let val = try self.doc.wrapErrors { try $0.getInList(obj: obj.bytes, index: index) }
            return val.map(Value.fromFfi)
        }
    }

    /// Get the set of possibly conflicting values at the key you provide for the dictionary object that you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    /// - Returns: A set of value objects.
    public func getAll(obj: ObjId, key: String) throws -> Set<Value> {
        try lock {
            let vals = try self.doc.wrapErrors { try $0.getAllInMap(obj: obj.bytes, key: key) }
            return Set(vals.map { Value.fromFfi(value: $0) })
        }
    }

    /// Get the set of possibly conflicting values at the index you provide for the array or text object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    /// - Returns: A set of the values at that index, or an empty set if the index is beyond the end of the array or
    /// text.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and the value is the character at that
    /// index as a ``ScalarValue/String(_:)``, or a block marker as a ``Value/Object(_:_:)`` map. An index inside a
    /// character returns that character.
    public func getAll(obj: ObjId, index: UInt64) throws -> Set<Value> {
        try lock {
            let vals = try self.doc.wrapErrors { try $0.getAllInList(obj: obj.bytes, index: index) }
            return Set(vals.map { Value.fromFfi(value: $0) })
        }
    }

    /// Reads every value at the key you provide, with the operation that wrote each one.
    ///
    /// Unlike ``getAll(obj:key:)``, this keeps equal values from different collaborators apart.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    /// - Returns: The values, with the one that ``get(obj:key:)`` returns last. There's more
    ///   than one if they conflict, and none if the key has no value.
    public func candidates(obj: ObjId, key: String) throws -> [Candidate] {
        try lock {
            try self.doc.wrapErrors {
                try $0.candidatesInMap(obj: obj.bytes, key: key, heads: nil)
                    .map(Candidate.init(ffi:))
            }
        }
    }

    /// Reads every value at the key you provide, with the operation that wrote each one.
    ///
    /// The values are as they were at the point in time you provide.
    ///
    /// Unlike ``getAllAt(obj:key:heads:)``, this keeps equal values from different collaborators apart.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The values, with the one that ``getAt(obj:key:heads:)`` returns last. There's more
    ///   than one if they conflict, and none if the key has no value.
    public func candidates(obj: ObjId, key: String, heads: Set<ChangeHash>) throws -> [Candidate] {
        try lock {
            try self.doc.wrapErrors {
                try $0.candidatesInMap(obj: obj.bytes, key: key, heads: heads.map(\.bytes))
                    .map(Candidate.init(ffi:))
            }
        }
    }

    /// Reads every value at the index you provide, with the operation that wrote each one.
    ///
    /// Unlike ``getAll(obj:index:)``, this keeps equal values from different collaborators apart.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and an index inside a character reads that
    /// character.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    /// - Returns: The values, with the one that ``get(obj:index:)`` returns last. There's more
    ///   than one if they conflict, and none if the index is past the end.
    public func candidates(obj: ObjId, index: UInt64) throws -> [Candidate] {
        try lock {
            try self.doc.wrapErrors {
                try $0.candidatesInList(obj: obj.bytes, index: index, heads: nil)
                    .map(Candidate.init(ffi:))
            }
        }
    }

    /// Reads every value at the index you provide, with the operation that wrote each one.
    ///
    /// The values are as they were at the point in time you provide.
    ///
    /// Unlike ``getAllAt(obj:index:heads:)``, this keeps equal values from different collaborators apart.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and an index inside a character reads that
    /// character.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The values, with the one that ``getAt(obj:index:heads:)`` returns last. There's more
    ///   than one if they conflict, and none if the index is past the end.
    public func candidates(obj: ObjId, index: UInt64, heads: Set<ChangeHash>) throws -> [Candidate] {
        try lock {
            try self.doc.wrapErrors {
                try $0.candidatesInList(obj: obj.bytes, index: index, heads: heads.map(\.bytes))
                    .map(Candidate.init(ffi:))
            }
        }
    }

    /// Get the historical value of the key you provide, in the dictionary object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The value of the key at the point in time you provide, or `nil` if the key doesn't exist in the
    /// dictionary.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    ///
    /// > Tip: Note that if there are multiple conflicting values this method
    /// will return one of them  arbitrarily (but deterministically). If you
    /// need all the conflicting values see ``getAllAt(obj:key:heads:)``
    public func getAt(obj: ObjId, key: String, heads: Set<ChangeHash>) throws
        -> Value?
    {
        try lock {
            let val = try self.doc.wrapErrors {
                try $0.getAtInMap(obj: obj.bytes, key: key, heads: heads.map(\.bytes))
            }
            return val.map(Value.fromFfi)
        }
    }

    /// Get the historical value at of the index you provide in the array or text object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The value of the index at the point in time you provide, or `nil` if the value doesn't exist.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and the value is the character at that
    /// index as a ``ScalarValue/String(_:)``, or a block marker as a ``Value/Object(_:_:)`` map. An index inside a
    /// character returns that character.
    ///
    /// > Tip: Note that if there are multiple conflicting values this method
    /// will return one of them  arbitrarily (but deterministically). If you
    /// need all the conflicting values see ``getAllAt(obj:index:heads:)``
    public func getAt(obj: ObjId, index: UInt64, heads: Set<ChangeHash>) throws
        -> Value?
    {
        try lock {
            let val = try self.doc.wrapErrors {
                try $0.getAtInList(obj: obj.bytes, index: index, heads: heads.map(\.bytes))
            }
            return val.map(Value.fromFfi)
        }
    }

    /// Get the the historical set of possibly conflicting values of the key you provide, in the dictionary object and
    /// point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - key: The key within the dictionary.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The set of value for the key at the point in time you provide, or `nil` if the key doesn't exist in
    /// the dictionary.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    public func getAllAt(obj: ObjId, key: String, heads: Set<ChangeHash>) throws
        -> Set<Value>
    {
        try lock {
            let vals = try self.doc.wrapErrors {
                try $0.getAllAtInMap(obj: obj.bytes, key: key, heads: heads.map(\.bytes))
            }
            return Set(vals.map { Value.fromFfi(value: $0) })
        }
    }

    /// Get the historical value at of the index you provide, in the array or text object and point of time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array or text object.
    ///   - index: The index position within the array or text.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The set of possibly conflicting values of the index at the point in time you provide.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    ///
    /// In a text object, the index counts in the document's ``TextEncoding``, and the value is the character at that
    /// index as a ``ScalarValue/String(_:)``, or a block marker as a ``Value/Object(_:_:)`` map. An index inside a
    /// character returns that character.
    public func getAllAt(obj: ObjId, index: UInt64, heads: Set<ChangeHash>)
        throws -> Set<Value>
    {
        try lock {
            let vals = try self.doc.wrapErrors {
                try $0.getAllAtInList(obj: obj.bytes, index: index, heads: heads.map(\.bytes))
            }
            return Set(vals.map { Value.fromFfi(value: $0) })
        }
    }

    /// Get a list of all the current keys available for the dictionary object you specify.
    ///
    /// - Parameter obj: The identifier of the dictionary object.
    /// - Returns: The keys for that dictionary.
    public func keys(obj: ObjId) -> [String] {
        lock {
            self.doc.wrapErrors { $0.mapKeys(obj: obj.bytes) }
        }
    }

    /// Get a historical list of the keys available for the dictionary object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the dictionary object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The set of keys for the dictionary at the point in time you specify.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    public func keysAt(obj: ObjId, heads: Set<ChangeHash>) -> [String] {
        lock {
            self.doc.wrapErrors { $0.mapKeysAt(obj: obj.bytes, heads: heads.map(\.bytes)) }
        }
    }

    /// Get a list of all the current values for the array or dictionary object you specify.
    ///
    /// - Parameter obj: The identifier of an array or dictionary object.
    /// - Returns: For an array object, the list of all current values.
    /// For a dictionary object, the list of the values for all the keys.
    public func values(obj: ObjId) throws -> [Value] {
        try lock {
            let vals = try self.doc.wrapErrors { try $0.values(obj: obj.bytes) }
            return vals.map { Value.fromFfi(value: $0) }
        }
    }

    /// Get a historical list of the values for the array or dictionary object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of an array or dictionary object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: For an array object, the list of all current values.
    /// For a dictionary object, the list of the values for all the keys.
    ///
    /// Use the method ``heads()`` to capture a specific point in time in order to use this method.
    public func valuesAt(obj: ObjId, heads: Set<ChangeHash>) throws -> [Value] {
        try lock {
            let vals = try self.doc.wrapErrors {
                try $0.valuesAt(obj: obj.bytes, heads: heads.map(\.bytes))
            }
            return vals.map { Value.fromFfi(value: $0) }
        }
    }

    /// Get a list of the current key and values from the dictionary object you specify.
    ///
    /// - Parameter obj: The identifier of the dictionary object.
    /// - Returns: An array of `(String, Value)` that represents the key and value combinations of the dictionary
    /// object.
    public func mapEntries(obj: ObjId) throws -> [(String, Value)] {
        try lock {
            let entries = try self.doc.wrapErrors { try $0.mapEntries(obj: obj.bytes) }
            return entries.map { ($0.key, Value.fromFfi(value: $0.value)) }
        }
    }

    /// Get a historical list of the keys and values from the dictionary object and point in time you specify.
    ///
    /// - Parameter obj: The identifier of the dictionary object.
    /// - Parameter heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: An array of `(String, Value)` that represents the key and value combinations of the dictionary
    /// object.
    public func mapEntriesAt(obj: ObjId, heads: Set<ChangeHash>) throws -> [(
        String, Value
    )] {
        try lock {
            let entries = try self.doc.wrapErrors {
                try $0.mapEntriesAt(obj: obj.bytes, heads: heads.map(\.bytes))
            }
            return entries.map { ($0.key, Value.fromFfi(value: $0.value)) }
        }
    }

    /// Returns the current length of the array, dictionary, or text object you specify.
    ///
    /// - Parameter obj: The identifier of an array, dictionary, or text object.
    public func length(obj: ObjId) -> UInt64 {
        lock {
            self.doc.wrapErrors { $0.length(obj: obj.bytes) }
        }
    }

    /// Returns the historical length of the array, dictionary, or text object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of an array, dictionary, or text object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    public func lengthAt(obj: ObjId, heads: Set<ChangeHash>) -> UInt64 {
        lock {
            self.doc.wrapErrors { $0.lengthAt(obj: obj.bytes, heads: heads.map(\.bytes)) }
        }
    }

    /// Returns the object type for the object Id that you provide.
    ///
    /// This throws an error if the object isn't in the document.
    ///
    /// - Parameter obj: The identifier of an array, dictionary, or text object.
    public func objectType(obj: ObjId) throws -> ObjType {
        try lock {
            try self.doc.wrapErrors {
                try ObjType.fromFfi(ty: $0.objectType(obj: obj.bytes))
            }
        }
    }

    /// Returns the size of the document's history.
    public func statistics() -> DocumentStatistics {
        lock {
            DocumentStatistics(self.doc.wrapErrors { $0.stats() })
        }
    }

    /// Get the current value of the text object you specify.
    ///
    /// - Parameter obj: The identifier of a text object.
    /// - Returns: The current string value that the text object contains.
    public func text(obj: ObjId) throws -> String {
        try lock {
            try self.doc.wrapErrors { try $0.text(obj: obj.bytes) }
        }
    }

    /// Get the historical value of the text object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of a text object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The string value that the text object contains at the point in time you specify.
    public func textAt(obj: ObjId, heads: Set<ChangeHash>) throws -> String {
        try lock {
            try self.doc.wrapErrors { try $0.textAt(obj: obj.bytes, heads: heads.map(\.bytes)) }
        }
    }

    /// Establish a cursor at the position you specify in the list or text object you provide.
    ///
    /// Traditional index-based positions become outdated when you or collaborators modify the document.
    /// This method provides a stable reference to a character that stays correctly anchored regardless of changes.
    ///
    /// `Cursor` provides a reliable way to track the position of a character's location over time regardless of document changes.
    /// The cursor remains anchored to the following character, and if placed at the end of the document,
    /// the location it represents stays persistently at the end of the text or array.
    ///
    /// The following snippet provides examples of cursor locations and the character it tracks:
    /// ```swift
    /// "ABC"   // scenario
    /// "A|BC"  // set cursor at `1`, cursor is attached to `B`
    /// "AZ|BC" // insert `Z` at `1`
    /// ```
    ///
    /// To retrieve the absolute index-based positions for a cursor, use:
    /// - ``position(obj:cursor:)``
    /// - ``position(obj:cursor:heads:)``
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - position: The index position in the list, or index for a text object based on ``TextEncoding``.
    ///     When you use a position equal to or greater than the current length of the object,
    ///     the cursor tracks the end of the document, regardless of changes.
    /// - Returns: A cursor that references the position you specified.
    ///
    /// ### See Also
    /// ``cursor(obj:position:heads:)``
    ///
    public func cursor(obj: ObjId, position: UInt64) throws -> Cursor {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try Cursor(bytes: self.doc.wrapErrors {
                try $0.cursor(obj: obj.bytes, position: position, moveCursor: .after)
            })
        }
    }

    /// Establish a cursor at the position you specify, choosing where it goes if its element is deleted.
    ///
    /// A cursor from ``cursor(obj:position:)`` moves to the next element when the one it refers to is
    /// deleted. Use this method to choose the previous element instead, for example for the end of a
    /// selection. See ``MoveCursor``.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - position: The index position in the list, or index for a text object based on ``TextEncoding``.
    ///     When you use a position equal to or greater than the current length of the object,
    ///     the cursor tracks the end of the document, regardless of changes.
    ///   - move: Where the cursor goes when the element it refers to is deleted.
    /// - Returns: A cursor that references the position you specified.
    public func cursor(obj: ObjId, position: UInt64, move: MoveCursor) throws -> Cursor {
        try lock {
            try Cursor(bytes: self.doc.wrapErrors {
                try $0.cursor(obj: obj.bytes, position: position, moveCursor: move.toFfi())
            })
        }
    }

    /// Establish a cursor at the position and point of time you specify, choosing where it goes if its
    /// element is deleted.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - position: The index position in the list, or index for a text object based on ``TextEncoding``.
    ///     When you use a position equal to or greater than the length of the object at that point in time,
    ///     the cursor tracks the end of the document, regardless of changes.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    ///   - move: Where the cursor goes when the element it refers to is deleted. See ``MoveCursor``.
    /// - Returns: A cursor that references the position and point in time you specified.
    public func cursor(obj: ObjId, position: UInt64, heads: Set<ChangeHash>, move: MoveCursor) throws -> Cursor {
        try lock {
            try Cursor(bytes: self.doc.wrapErrors {
                try $0.cursorAt(
                    obj: obj.bytes,
                    position: position,
                    heads: heads.map(\.bytes),
                    moveCursor: move.toFfi()
                )
            })
        }
    }

    /// Establish a cursor at the position and point of time you specify in the list or text object you provide.
    ///
    /// Traditional index-based positions become outdated when you or collaborators modify the document.
    /// This method provides a stable reference to a character that stays correctly anchored regardless of changes.
    ///
    /// `Cursor` provides a reliable way to track the position of a character's location over time regardless of document changes.
    /// The cursor remains anchored to the following character, and if placed at the end of the document,
    /// the location it represents stays persistently at the end of the text or array.
    ///
    /// The following snippet provides examples of cursor locations and the character it tracks:
    /// ```swift
    /// "ABC"   // scenario
    /// "A|BC"  // set cursor at `1`, cursor is attached to `B`
    /// "AZ|BC" // insert `Z` at `1`
    /// ```
    ///
    /// To retrieve the original absolute index-based positions, use:
    /// - ``position(obj:cursor:)``
    /// - ``position(obj:cursor:heads:)``
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - position: The index position in the list, or index for a text object based on ``TextEncoding``.
    ///     When you use a position equal to or greater than the current length of the object,
    ///     the cursor tracks the end of the document, regardless of changes.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: A cursor that references the position and point in time you specified.
    ///
    /// ### See Also
    /// ``cursor(obj:position:)``
    ///
    public func cursor(obj: ObjId, position: UInt64, heads: Set<ChangeHash>) throws -> Cursor {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try Cursor(bytes: self.doc.wrapErrors { try $0.cursorAt(
                obj: obj.bytes,
                position: position,
                heads: heads.map(\.bytes),
                moveCursor: .after
            ) })
        }
    }

    /// Retrieves the absolute index-based position for the list or text object you provide.
    ///
    /// Use this method to convert a cursor into an absolute index-based position.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - cursor: The cursor created for this list or text object
    /// - Returns: The index position of a list, or index for a text object based on ``TextEncoding``, of the cursor.
    ///
    /// ### See Also
    /// ``cursor(obj:position:)``
    /// ``cursor(obj:position:heads:)``
    ///
    public func position(obj: ObjId, cursor: Cursor) throws -> UInt64 {
        try lock {
            try self.doc.wrapErrors {
                try $0.cursorPosition(obj: obj.bytes, cursor: cursor.bytes)
            }
        }
    }

    /// Retrieves the absolute index-based position for the list or text object and point in time you provide.
    ///
    /// Use this method to convert a cursor into an absolute index-based position at a previous point in time.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the list or text object.
    ///   - cursor: The cursor created for this list or text object
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The index position of a list, or index for a text object based on ``TextEncoding``, of the cursor.
    ///
    /// ### See Also
    /// ``cursor(obj:position:)``
    /// ``cursor(obj:position:heads:)``
    ///
    public func position(obj: ObjId, cursor: Cursor, heads: Set<ChangeHash>) throws -> UInt64 {
        try lock {
            try self.doc.wrapErrors {
                try $0.cursorPositionAt(obj: obj.bytes, cursor: cursor.bytes, heads: heads.map(\.bytes))
            }
        }
    }

    /// Reads the identifiers of the elements in a range of the array or text object you provide.
    ///
    /// An element's identifier stays the same as others insert and delete around it. Use it to find the element again
    /// with ``position(obj:elementId:)``, for example to remove exactly the text you inserted, even after a
    /// collaborator typed inside it.
    ///
    /// In a text object, the range counts in the document's ``TextEncoding``. Each Unicode scalar is one element, as
    /// is each block marker, so a Swift `Character` that holds several scalars, such as a letter and its combining
    /// accent, is several elements. If the range starts or ends inside a scalar, such as between the two halves of a
    /// surrogate pair in UTF-16, the result includes that scalar.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the array or text object.
    ///   - range: The range of indexes in the array, or of positions in the text object based on ``TextEncoding``.
    ///     The part of the range past the end of the object is ignored.
    /// - Returns: The identifiers of the elements that overlap the range, in order.
    ///
    /// ### See Also
    /// ``elementIds(obj:range:heads:)``
    /// ``position(obj:elementId:)``
    ///
    public func elementIds(obj: ObjId, range: Range<UInt64>) throws -> [ElementId] {
        try lock {
            try self.doc.wrapErrors {
                try $0.elementIds(obj: obj.bytes, start: range.lowerBound, end: range.upperBound)
                    .map(ElementId.init(ffi:))
            }
        }
    }

    /// Reads the identifiers of the elements in a range of the array or text object you provide, as they were at the
    /// point in time you provide.
    ///
    /// In a text object, the range counts in the document's ``TextEncoding``. Each Unicode scalar is one element, as
    /// is each block marker, so a Swift `Character` that holds several scalars, such as a letter and its combining
    /// accent, is several elements. If the range starts or ends inside a scalar, such as between the two halves of a
    /// surrogate pair in UTF-16, the result includes that scalar.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the array or text object.
    ///   - range: The range of indexes in the array, or of positions in the text object based on ``TextEncoding``.
    ///     The part of the range past the end of the object is ignored.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The identifiers of the elements that overlapped the range at that point in time, in order.
    ///
    /// ### See Also
    /// ``elementIds(obj:range:)``
    /// ``position(obj:elementId:heads:)``
    ///
    public func elementIds(obj: ObjId, range: Range<UInt64>, heads: Set<ChangeHash>) throws -> [ElementId] {
        try lock {
            try self.doc.wrapErrors {
                try $0.elementIdsAt(
                    obj: obj.bytes,
                    start: range.lowerBound,
                    end: range.upperBound,
                    heads: heads.map(\.bytes)
                )
                .map(ElementId.init(ffi:))
            }
        }
    }

    /// Finds the current position of an element in the array or text object you provide.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the array or text object that holds the element.
    ///   - elementId: The identifier of the element, from ``elementIds(obj:range:)``.
    /// - Returns: The element's index in the array, or its start position in the text object based on
    ///   ``TextEncoding``, or `nil` if the object doesn't hold the element, because it was deleted or belongs to
    ///   another object.
    ///
    /// ### See Also
    /// ``position(obj:elementId:heads:)``
    /// ``elementIds(obj:range:)``
    ///
    public func position(obj: ObjId, elementId: ElementId) throws -> UInt64? {
        try lock {
            try self.doc.wrapErrors {
                try $0.elementPosition(obj: obj.bytes, id: elementId.toFfi())
            }
        }
    }

    /// Finds the position of an element in the array or text object you provide, as it was at the point in time you
    /// provide.
    ///
    /// - Parameters:
    ///   - obj: The object identifier of the array or text object that holds the element.
    ///   - elementId: The identifier of the element, from ``elementIds(obj:range:)``.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The element's index in the array, or its start position in the text object based on
    ///   ``TextEncoding``, at that point in time, or `nil` if the object didn't hold the element then, because it
    ///   was deleted, didn't exist yet, or belongs to another object.
    ///
    /// ### See Also
    /// ``position(obj:elementId:)``
    /// ``elementIds(obj:range:heads:)``
    ///
    public func position(obj: ObjId, elementId: ElementId, heads: Set<ChangeHash>) throws -> UInt64? {
        try lock {
            try self.doc.wrapErrors {
                try $0.elementPositionAt(obj: obj.bytes, id: elementId.toFfi(), heads: heads.map(\.bytes))
            }
        }
    }

    /// Splice an array of values into the array object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the array object to update.
    ///   - start: The index where the splice method begins inserting or deleting.
    ///   - delete: The number of elements to delete from the `start` index.
    ///   If negative, the function deletes elements preceding `start` index, rather than following it.
    ///   - values: An array of values to insert after the `start` index.
    public func splice(obj: ObjId, start: UInt64, delete: Int64, values: [ScalarValue]) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.splice(
                    obj: obj.bytes, start: start, delete: delete, values: values.map { try $0.toFfi() }
                )
            }
        }
    }

    /// Splice characters into the text object you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object to update.
    ///   - start: The distance from the start of the string where the function begins inserting or deleting.
    ///   - delete: Text length to delete from the `start` index. It depends on the picked ``TextEncoding`` in Document creation.
    ///   If negative, the function deletes characters preceding `start` index, rather than following it.
    ///   - value: The characters to insert after the `start` index.
    ///
    /// With `spliceText`, the `start` and `delete` parameters represent integer distances of the Swift strings. This distance will change
    /// based on the text encoding chosen during at Document creation.
    ///
    /// If you use or receive a Swift `String.Index` convert it to an index position usable by Automerge through `Foundation.String.View`
    /// APIs. Indices in Automerge are based on the ``TextEncoding`` chosen at document creation.
    ///
    /// An example of deriving the automerge start position from a Swift string's index:
    /// ```swift
    /// extension String {
    ///    /// Given: Automerge.Document(textEncoding: .unicodeScalars)
    ///    @inlinable func automergeIndexPosition(index: String.Index) -> UInt64? {
    ///        guard let unicodeScalarIndex = index.samePosition(in: self.unicodeScalars) else {
    ///            return nil
    ///        }
    ///        let intPositionInUnicodeScalar = self.unicodeScalars.distance(
    ///            from: self.unicodeScalars.startIndex,
    ///            to: unicodeScalarIndex)
    ///        return UInt64(intPositionInUnicodeScalar)
    ///    }
    /// }
    /// ```
    ///
    /// For the length of index updates in Automerge, use the count in picked text encoding converted to `Int64`.
    /// For example:
    /// ```swift
    /// Int64("🇬🇧".unicodeScalars.count)
    /// Int64("🇬🇧".utf8.count)
    /// Int64("🇬🇧".utf16.count)
    /// ```
    public func spliceText(obj: ObjId, start: UInt64, delete: Int64, value: String? = nil) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.spliceText(obj: obj.bytes, start: start, delete: delete, chars: value ?? "")
            }
        }
    }

    /// Updates the text object with the value you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object to update.
    ///   - value: The string value for the text
    ///
    /// You can use updateText as an alternative to spliceText for low-level text updates.
    /// This method creates a diff of the text, using Grapheme clusters, to apply updates to change the stored text to
    /// what you provide.
    public func updateText(obj: ObjId, value: String) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors { doc in
                try doc.updateText(obj: obj.bytes, chars: value)
            }
        }
    }

    /// Add or remove a mark to a given range of text
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object to which to add the mark.
    ///   - start: The distance from the start of the string where the function begins inserting or deleting.
    ///   - end: The distance from the start of the string where the function ends the mark.
    ///   - expand: How the mark should expand when text is inserted at the beginning or end of the range
    ///   - name: The name of the mark, for example "bold".
    ///   - value: The scalar value to associate with the mark.
    ///
    /// To remove an existing mark between two index positions, set the name to the same value
    /// as the existing mark and set the value to the scalar value ``ScalarValue/Null``.
    ///
    /// If you use or receive a Swift `String.Index` convert it to an index position usable by Automerge through `Foundation.String.View`
    /// APIs. Indices depends on picked ``TextEncoding`` during Automerge.Document creation.
    ///
    /// An example of deriving the automerge start position from a Swift string's index:
    /// ```swift
    /// extension String {
    ///    /// Given: Automerge.Document(textEncoding: .unicodeScalars)
    ///    @inlinable func automergeIndexPosition(index: String.Index) -> UInt64? {
    ///        guard let unicodeScalarIndex = index.samePosition(in: self.unicodeScalars) else {
    ///            return nil
    ///        }
    ///        let intPositionInUnicodeScalar = self.unicodeScalars.distance(
    ///            from: self.unicodeScalars.startIndex,
    ///            to: unicodeScalarIndex)
    ///        return UInt64(intPositionInUnicodeScalar)
    ///    }
    /// }
    /// ```
    ///
    /// For the length of index updates in Automerge, use the count in picked text encoding converted to `UInt64`.
    /// For example:
    /// ```swift
    /// UInt64("🇬🇧".unicodeScalars.count)
    /// UInt64("🇬🇧".utf8.count)
    /// UInt64("🇬🇧".utf16.count)
    /// ```
    public func mark(
        obj: ObjId,
        start: UInt64,
        end: UInt64,
        expand: ExpandMark,
        name: String,
        value: ScalarValue
    ) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.mark(
                    obj: obj.bytes,
                    start: start,
                    end: end,
                    expand: expand.toFfi(),
                    name: name,
                    value: value.toFfi()
                )
            }
        }
    }

    /// Removes a mark from a range of a text object.
    ///
    /// Use this to take formatting off text, such as removing bold from part of a bold range. It affects
    /// only the mark with the name you provide, and only within the range. Unmarking a range that doesn't
    /// have the mark does nothing.
    ///
    /// ```swift
    /// try doc.mark(obj: text, start: 0, end: 10, expand: .after, name: "bold", value: .Boolean(true))
    /// try doc.unmark(obj: text, start: 4, end: 10, expand: .none, name: "bold")
    /// // "bold" now applies to 0..<4
    /// ```
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - start: The index position where the range starts, in the units of the document's ``TextEncoding``.
    ///   - end: The index position where the range ends.
    ///   - expand: Whether characters added later at the edges of the range are also left without the mark.
    ///   - name: The name of the mark to remove.
    public func unmark(
        obj: ObjId,
        start: UInt64,
        end: UInt64,
        expand: ExpandMark,
        name: String
    ) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.unmark(obj: obj.bytes, start: start, end: end, expand: expand.toFfi(), name: name)
            }
        }
    }

    /// Returns the current list of marks for a text object.
    ///
    /// - Parameter obj: The identifier of the text object.
    /// - Returns: The current list of ``Mark`` for the text object.
    public func marks(obj: ObjId) throws -> [Mark] {
        try lock {
            try self.doc.wrapErrors {
                try $0.marks(obj: obj.bytes).map(Mark.fromFfi)
            }
        }
    }

    /// Get the historical list of marks for a text object and point in time you specify.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: A list of ``Mark`` for the text object at the point in time you specify.
    public func marksAt(obj: ObjId, heads: Set<ChangeHash>) throws -> [Mark] {
        try lock {
            try self.doc.wrapErrors {
                try $0.marksAt(obj: obj.bytes, heads: heads.map(\.bytes)).map(Mark.fromFfi)
            }
        }
    }

    /// Retrieves the list of marks within a text object at the specified position and point in time.
    ///
    /// This method allows you to get the marks present at a specific position in a text object.
    /// Marks can represent various formatting or annotations applied to the text.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object, represented by an ``ObjId``.
    ///   - position: The position within the text, represented by a ``Position`` enum which can be a ``Cursor`` or an
    /// `UInt64` as a fixed position.
    ///   - heads: A set of `ChangeHash` values that represents a point in time in the document's history.
    /// - Returns: An array of `Mark` objects for the text object at the specified position.
    ///
    /// # Example Usage
    /// ```
    /// let doc = Document()
    /// let textId = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
    ///
    /// let cursor = try doc.cursor(obj: textId, position: 0)
    /// let marks = try doc.marksAt(obj: textId, position: .cursor(cursor), heads: doc.heads())
    /// ```
    ///
    /// ## Recommendation
    ///
    /// Use this method to query the marks applied to a text object at a specific position.
    /// This can be useful for retrieving the list of ``Automerge/Mark`` related to a character without
    /// traversing the full document.
    ///
    /// ## When to Use Cursor vs. Index
    ///
    /// While you can specify the position either with a `Cursor` or an `Index`, there are important distinctions:
    ///
    /// - **Cursor**: Use a `Cursor` when you need to track a position that might change over time due to edits in the
    /// text object. A `Cursor` provides a way to maintain a reference to a logical position within the text even if the
    /// text content changes, making it more robust in collaborative or frequently edited documents.
    ///
    /// - **Index**: Use an `Index` when you have a fixed position and you are sure that the text content will not
    /// change, or changes are irrelevant to your current operation. An index is a straightforward approach for static
    /// text content.
    ///
    /// # See Also
    /// ``marksAt(obj:position:)``
    /// ``marksAt(obj:heads:)``
    ///
    public func marksAt(obj: ObjId, position: Position, heads: Set<ChangeHash>) throws -> [Mark] {
        try lock {
            try self.doc.wrapErrors {
                try $0.marksAtPosition(
                    obj: obj.bytes,
                    position: position.toFfi(),
                    heads: heads.map(\.bytes)
                ).map(Mark.fromFfi)
            }
        }
    }

    /// Retrieves the list of marks within a text object at the specified position.
    ///
    /// This method allows you to get the marks present at a specific position in a text object.
    /// Marks can represent various formatting or annotations applied to the text.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object, represented by an ``ObjId``.
    ///   - position: The position within the text, represented by a ``Position`` enum which can be a ``Cursor`` or an
    /// `UInt64` as a fixed position.
    /// - Returns: An array of `Mark` objects for the text object at the specified position.
    /// - Note: This method retrieves marks from the latest version of the document.
    /// If you need to specify a point in the document's history, refer to ``marksAt(obj:position:heads:)``.
    ///
    /// # Example Usage
    /// ```
    /// let doc = Document()
    /// let textId = try doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
    ///
    /// let cursor = try doc.cursor(obj: textId, position: 0)
    /// let marks = try doc.marksAt(obj: textId, position: .cursor(cursor), heads: doc.heads())
    /// ```
    ///
    /// ## Recommendation
    ///
    /// Use this method to query the marks applied to a text object at a specific position.
    /// This can be useful for retrieving the list of ``Automerge/Mark`` related to a character without
    /// traversing the full document.
    ///
    /// ## When to Use Cursor vs. Index
    ///
    /// While you can specify the position either with a `Cursor` or an `Index`, there are important distinctions:
    ///
    /// - **Cursor**: Use a `Cursor` when you need to track a position that might change over time due to edits in the
    /// text object. A `Cursor` provides a way to maintain a reference to a logical position within the text even if the
    /// text content changes, making it more robust in collaborative or frequently edited documents.
    ///
    /// - **Index**: Use an `Index` when you have a fixed position and you are sure that the text content will not
    /// change, or changes are irrelevant to your current operation. An index is a straightforward approach for static
    /// text content.
    ///
    /// # See Also
    /// ``marksAt(obj:position:heads:)``
    /// ``marksAt(obj:heads:)``
    ///
    public func marksAt(obj: ObjId, position: Position) throws -> [Mark] {
        try marksAt(obj: obj, position: position, heads: heads())
    }

    /// Inserts a block marker into a text object, and returns the identifier of the new block's map.
    ///
    /// A block marker divides rich text into blocks, such as paragraphs, headings, and list items.
    /// It occupies one position in the text object, and reads as the object replacement character (`U+FFFC`) from
    /// ``text(obj:)``. The new block is an empty map; write its contents through the identifier this method returns.
    /// By convention, shared with Automerge's JavaScript library, a block holds a `type` string, a `parents` list of
    /// strings, and an `attrs` map.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position at which to insert the block marker.
    /// - Returns: The identifier of the new block's map.
    @discardableResult
    public func splitBlock(obj: ObjId, index: UInt64) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.splitBlock(obj: obj.bytes, index: index))
            }
        }
    }

    /// Inserts a block marker with the contents you provide into a text object, and returns the identifier of the
    /// new block's map.
    ///
    /// The marker and its contents are written in the same change, so any objects within the block, such as an
    /// `attrs` map, are created by one actor only.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position at which to insert the block marker.
    ///   - block: The contents of the block, for example
    /// `["type": .scalar(.String("paragraph")), "parents": .array([]), "attrs": .dict([:])]`.
    /// - Returns: The identifier of the new block's map.
    @discardableResult
    public func splitBlock(obj: ObjId, index: UInt64, block: [String: AutomergeValue]) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.splitBlockWithValue(
                    obj: obj.bytes,
                    index: index,
                    block: block.mapValues { try $0.toFfi() }
                ))
            }
        }
    }

    /// Removes the block marker at the position you provide, joining its text to the block before it.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position of the block marker.
    ///
    /// The method throws a ``DocError`` if the element at `index` isn't a block marker.
    public func joinBlock(obj: ObjId, index: UInt64) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.joinBlock(obj: obj.bytes, index: index)
            }
        }
    }

    /// Replaces the block marker at the position you provide with a new marker holding the contents you provide, and
    /// returns the identifier of the new block's map.
    ///
    /// This matches `updateBlock` in Automerge's JavaScript library: it removes the existing marker and inserts a new
    /// one in its place. If another actor concurrently updates the same block, both new markers remain after a merge,
    /// and concurrent edits to objects within the old block are not carried into the new one.
    /// To change part of a block in place, write to its map, or to maps within it, directly.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position of the block marker.
    ///   - block: The new contents of the block.
    /// - Returns: The identifier of the new block's map.
    ///
    /// The method throws a ``DocError`` if the element at `index` isn't a block marker.
    @discardableResult
    public func updateBlock(obj: ObjId, index: UInt64, block: [String: AutomergeValue]) throws -> ObjId {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return try self.doc.wrapErrors {
                try ObjId(bytes: $0.updateBlock(
                    obj: obj.bytes,
                    index: index,
                    block: block.mapValues { try $0.toFfi() }
                ))
            }
        }
    }

    /// Returns the contents of the block marker at the position you provide, or `nil` if the element at that position
    /// isn't a block marker.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position in the text object.
    /// - Returns: The contents of the block, or `nil`.
    public func block(obj: ObjId, index: UInt64) throws -> [String: AutomergeValue]? {
        try lock {
            try self.doc.wrapErrors {
                try $0.getBlock(obj: obj.bytes, index: index)?.mapValues(AutomergeValue.fromFfi)
            }
        }
    }

    /// Returns the contents of the block marker at the position you provide, at a point in time in the document's
    /// history, or `nil` if the element at that position isn't a block marker.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - index: The position in the text object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The contents of the block, or `nil`.
    public func blockAt(obj: ObjId, index: UInt64, heads: Set<ChangeHash>) throws -> [String: AutomergeValue]? {
        try lock {
            try self.doc.wrapErrors {
                try $0.getBlockAt(obj: obj.bytes, index: index, heads: heads.map(\.bytes))?
                    .mapValues(AutomergeValue.fromFfi)
            }
        }
    }

    /// Updates a text object so its blocks, text, and marks match the spans you provide.
    ///
    /// This is ``updateText(obj:value:)`` for rich text. Automerge compares the spans with the object's
    /// current contents and makes only the changes needed to get from one to the other, so concurrent
    /// edits to the parts you didn't change merge cleanly. Use it when you have a whole new version of the
    /// text, such as the contents of an editor, rather than a list of individual edits:
    ///
    /// ```swift
    /// try doc.updateSpans(obj: text, spans: [
    ///     .block(["type": .scalar(.String("paragraph"))]),
    ///     .text("Hello, ", marks: [:]),
    ///     .text("world", marks: ["bold": .Boolean(true)]),
    /// ])
    /// ```
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - spans: The new contents of the text object, in order. ``spans(obj:)`` returns the same form.
    ///   - defaultExpand: How the marks this creates expand when characters are added at their edges.
    ///   - expandByMark: How marks with particular names expand, in place of `defaultExpand`, by name.
    public func updateSpans(
        obj: ObjId,
        spans: [Span],
        defaultExpand: ExpandMark = .after,
        expandByMark: [String: ExpandMark] = [:]
    ) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.updateSpans(
                    obj: obj.bytes,
                    spans: spans.map { try $0.toFfi() },
                    defaultExpand: defaultExpand.toFfi(),
                    perMarkExpands: expandByMark.mapValues { $0.toFfi() }
                )
            }
        }
    }

    /// Returns the contents of a text object as spans: block markers, and runs of text with the marks that apply to
    /// them.
    ///
    /// - Parameter obj: The identifier of the text object.
    /// - Returns: The text object's contents, in order, as a list of ``Span``.
    public func spans(obj: ObjId) throws -> [Span] {
        try lock {
            try self.doc.wrapErrors {
                try $0.spans(obj: obj.bytes).map(Span.fromFfi)
            }
        }
    }

    /// Returns the contents of a text object as spans at a point in time in the document's history.
    ///
    /// - Parameters:
    ///   - obj: The identifier of the text object.
    ///   - heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: The text object's contents at that point in time, in order, as a list of ``Span``.
    public func spansAt(obj: ObjId, heads: Set<ChangeHash>) throws -> [Span] {
        try lock {
            try self.doc.wrapErrors {
                try $0.spansAt(obj: obj.bytes, heads: heads.map(\.bytes)).map(Span.fromFfi)
            }
        }
    }

    /// Commit the auto-generated transaction with options.
    ///
    /// - Parameters:
    ///   - message: An optional message to attach to the auto-committed change (if any).
    ///   - timestamp: A timestamp to attach to the auto-committed change (if any), defaulting to Date(). A date that
    ///     isn't finite, or that doesn't fit in 64-bit seconds, is stored as 0, which means no timestamp.
    public func commitWith(message: String? = nil, timestamp: Date = Date()) {
        lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            self.doc.wrapErrors {
                $0.commitWith(msg: message, time: changeTime(timestamp))
            }
        }
    }

    /// Makes a change that has no edits.
    ///
    /// The change depends on everything in the document, so its hash alone stands for all of it. Use this after merging
    /// to leave the document with one head, or to record a message. It commits any open edits first.
    ///
    /// - Parameters:
    ///   - message: An optional message to attach to the change.
    ///   - timestamp: A timestamp to attach to the change, defaulting to Date(). A date that isn't finite, or that
    ///     doesn't fit in 64-bit seconds, is stored as 0, which means no timestamp.
    /// - Returns: The hash of the new change, which is now the document's only head.
    @discardableResult
    public func emptyChange(message: String? = nil, timestamp: Date = Date()) -> ChangeHash {
        lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return ChangeHash(bytes: self.doc.wrapErrors {
                $0.emptyChange(msg: message, time: changeTime(timestamp))
            })
        }
    }

    /// Edits an earlier version of the document, and merges the result.
    ///
    /// Use this when you worked out the edits from an earlier version, such as the text an editor was showing before
    /// other changes arrived. The positions you use are the ones from that version, and the edits merge with everything
    /// that happened since, as if another peer had made them:
    ///
    /// ```swift
    /// let shown = doc.heads()
    /// try doc.merge(other: peer)
    /// let edited = try doc.change(at: shown) { earlier in
    ///     try earlier.spliceText(obj: text, start: 5, delete: 0, value: "!")
    /// }
    /// let updates = doc.difference(from: edited, to: doc.heads()) // brings the editor up to date
    /// ```
    ///
    /// If `edits` throws an error, this document stays as it was. Edit only the document passed to `edits`: it's a fork
    /// of this one, so making it takes longer as the history grows, and its changes have a new ``actor``.
    ///
    /// - Parameters:
    ///   - heads: The version to edit. This throws an error if the document doesn't have it.
    ///   - message: An optional message to attach to the change.
    ///   - timestamp: A timestamp to attach to the change, defaulting to Date(). A date that isn't finite, or that
    ///     doesn't fit in 64-bit seconds, is stored as 0, which means no timestamp.
    ///   - edits: A closure that edits the earlier version.
    /// - Returns: The heads of the earlier version with the edits, or `heads` if there were no edits.
    @discardableResult
    public func change(
        at heads: Set<ChangeHash>,
        message: String? = nil,
        timestamp: Date = Date(),
        _ edits: (Document) throws -> Void
    ) throws -> Set<ChangeHash> {
        let earlier = try forkAt(heads: heads)
        try edits(earlier)
        earlier.commitWith(message: message, timestamp: timestamp)
        let edited = earlier.heads()
        if edited != heads {
            try merge(other: earlier)
        }
        return edited
    }

    /// Undoes the edits made since the last commit.
    ///
    /// When one of several edits throws an error, the edits before it stay in the document. Commit before you start
    /// and roll back if an edit fails, to keep either all of them or none:
    ///
    /// ```swift
    /// doc.commitWith()
    /// do {
    ///     try doc.put(obj: ObjId.ROOT, key: "title", value: .String("Hello"))
    ///     try doc.spliceText(obj: body, start: 0, delete: 5)
    ///     doc.commitWith(message: "Retitled")
    /// } catch {
    ///     doc.rollback()
    ///     throw error
    /// }
    /// ```
    ///
    /// Committed edits can't be rolled back. Besides ``commitWith(message:timestamp:)``, anything that needs finished
    /// changes commits first, such as reading ``heads()`` or the history, saving, forking, merging or syncing. So do
    /// setting the ``actor`` and applying changes, even if applying them throws an error. This includes what observers
    /// of the document do: if one reads ``heads()`` after each edit, there is nothing left to roll back.
    ///
    /// Discard every ``ObjId``, ``Cursor`` and ``ElementId`` that you got from the edits you roll back. Later edits can
    /// reuse their identifiers, so an old one can come to refer to something else.
    ///
    /// - Returns: The number of operations undone, or `0` if there was nothing to undo.
    @discardableResult
    public func rollback() -> UInt64 {
        lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return self.doc.wrapErrors { $0.rollback() }
        }
    }

    /// Encode the Automerge document in a compressed binary format.
    ///
    /// - Returns: The data that represents all the changes within this document.
    ///
    /// The `save` function also compacts the memory footprint of an Automerge document and increments the result of
    /// ``heads()``, which indicates a specific point in time for the history of the document.
    public func save() -> Data {
        lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            return self.doc.wrapErrors {
                Data($0.save())
            }
        }
    }

    /// Returns whether a peer has all of this document's changes.
    ///
    /// Use this to show that everything has been sent. It relies on what the peer has confirmed, so it stays `false`
    /// after you send the last changes until a reply arrives. It commits any open edits first.
    ///
    /// - Parameter state: The instance of ``SyncState`` that represents the peer.
    public func peerHasAllChanges(state: SyncState) -> Bool {
        lock {
            self.doc.wrapErrors { $0.hasOurChanges(state: state.ffi_state) }
        }
    }

    /// Update the sync state you provide and return a sync message to send to a peer.
    ///
    /// - Parameter state: The instance of ``SyncState`` that represents the peer you're syncing with.
    /// - Returns: A message to send to the peer, or `nil` if the Automerge documents are in sync.
    ///
    /// Generate a new ``SyncState`` instance to start a new sync protocol session with a peer.
    /// The sync state maintains the knowledge of this peer and the peer you are syncing with.
    /// Use ``receiveSyncMessage(state:message:)`` to update the sync state with the state, and possibly changes, from
    /// the peer.
    public func generateSyncMessage(state: SyncState) -> Data? {
        lock {
            self.doc.wrapErrors {
                if let tempArr = $0.generateSyncMessage(state: state.ffi_state) {
                    return Data(tempArr)
                }
                return nil
            }
        }
    }

    /// Apply the sync message to update the sync state and Automerge document with the sync message from a peer.
    ///
    /// - Parameters:
    ///   - state: The instance of ``SyncState`` that represents the peer you're syncing with.
    ///   - message: The message from the peer to update this document and sync state.
    ///
    /// > Tip: if you need to know what changed in the document as a result of
    /// the message use the function ``receiveSyncMessageWithPatches(state:message:)``.
    public func receiveSyncMessage(state: SyncState, message: Data) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors(unexpected: .receiveSync) {
                try $0.receiveSyncMessage(state: state.ffi_state, msg: Array(message))
            }
        }
    }

    /// Apply the sync message to update the sync state and Automerge document with the sync message from a peer,
    /// returning a list of patches applied.
    ///
    /// - Parameters:
    ///   - state: The instance of ``SyncState`` that represents the peer you're syncing with.
    ///   - message: The message from the peer to update this document and sync state.
    /// - Returns: An array of ``Patch`` that represent the changes applied from the peer.
    public func receiveSyncMessageWithPatches(state: SyncState, message: Data) throws -> [Patch] {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            let patches = try self.doc.wrapErrors(unexpected: .receiveSync) {
                try $0.receiveSyncMessageWithPatches(state: state.ffi_state, msg: Array(message))
            }
            return patches.map { Patch($0) }
        }
    }

    /// Fork the document.
    ///
    /// - Returns: A copy of the document with a new actor ID. The copy keeps this document's ``author``.
    public func fork() -> Document {
        lock {
            Document(doc: self.doc.wrapErrors { $0.fork() })
        }
    }

    /// Fork the document at the point in time you specify.
    ///
    /// - Parameter heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: A copy of the document with a new actor ID that contains the changes up to the point in time you
    /// specify. The copy uses the same text encoding as this document, and keeps this document's ``author``.
    public func forkAt(heads: Set<ChangeHash>) throws -> Document {
        try lock {
            let copy = try self.doc.wrapErrors {
                try Document(doc: $0.forkAt(heads: heads.map(\.bytes)))
            }
            // automerge's fork_at, unlike fork, doesn't carry the author over.
            copy.setAuthor(author)
            return copy
        }
    }

    /// Merge this document with another.
    ///
    /// - Parameter other: another ``Document``
    ///
    /// > Tip: If you need to know what changed in the document as a result of
    /// the merge, use the method ``mergeWithPatches(other:)`` instead.
    public func merge(other: Document) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrorsWithOther(other: other.doc) { try $0.merge(other: $1) }
        }
    }

    /// Merge this document with other, returning a list of patches applied by the merge.
    ///
    /// - Parameter other: another ``Document``
    /// - Returns: A list of ``Patch`` the represent the changes applied when merging the other document.
    public func mergeWithPatches(other: Document) throws -> [Patch] {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            let patches = try self.doc.wrapErrorsWithOther(other: other.doc) {
                try $0.mergeWithPatches(other: $1)
            }
            return patches.map { Patch($0) }
        }
    }

    /// Returns a set of change hashes that represents the current state of the document.
    ///
    /// The number of change hashes in the returned set represents the number of concurrent changes the document tracks.
    /// The heads returned are the tips of the change graph managed by Automerge, so the number of heads is the number
    /// of concurrent changes at the tips of the graph.
    ///
    /// For example, if two peers make a change concurrently and sync with each other then the synced document will have
    /// two heads.
    /// As soon as one of them makes a change on top of the synced document it will return to one head,
    /// because the new change is not concurrent with the previous changes but causally succeeds them.
    ///
    /// In many ways `heads` returned by Automerge are analogous to heads in `git`
    /// in that the hashes returned identify commits in a graph of commits.
    /// The difference from git is that in git the heads can identify multiple points in the graph.
    ///
    /// Implementation details:
    ///
    /// The number of hashes in the document does increase linearly with the number of changes, but Automerge doesn't
    /// encode the hashes into the output of that is provided when you invoke ``save()``.
    /// Instead Automerge encodes the heads of the tips of the change graph and re-computes internal hashes, which means
    /// there is no storage cost for these hashes.
    public func heads() -> Set<ChangeHash> {
        lock {
            Set(self.doc.wrapErrors { $0.heads().map { ChangeHash(bytes: $0) } })
        }
    }

    /// Returns an list of change hashes that represent the causal sequence of changes to the document.
    ///
    /// - Returns: An array of ``ChangeHash`` that represents the sequence of change hashes in the document.
    public func getHistory() -> [ChangeHash] {
        lock {
            self.doc.wrapErrors { $0.changes().map { ChangeHash(bytes: $0) } }
        }
    }

    /// Returns the contents of the change associated with the change hash you provide.
    public func change(hash: ChangeHash) -> Change? {
        lock {
            guard let change = self.doc.wrapErrors(f: { $0.changeByHash(hash: hash.bytes) }) else {
                return nil
            }
            return .init(change)
        }
    }

    /// Returns what the document records about the change with the hash you provide.
    ///
    /// This is cheaper than ``change(hash:)`` when you don't need the change's encoded bytes.
    ///
    /// - Parameter hash: The hash of the change to look up.
    /// - Returns: The metadata of the change, or `nil` if the document doesn't have it.
    public func changeMetadata(hash: ChangeHash) -> ChangeMetadata? {
        lock {
            self.doc.wrapErrors { $0.changeMetadataByHash(hash: hash.bytes) }.map(ChangeMetadata.init)
        }
    }

    /// Returns what the document records about its changes, in the order of ``getHistory()``.
    ///
    /// Use this to describe a document's history, for example who changed it and when, without reading
    /// the encoded bytes of every change:
    ///
    /// ```swift
    /// let lastSeen = doc.heads()
    /// // ... later, after syncing with other peers
    /// let newChanges = doc.changeMetadata(since: lastSeen)
    /// ```
    ///
    /// - Parameter heads: A point in the document's history. The result leaves out the changes at or
    /// before it. Leave it empty to get every change.
    /// - Returns: The metadata of each change, with every change after the changes it depends upon.
    public func changeMetadata(since heads: Set<ChangeHash> = []) -> [ChangeMetadata] {
        lock {
            self.doc.wrapErrors { $0.changesMetadata(heads: heads.map(\.bytes)) }.map(ChangeMetadata.init)
        }
    }

    /// Returns the most recent change this document made itself, as opposed to one it received.
    ///
    /// Use this to send what you just changed to other peers: its ``Change/bytes`` are what
    /// ``applyEncodedChanges(encoded:)`` accepts.
    ///
    /// - Returns: The last change made with this document's ``actor``, or `nil` if it hasn't made one.
    public func lastLocalChange() -> Change? {
        lock {
            self.doc.wrapErrors { $0.lastLocalChange() }.map(Change.init)
        }
    }

    /// Returns the hashes of changes the document needs but doesn't have.
    ///
    /// A document can receive a change before the changes it depends upon, for example when changes arrive
    /// out of order. It holds such a change without applying it, so the change doesn't appear in the
    /// document until the missing ones arrive. Use this to find out which changes to ask a peer for.
    ///
    /// - Parameter heads: Hashes to check as well, such as the heads of a peer's copy. The result includes
    /// those the document doesn't have.
    /// - Returns: The hashes of the missing changes, or an empty set if the document is complete.
    public func missingDependencies(heads: Set<ChangeHash> = []) -> Set<ChangeHash> {
        lock {
            Set(self.doc.wrapErrors { $0.missingDeps(heads: heads.map(\.bytes)) }.map(ChangeHash.init(bytes:)))
        }
    }

    /// Generates patches between two points in the document history.
    ///
    /// Use:
    /// ```
    /// let doc = Document()
    /// let textId = try! doc.putObject(obj: ObjId.ROOT, key: "text", ty: .Text)
    /// let before = doc.heads()
    ///
    /// try doc.spliceText(obj: textId, start: 0, delete: 0, value: "Hello")
    /// let after = doc.heads()
    ///
    /// let patches = doc.difference(from: before, to: after)
    /// ```
    ///
    /// - Parameters:
    ///   - before: The set of heads at beginning point in the documents history.
    ///   - after: The set of heads at ending point in the documents history.
    /// - Note: `from` and `to` do not have to be chronological. Document state can move backward.
    /// - Returns: The difference needed to produce a document at `to` when it is set at `from` in history.
    public func difference(from before: Set<ChangeHash>, to after: Set<ChangeHash>) -> [Patch] {
        lock {
            let patches = self.doc.wrapErrors { doc in
                doc.difference(before: before.map(\.bytes), after: after.map(\.bytes))
            }
            return patches.map { Patch($0) }
        }
    }

    /// Generates patches **since** a given point in the document history.
    ///
    /// Use:
    /// ```
    /// let doc = Document()
    /// doc.difference(since: doc.heads())
    /// ```
    ///
    /// - Parameters:
    ///     - lhs: The set of heads at the point in the documents history to compare to.
    /// - Returns: The difference needed to produce current document given an arbitrary
    /// point in the history.
    public func difference(since lhs: Set<ChangeHash>) -> [Patch] {
        difference(from: lhs, to: heads())
    }

    /// Generates patches **to** a given point in the document history.
    ///
    /// Use:
    /// ```
    /// let doc = Document()
    /// doc.difference(to: doc.heads())
    /// ```
    ///
    /// - Parameters:
    ///     - rhs: The set of heads at ending point in the documents history.
    /// - Returns: The difference needed to move current document to a previous point
    /// in the history.
    public func difference(to rhs: Set<ChangeHash>) -> [Patch] {
        difference(from: heads(), to: rhs)
    }

    /// Generates patches for one object between two points in the document history.
    ///
    /// Each patch's path still starts from the root of the document. This throws an error if the document never had the
    /// object.
    ///
    /// - Parameters:
    ///   - obj: The identifier of an array, dictionary, or text object.
    ///   - before: The set of heads at beginning point in the documents history.
    ///   - after: The set of heads at ending point in the documents history.
    ///   - recursive: Whether to include changes to the objects inside this one.
    /// - Returns: The difference needed to turn the object at `before` into the object at `after`.
    public func difference(
        obj: ObjId,
        from before: Set<ChangeHash>,
        to after: Set<ChangeHash>,
        recursive: Bool = true
    ) throws -> [Patch] {
        try lock {
            try self.doc.wrapErrors {
                try $0.objectDifference(
                    obj: obj.bytes,
                    before: before.map(\.bytes),
                    after: after.map(\.bytes),
                    recursive: recursive
                )
            }.map { Patch($0) }
        }
    }

    /// Returns whether the document's history includes all of the changes you provide.
    ///
    /// - Parameter heads: The hashes of changes, such as the ``heads()`` of a peer's copy.
    /// - Returns: `true` if the document has applied every one of them.
    public func hasHeads(_ heads: Set<ChangeHash>) -> Bool {
        heads.allSatisfy { changeMetadata(hash: $0) != nil }
    }

    /// Get the path to an object within the document.
    ///
    /// - Parameter obj: The identifier of an array, dictionary or text object.
    /// - Returns: An array of ``PathElement`` that represents the schema location of the object within the document.
    public func path(obj: ObjId) throws -> [PathElement] {
        try lock {
            let elems = try self.doc.wrapErrors { try $0.path(obj: obj.bytes) }
            return elems.map { PathElement.fromFfi($0) }
        }
    }

    /// Returns the binary encoding of the changes since the last call to this method.
    ///
    /// - Returns: Encoded changes suitable for sending over the network and
    /// applying to another document using ``applyEncodedChanges(encoded:)``.
    public func encodeNewChanges() -> Data {
        lock {
            self.doc.wrapErrors { Data($0.encodeNewChanges()) }
        }
    }

    /// Encode and return any changes made to the document between now and the point in time you specify.
    ///
    /// - Parameter heads: The set of ``ChangeHash`` that represents a point of time in the history the document.
    /// - Returns: Encoded changes suitable for sending over the network and
    /// applying to another document using ``applyEncodedChanges(encoded:)``.
    public func encodeChangesSince(heads: Set<ChangeHash>) throws -> Data {
        try lock {
            try self.doc.wrapErrors {
                try Data($0.encodeChangesSince(heads: heads.map(\.bytes)))
            }
        }
    }

    /// Apply encoded changes to the document.
    ///
    /// - Parameter encoded: The encoded changes to apply.
    ///
    /// The input to this function can be anything returned by ``save()``,
    /// ``encodeNewChanges()``, ``encodeChangesSince(heads:)`` or any
    /// concatenation of those.
    ///
    /// > Tip: if you need to know what changed in the document as a result of
    /// the applied changes try using ``applyEncodedChangesWithPatches(encoded:)``
    public func applyEncodedChanges(encoded: Data) throws {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            try self.doc.wrapErrors {
                try $0.applyEncodedChanges(changes: Array(encoded))
            }
        }
    }

    /// Apply encoded changes to this document, returning patches that represent the changes made to the document.
    ///
    /// - Parameter encoded: The encoded changes to apply.
    /// - Returns: An array of ``Patch`` that represent the changes applied.
    ///
    /// The input to this function can be anything returned by ``save()``,
    /// ``encodeNewChanges()``, ``encodeChangesSince(heads:)`` or any
    /// concatenation of those.
    public func applyEncodedChangesWithPatches(encoded: Data) throws -> [Patch] {
        try lock {
            sendObjectWillChange()
            defer { sendObjectDidChange() }
            let patches = try self.doc.wrapErrors {
                try $0.applyEncodedChangesWithPatches(changes: Array(encoded))
            }
            return patches.map { Patch($0) }
        }
    }
}

/// A wrapper to force all throwing calls to return wrapped errors
///
/// Any throwing call from `Doc` could return errors from AutomergeUniffi
/// which we don't want to expose as part of our public API. This wrapper
/// forces any throwing call to go through a closure which converts the error.
struct WrappedDoc {
    private let doc: Doc

    init(_ doc: Doc) {
        self.doc = doc
    }

    /// Creates a document by loading data, so an unexpected failure throws a ``LoadError``.
    init(_ f: () throws -> Doc) throws {
        doc = try wrappedErrors(unexpected: .load) { try f() }
    }

    func wrapErrors<T>(unexpected: UnexpectedFailure = .doc, f: (Doc) throws -> T) throws -> T {
        try wrappedErrors(unexpected: unexpected) { try f(doc) }
    }

    func wrapErrors<T>(f: (Doc) -> T) -> T {
        f(doc)
    }

    func wrapErrorsWithOther<T>(other: Self, f: (Doc, Doc) throws -> T) throws -> T {
        try wrappedErrors { try f(doc, other.doc) }
    }
}

// Observable Object conformance for Document

#if canImport(Combine)
import Combine
import OSLog

extension Document: ObservableObject {
    fileprivate func sendObjectWillChange() {
        // DEBUGGING / DIAGNOSTICS CODE to show where object changes are being initiated
//        #if canImport(os)
//        if #available(macOS 11, iOS 14, *) {
//            let logger = Logger(subsystem: "Automerge", category: "AutomergeText")
//            logger.trace("Document \(String(describing: self)) sending ObjectWillChange")
//            let callStacks = Thread.callStackSymbols
//            if callStacks.count > 5 {
//                for callStackFrame in callStacks[0 ... 5] {
//                    logger.trace(" - \(callStackFrame)")
//                }
//            } else {
//                for callStackFrame in callStacks {
//                    logger.trace(" - \(callStackFrame)")
//                }
//            }
//        }
//        #endif
        objectWillChange.send()
    }

    fileprivate func sendObjectDidChange() {
        objectDidChangeSubject.send()
    }
}
#else
fileprivate extension Document {
    func sendObjectWillChange() {}
    func sendObjectDidChange() {}
}
#endif

/// The seconds since 1970 to store as a change's time, or 0, which means no time, if they don't fit.
private func changeTime(_ date: Date) -> Int64 {
    Int64(exactly: date.timeIntervalSince1970.rounded(.towardZero)) ?? 0
}
