// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import vm from "node:vm"

const src = readFileSync(fileURLToPath(new URL("../Model.js", import.meta.url)), "utf8").replace(".pragma library", "")
const M = {}
vm.runInNewContext(src + "\nObject.assign(out, { splitPath, shortDir, statusGlyph, actionsFor, canDo, nextCursor, themeColor })", { out: M })

test("splitPath", () => {
  assert.deepEqual({ ...M.splitPath(".config/hypr/a.lua") }, { dir: ".config/hypr/", name: "a.lua" })
  assert.deepEqual({ ...M.splitPath(".zshrc") }, { dir: "", name: ".zshrc" })
})

test("shortDir keeps short paths and folds deep ones", () => {
  assert.equal(M.shortDir(".config/hypr/", 42), ".config/hypr/")
  assert.equal(M.shortDir(".config/some/very/deep/nested/folder/structure/", 20), ".config/…/structure/")
})

test("actions depend on kind and template", () => {
  assert.deepEqual([...M.actionsFor({ kind: "modified", template: false })], ["readd", "apply", "merge", "edit"])
  assert.deepEqual([...M.actionsFor({ kind: "modified", template: true })], ["apply", "merge", "edit"])
  assert.deepEqual([...M.actionsFor({ kind: "missing" })], ["apply", "forget", "edit"])
  assert.deepEqual([...M.actionsFor({ kind: "removed" })], ["apply"])
  assert.deepEqual([...M.actionsFor({ kind: "script" })], [])
  assert.equal(M.canDo({ kind: "missing" }, "readd"), false)
  assert.equal(M.canDo(null, "apply"), false)
})

test("cursor follows the file, else keeps its slot", () => {
  const files = [{ path: "a" }, { path: "b" }, { path: "c" }]
  assert.equal(M.nextCursor(files, "c", 0), 2)
  assert.equal(M.nextCursor([{ path: "a" }, { path: "c" }], "b", 1), 1)
  assert.equal(M.nextCursor([{ path: "a" }], "b", 1), 0)
  assert.equal(M.nextCursor([], "a", 0), -1)
})

test("themeColor reads named or numbered keys", () => {
  const toml = 'color1 = "#aa0000"\ncolor2 = "#00bb00"\nforeground = "#ffffff"'
  assert.equal(M.themeColor(toml, ["green", "color2"]), "#00bb00")
  assert.equal(M.themeColor('green = "#123456"\ncolor2 = "#00bb00"', ["green", "color2"]), "#123456")
  assert.equal(M.themeColor("", ["red"]), "")
})

test("keep mine is offered only when this machine's copy changed", () => {
  assert.equal(M.canDo({ kind: "modified", status: "MM" }, "readd"), true)
  assert.equal(M.canDo({ kind: "modified", status: " M" }, "readd"), false)
})
