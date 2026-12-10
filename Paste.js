.pragma library

// Bounded clipboard paste for SafeTextField.qml. Qt's own paste reads the
// whole clipboard offer on the UI thread before a field's maximumLength
// applies; this reads it in a child process instead, capped in time and bytes.

var TIMEOUT_SEC = 2
// Qt's default maximumLength is 32767; a field that keeps it is still capped.
var MAX_CHARS = 4096

// Bytes worth reading for a field of `maximumLength` characters (UTF-8 takes
// up to four bytes a character).
function byteLimit(maximumLength) {
  var n = Number(maximumLength)
  if (!isFinite(n) || n <= 0 || n > MAX_CHARS) n = MAX_CHARS
  return Math.ceil(n) * 4
}

// argv for the paste process. The numbers travel as positional parameters,
// never spliced into the script; one byte past `limit` tells an offer that was
// too long from one that fit exactly. A pipeline's status is its last
// command's, so wl-paste's own status comes back through fd 3 and becomes the
// script's: an offer that failed or timed out (124) exits non-zero, and the
// prefix head already printed is not used (see accept()).
function command(limit, primary) {
  var n = Math.floor(Number(limit))
  if (!(n > 0)) n = 1
  var paste = primary ? "wl-paste --primary" : "wl-paste"
  return ["sh", "-c",
    "exec 4>&1; " +
    "s=$( { { timeout \"$1\" " + paste + " --no-newline --type text 2>/dev/null; echo \"$?\" >&3; } " +
    "| head -c \"$2\" >&4; } 3>&1 ); exit \"${s:-1}\"",
    "sh", String(TIMEOUT_SEC), String(n + 1)]
}

// The text to insert from a finished paste process, or null: output from a
// run that failed, timed out or was killed is only a prefix of the offer.
function accept(exitCode, exitStatus, raw, limit) {
  if (exitCode !== 0 || (exitStatus !== undefined && exitStatus !== 0)) return null
  return clean(raw, limit)
}

function utf8Length(s) {
  var n = 0
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i)
    if (c < 0x80) n += 1
    else if (c < 0x800) n += 2
    else if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length) { n += 4; i++ }
    else n += 3
  }
  return n
}

// The text to insert, or null when the offer went past `limit` bytes: a value
// cut short (an API key, a commit message) is worse than none. Line breaks
// at the ends go, inner ones and tabs become spaces, other control
// characters are dropped: the fields are single-line.
function clean(raw, limit) {
  var s = String(raw === undefined || raw === null ? "" : raw)
  if (utf8Length(s) > limit) return null
  return s.replace(/^[\r\n]+|[\r\n]+$/g, "")
    .replace(/\r\n|[\r\n\t\u2028\u2029]/g, " ")
    .replace(/[\u0000-\u001f\u007f]/g, "")
}

if (typeof module !== "undefined") {
  module.exports = { TIMEOUT_SEC: TIMEOUT_SEC, MAX_CHARS: MAX_CHARS, byteLimit: byteLimit, command: command, accept: accept, utf8Length: utf8Length, clean: clean }
}
