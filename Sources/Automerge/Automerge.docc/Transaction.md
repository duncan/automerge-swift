# ``Automerge/Transaction``

## Topics

### Maps

- ``set(_:to:in:)``
- ``makeMap(_:_:in:)``
- ``makeList(_:_:in:)``
- ``makeText(_:_:in:)``
- ``remove(_:from:)-(_,MapID)``
- ``increment(_:by:in:)``
- ``update(_:to:)-(MapID,_)``

### Lists

- ``append(_:to:)-(_,ListID)``
- ``insert(_:at:in:)-(_,_,ListID)``
- ``insertMap(_:at:in:)``
- ``insertList(_:at:in:)``
- ``insertText(_:at:in:)``
- ``set(at:to:in:)``
- ``replace(_:with:in:)-(_,[AutomergeValue],_)``
- ``replace(_:with:in:)-(_,[ScalarValue],_)``
- ``remove(at:from:)``
- ``remove(_:from:)-(_,ListID)``
- ``increment(at:by:in:)``
- ``update(_:to:)-(ListID,_)``

### Text

- ``append(_:to:)-(_,TextID)``
- ``insert(_:at:in:)-(_,_,TextID)``
- ``replace(_:with:in:)-(_,_,TextID)``
- ``remove(_:from:)-(_,TextID)``
- ``update(_:to:)-(TextID,_)``
- ``mark(_:name:value:expand:in:)``
- ``unmark(_:name:expand:in:)``
- ``insertBlock(_:at:in:)``
- ``replaceBlock(at:with:in:)``
- ``removeBlock(at:from:)``
- ``update(_:to:expand:expandByMark:)``

### Transaction lifetime

- ``attempt(_:)``
- ``commit(message:at:)``
- ``rollback()``
