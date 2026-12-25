# Sharing documents between apps

Declare the Automerge file type so that people can share, drag and copy documents.

## Overview

A ``Snapshot`` is `Transferable`, so you can pass one to a share button, drag and drop, or the pasteboard. It carries the document's whole history. Its type is `UTType.automerge`, with the identifier `com.github.automerge`.

To use that type, add it to your app target's Imported Type Identifiers in Xcode, or to its `Info.plist`:

```plist
<key>UTImportedTypeDeclarations</key>
<array>
    <dict>
        <key>UTTypeIdentifier</key>
        <string>com.github.automerge</string>
        <key>UTTypeDescription</key>
        <string>Automerge document</string>
        <key>UTTypeConformsTo</key>
        <array>
            <string>public.data</string>
        </array>
        <key>UTTypeReferenceURL</key>
        <string>https://automerge.org/</string>
    </dict>
</array>
```

If your app has its own file type and its files are the bytes from ``Snapshot/save()``, make that type conform to `com.github.automerge`. If your format wraps those bytes, don't.
