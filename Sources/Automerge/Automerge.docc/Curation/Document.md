# ``Automerge/Document``

## Topics

### Creating or loading a document

- ``init(textEncoding:author:logLevel:)``
- ``init(_:author:logLevel:)``
- ``init(_:textEncoding:author:logLevel:)``
- ``init(_:textEncoding:author:allowMissingChanges:logLevel:)``
- ``init(rescuing:textEncoding:logLevel:)``
- ``LogVerbosity``

### Inspecting Documents

- ``actor``
- ``ActorId``
- ``objectType(obj:)``
- ``path(obj:)``
- ``lookupPath(path:)``
- ``statistics()``
- ``DocumentStatistics``

### Attributing changes to authors

- ``AuthorId``
- ``author``
- ``setAuthor(_:)``
- ``authors``
- ``author(of:)``
- ``author(for:)``
- ``actors(for:)``

### Reading maps

- ``get(obj:key:)``
- ``getAll(obj:key:)``
- ``candidates(obj:key:)``
- ``keys(obj:)``
- ``mapEntries(obj:)``
- ``length(obj:)``

### Updating maps

- ``put(obj:key:value:)``
- ``putObject(obj:key:ty:)``
- ``delete(obj:key:)`` 

### Reading lists

- ``get(obj:index:)``
- ``getAll(obj:index:)``
- ``candidates(obj:index:)``
- ``values(obj:)``
- ``length(obj:)``

### Updating lists

- ``insert(obj:index:value:)``
- ``insertObject(obj:index:ty:)``
- ``put(obj:index:value:)``
- ``putObject(obj:index:ty:)``
- ``delete(obj:index:)``
- ``splice(obj:start:delete:values:)``

### Reading Text

- ``text(obj:)``
- ``length(obj:)``
- ``marks(obj:)``
- ``marksAt(obj:position:)``

### Updating Text values

- ``spliceText(obj:start:delete:value:)``
- ``updateText(obj:value:)``
- ``mark(obj:start:end:expand:name:value:)``
- ``unmark(obj:start:end:expand:name:)``

### Reading and updating rich text blocks

- ``spans(obj:)``
- ``block(obj:index:)``
- ``splitBlock(obj:index:)``
- ``splitBlock(obj:index:block:)``
- ``joinBlock(obj:index:)``
- ``updateBlock(obj:index:block:)``
- ``updateSpans(obj:spans:defaultExpand:expandByMark:)``

### Setting and Reading cursors

- ``cursor(obj:position:)``
- ``cursor(obj:position:heads:)``
- ``cursor(obj:position:move:)``
- ``cursor(obj:position:heads:move:)``
- ``position(obj:cursor:)``
- ``position(obj:cursor:heads:)``

### Identifying elements

- ``elementIds(obj:range:)``
- ``elementIds(obj:range:heads:)``
- ``position(obj:elementId:)``
- ``position(obj:elementId:heads:)``

### Updating counters

- ``increment(obj:key:by:)``
- ``increment(obj:index:by:)``

### Reading a document's history

- ``heads()``
- ``getHistory()``
- ``change(hash:)``
- ``changeMetadata(hash:)``
- ``changeMetadata(since:)``
- ``lastLocalChange()``
- ``hasHeads(_:)``
- ``missingDependencies(heads:)``
- ``difference(from:to:)``
- ``difference(since:)``
- ``difference(to:)``
- ``difference(obj:from:to:recursive:)``

### Reading historical map values

- ``getAt(obj:key:heads:)``
- ``getAllAt(obj:key:heads:)``
- ``candidates(obj:key:heads:)``
- ``keysAt(obj:heads:)``
- ``valuesAt(obj:heads:)``
- ``mapEntriesAt(obj:heads:)``
- ``lengthAt(obj:heads:)``

### Reading historical list values

- ``getAt(obj:index:heads:)``
- ``getAllAt(obj:index:heads:)``
- ``candidates(obj:index:heads:)``
- ``valuesAt(obj:heads:)``
- ``lengthAt(obj:heads:)``

### Reading historical text values

- ``textAt(obj:heads:)``
- ``lengthAt(obj:heads:)``
- ``marksAt(obj:heads:)``
- ``marksAt(obj:position:heads:)``
- ``spansAt(obj:heads:)``
- ``blockAt(obj:index:heads:)``

### Saving, forking, and merging documents

- ``save()``
- ``commitWith(message:timestamp:)``
- ``rollback()``
- ``emptyChange(message:timestamp:)``
- ``change(at:message:timestamp:_:)``
- ``encodeNewChanges()``
- ``encodeChangesSince(heads:)``
- ``applyEncodedChanges(encoded:)``
- ``applyEncodedChangesWithPatches(encoded:)``
- ``fork()``
- ``forkAt(heads:)``
- ``merge(other:)``
- ``mergeWithPatches(other:)``

### Syncing documents

- ``generateSyncMessage(state:)``
- ``receiveSyncMessage(state:message:)``
- ``receiveSyncMessageWithPatches(state:message:)``
- ``peerHasAllChanges(state:)``

### Observing Documents

- ``objectWillChange``
- ``objectDidChange``

### Transfering Documents

- ``Document/transferRepresentation``
- ``Automerge/UniformTypeIdentifiers/UTType/automerge``
