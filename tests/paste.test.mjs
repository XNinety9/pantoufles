// Paste.js: the bounded clipboard read behind SafeTextField.qml.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const source = readFileSync(fileURLToPath(new URL("../Paste.js", import.meta.url)), "utf8").replace(/^\.pragma library\s*$/m, "");
const holder = { exports: {} };
new Function("module", source)(holder);
const P = holder.exports;

test("the byte cap follows maximumLength and never goes past MAX_CHARS", () => {
  assert.equal(P.byteLimit(512), 2048);
  assert.equal(P.byteLimit(32767), P.MAX_CHARS * 4);   // Qt's default
  assert.equal(P.byteLimit(0), P.MAX_CHARS * 4);
  assert.equal(P.byteLimit(NaN), P.MAX_CHARS * 4);
});

test("the command passes its numbers as arguments, never in the script", () => {
  const argv = P.command(2048, false);
  assert.deepEqual(argv.slice(0, 2), ["sh", "-c"]);
  assert.deepEqual(argv.slice(3), ["sh", "2", "2049"]);
  assert.ok(!/\d{3,}/.test(argv[2]));
  assert.ok(!argv[2].includes("--primary"));
  assert.ok(P.command(8, true)[2].includes("wl-paste --primary"));
  assert.equal(P.command("1; rm -rf ~", false)[5], "2");   // not a number: one byte
});

test("the command reads at most one byte past the cap", () => {
  // A stand-in `wl-paste` that offers 1 MiB (`timeout` runs a real program).
  const dir = mkdtempSync(join(tmpdir(), "paste-test-"));
  try {
    writeFileSync(join(dir, "wl-paste"), "#!/bin/sh\nhead -c 1048576 /dev/zero | tr '\\0' a\n", { mode: 0o755 });
    const [, , script, ...args] = P.command(16, false);
    var out = execFileSync("sh", ["-c", script, ...args], { env: { ...process.env, PATH: dir + ":" + process.env.PATH } });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  assert.equal(out.length, 17);
});

test("an offer over the cap is dropped whole", () => {
  assert.equal(P.clean("a".repeat(17), 16), null);
  assert.equal(P.clean("é".repeat(9), 16), null);        // 18 bytes
  assert.equal(P.clean("é".repeat(8), 16), "é".repeat(8));
  assert.equal(P.clean("😀😀😀😀", 16), "😀😀😀😀");
});

test("pasted text is made single-line and plain", () => {
  assert.equal(P.clean("key123\n", 64), "key123");
  assert.equal(P.clean("\r\nfix: a\r\nb\tc\n", 64), "fix: a b c");
  assert.equal(P.clean("a\u0000b\u001bc\u007fd", 64), "abcd");
  assert.equal(P.clean("<b>x</b>", 64), "<b>x</b>");       // plain text, left as typed
  assert.equal(P.clean(undefined, 64), "");
});
