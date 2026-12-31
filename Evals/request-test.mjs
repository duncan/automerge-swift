// Run from the repository root after building the Evals adapter.
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { fileURLToPath } from "node:url"

const adapter = fileURLToPath(new URL(".build/debug/automerge-eval-swift", import.meta.url))

function send(requests, encode) {
  const input = requests.map(request => encode(request)).join("\n") + "\n"
  const output = execFileSync(adapter, ["test"], { input, encoding: "utf8" })
  const replies = output.trimEnd().split("\n").map(line => JSON.parse(line))
  assert.equal(replies.length, requests.length)
  return replies.map(reply => {
    assert.ok("ok" in reply, reply.error)
    return reply.ok
  })
}

const bom = "\ufeff"
const message = bom + "commit"
const items = [{ bool: true }, { bool: false }, { null: null }, { str: bom + 'e\u0301"\\' }]
const edit = {
  op: "edit", doc: "a", message,
  do: [
    ["put", ["key"], { str: "ordinary" }],
    ["put", [bom + "key"], { str: bom + "value" }],
    ["put", [bom], { str: bom }],
    ["put", ["items"], { list: [] }],
    ...items.map((item, i) => ["insert", ["items", i], item]),
  ],
}
for (const encode of [JSON.stringify, value => JSON.stringify(value).replaceAll(bom, "\\uFEFF")]) {
  const [, , view] = send([
    { op: "create", doc: "a", actor: "aa" }, edit, { op: "inspect", doc: "a" },
  ], encode)
  assert.deepEqual(view.state, {
    key: { str: "ordinary" }, [bom + "key"]: { str: bom + "value" },
    [bom]: { str: bom }, items: { list: items },
  })
  assert.deepEqual(Object.values(view.metadata), [{ time: "0", message }])
}
