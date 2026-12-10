// Run: node --test tests/
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import vm from "node:vm"

const src = readFileSync(fileURLToPath(new URL("../Model.js", import.meta.url)), "utf8").replace(".pragma library", "")
const M = {}
vm.runInNewContext(src + "\nObject.assign(out, { splitPath, shortDir, statusGlyph, actionsFor, canDo, nextCursor, themeColor, settledBy, withoutSettled, confirmSettled, stagesFor, parseProgress, notificationText, bulkTargets, confirmList, arrange })", { out: M })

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

const files = [
  { path: "a", status: "MM", kind: "modified" },
  { path: "b", status: " M", kind: "modified" },
  { path: "c", status: "MM", kind: "modified", template: true },
  { path: "d", status: " R", kind: "script" },
  { path: "e", status: " A", kind: "missing" },
]

test("settledBy follows what each action touches", () => {
  assert.deepEqual([...M.settledBy("readd", "a", files)], ["a"])
  assert.deepEqual([...M.settledBy("apply-all", "", files)], ["a", "b", "c", "e"])
  assert.deepEqual([...M.settledBy("readd-all", "", files)], ["a"])
  assert.deepEqual([...M.settledBy("pull", "", files)], [])
  assert.deepEqual([...M.settledBy("apply", "", files)], [])
})

test("withoutSettled hides marked paths", () => {
  assert.deepEqual(M.withoutSettled(files, { a: 1, e: 1 }).map(f => f.path), ["b", "c", "d"])
})

test("confirmSettled keeps marks newer than the snapshot and reports returns", () => {
  const r = M.confirmSettled({ a: 1, b: 3, x: 1 }, 2, files)
  assert.deepEqual({ ...r.settled }, { b: 3 })
  assert.deepEqual([...r.back], ["a"])
})

test("parseProgress accepts only the running verb's well-formed stages", () => {
  assert.deepEqual({ ...M.parseProgress('@progress {"stage": "backup", "n": 3}', "apply-all") }, { stage: "backup", n: 3 })
  assert.deepEqual({ ...M.parseProgress('@progress {"stage": "push"}', "commit-push") }, { stage: "push", n: -1 })
  assert.deepEqual({ ...M.parseProgress('@progress {"stage": "undo"}', "pull") }, { stage: "undo", n: -1 })
  assert.equal(M.parseProgress('@progress {"stage": "push"}', "apply"), null)
  assert.equal(M.parseProgress('@progress {"stage": "backup", "n": -1}', "apply"), null)
  assert.equal(M.parseProgress('@progress {"stage": "backup", "n": 1.5}', "apply"), null)
  assert.equal(M.parseProgress('@progress {"stage": "backup", "n": "7"}', "apply"), null)
  assert.equal(M.parseProgress('@progress not json', "apply"), null)
  assert.equal(M.parseProgress('fatal: something', "apply"), null)
  assert.equal(M.parseProgress('@progress {"stage": "apply", "x": "' + "a".repeat(300) + '"}', "apply"), null)
  assert.deepEqual([...M.stagesFor("nope")], [])
})

test("notificationText leaves nothing the daemon could turn into markup", () => {
  const evil = '<a href="https://x.invalid">click</a> &lt;b&gt;bold&lt;/b&gt; &amp;lt;i&amp;gt;'
  const out = M.notificationText(evil)
  assert.ok(!/[<>&]/.test(out), out)
  assert.equal(out, '‹a href="https://x.invalid"›click‹/a› ＆lt;b＆gt;bold＆lt;/b＆gt; ＆amp;lt;i＆amp;gt;')
  assert.equal(M.notificationText(undefined), "")
})

test("bulkTargets mirrors what the helper acts on", () => {
  assert.deepEqual([...M.bulkTargets("apply-all", files).map(f => f.path)], ["a", "b", "c", "e"])
  assert.deepEqual([...M.bulkTargets("readd-all", files).map(f => f.path)], ["a"])
  assert.deepEqual([...M.bulkTargets("pull", files).map(f => f.path)], [])
})

test("confirmList caps the names and counts the rest", () => {
  const r = M.confirmList(["1", "2", "3"], 4, 2)
  assert.deepEqual([...r.lines], ["1", "2"])
  assert.equal(r.more, 5)
  assert.equal(M.confirmList([], 0).more, 0)
})

test("arrange filters, then groups by folder when worth it", () => {
  const fs = [".config/a/x", ".zshrc", ".config/a/y", ".config/b/z", ".bashrc", ".config/a/w"].map(path => ({ path }))
  const all = M.arrange(fs, "")
  assert.equal(all.grouped, true)
  assert.deepEqual([...all.files.map(f => f.path)], [".config/a/x", ".config/a/y", ".config/a/w", ".zshrc", ".bashrc", ".config/b/z"])
  assert.equal(all.counts[".config/a/"], 3)
  const some = M.arrange(fs, "CONFIG/A")
  assert.equal(some.grouped, false)
  assert.deepEqual([...some.files.map(f => f.path)], [".config/a/x", ".config/a/y", ".config/a/w"])
  assert.equal(M.arrange(fs.slice(0, 3), "").grouped, false)
  assert.equal(M.arrange(fs, "nothing").files.length, 0)
})
