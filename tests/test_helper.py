"""Tests for bin/pantoufles. Run: python3 -I -m unittest discover -s tests"""

import json
import os
import re
import stat
import subprocess
import tempfile
import textwrap
import unittest

PLUGIN = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELPER = os.path.join(PLUGIN, "bin", "pantoufles")

STATUS = "MM .config/app.conf\n A .config/new.conf\n M .zshrc\n"
DIFF = textwrap.dedent("""\
    diff --git a/.config/app.conf b/.config/app.conf
    index 111..222 100644
    --- a/.config/app.conf
    +++ b/.config/app.conf
    @@ -1,2 +1,2 @@ section
     keep
    -old <img src="https://example.invalid/x">
    +new
    diff --git a/.zshrc b/.zshrc
    --- a/.zshrc
    +++ b/.zshrc
    @@ -1 +1 @@
    -a
    +b
    """)

STUB = """#!/usr/bin/env python3
import os, sys
args = [a for a in sys.argv[1:] if a not in ("--no-tty", "--color=false", "--no-pager")]
log = os.environ["STUB_LOG"]
with open(log, "a") as f: f.write(" ".join(args) + "\\n")
d = os.environ["STUB_DIR"]
def out(name):
    p = os.path.join(d, name)
    if os.path.exists(p): sys.stdout.write(open(p).read())
cmd = args[0] if args else ""
if cmd == "status": out("status")
elif cmd == "diff": out("diff")
elif cmd == "source-path": print(os.path.join(d, "src"))
elif cmd == "managed":
    if "--include=templates" in args: print(".zshrc")
    if "--include=encrypted" in args: print(".config/app.conf")
elif cmd == "git":
    g = args[2:]
    if g[:1] == ["status"]:
        print("# branch.head main\\n# branch.upstream origin/main\\n# branch.ab +2 -1")
        print("1 .M N... 100644 100644 100644 aa bb dot_zshrc")
        print("? dot_new")
    elif g[:2] == ["diff", "--cached"]: print("dot_zshrc")
elif cmd in ("apply", "re-add", "forget"): pass
"""


class HelperTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.stub_dir = os.path.join(self.tmp.name, "stub")
        os.makedirs(os.path.join(self.home, ".config"))
        os.makedirs(self.stub_dir)
        with open(os.path.join(self.home, ".config", "app.conf"), "w") as f:
            f.write("local content\n")
        with open(os.path.join(self.stub_dir, "status"), "w") as f:
            f.write(STATUS)
        with open(os.path.join(self.stub_dir, "diff"), "w") as f:
            f.write(DIFF)
        self.stub = os.path.join(self.stub_dir, "chezmoi")
        with open(self.stub, "w") as f:
            f.write(STUB)
        os.chmod(self.stub, os.stat(self.stub).st_mode | stat.S_IEXEC)
        self.log = os.path.join(self.tmp.name, "log")

    def tearDown(self):
        self.tmp.cleanup()

    def run_helper(self, *args):
        env = dict(os.environ, HOME=self.home, CHEZMOI_PANEL_BIN=self.stub,
                   STUB_DIR=self.stub_dir, STUB_LOG=self.log,
                   XDG_STATE_HOME=os.path.join(self.home, ".local", "state"))
        p = subprocess.run(["python3", "-I", HELPER] + list(args), env=env,
                           capture_output=True, text=True, timeout=30)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def calls(self):
        return open(self.log).read().splitlines() if os.path.exists(self.log) else []

    def test_snapshot_shapes_files_and_git(self):
        d = self.run_helper("snapshot")
        self.assertTrue(d["ok"])
        files = {f["path"]: f for f in d["files"]}
        self.assertEqual(set(files), {".config/app.conf", ".config/new.conf", ".zshrc"})
        app = files[".config/app.conf"]
        self.assertEqual(app["kind"], "modified")
        self.assertTrue(app["encrypted"])
        self.assertEqual((app["added"], app["removed"]), (1, 1))
        self.assertEqual([r["t"] for r in app["diff"]], ["h", "c", "d", "a"])
        self.assertEqual(files[".config/new.conf"]["kind"], "missing")
        self.assertTrue(files[".zshrc"]["template"])
        self.assertEqual(d["git"]["ahead"], 2)
        self.assertEqual(d["git"]["behind"], 1)
        self.assertEqual([x["path"] for x in d["git"]["dirty"]], ["dot_zshrc", "dot_new"])

    def test_markup_shaped_lines_stay_raw_text(self):
        d = self.run_helper("snapshot")
        app = [f for f in d["files"] if f["path"] == ".config/app.conf"][0]
        self.assertEqual(app["diff"][2]["s"], 'old <img src="https://example.invalid/x">')

    def test_truncates_long_diffs(self):
        d = self.run_helper("snapshot", "20")
        for f in d["files"]:
            self.assertLessEqual(len(f["diff"]), 20)

    def test_apply_backs_up_then_applies(self):
        r = self.run_helper("apply", ".config/app.conf")
        self.assertTrue(r["ok"], r)
        self.assertIn("apply --force -- %s/.config/app.conf" % self.home, self.calls())
        backups = os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups")
        sets = os.listdir(backups)
        self.assertEqual(len(sets), 1)
        with open(os.path.join(backups, sets[0], ".config", "app.conf")) as f:
            self.assertEqual(f.read(), "local content\n")

    def test_rejects_paths_not_in_status(self):
        for bad in ["../etc/passwd", "/etc/passwd", ".bashrc", ""]:
            r = self.run_helper("apply", bad)
            self.assertFalse(r["ok"], bad)
        self.assertFalse(any(c.startswith("apply") for c in self.calls()))

    def test_readd_refuses_missing_files(self):
        r = self.run_helper("readd", ".config/new.conf")
        self.assertFalse(r["ok"])
        self.assertFalse(any(c.startswith("re-add") for c in self.calls()))

    def test_readd_reports_skipped_template(self):
        # The stub's status never changes, so re-add looks like it skipped the file.
        r = self.run_helper("readd", ".zshrc")
        self.assertFalse(r["ok"])
        self.assertIn("Merge", r["message"])

    def test_commit_push_uses_default_message_and_pushes(self):
        r = self.run_helper("commit-push", "")
        self.assertTrue(r["ok"], r)
        calls = self.calls()
        commit = [c for c in calls if c.startswith("git -- commit -m")]
        self.assertEqual(len(commit), 1)
        self.assertRegex(commit[0], r"Update dot_zshrc")
        self.assertIn("git -- push", calls)


class QmlPlainTextTest(unittest.TestCase):
    """Every Text that shows dynamic data must be PlainText (no rich-text sinks)."""

    # Anything that can carry file contents, paths, git output or messages.
    DYNAMIC = re.compile(r"\b(file|modelData|parts|body|lastError|resultText|git|strings|label|message)\b")

    def test_dynamic_text_is_plain(self):
        src = open(os.path.join(PLUGIN, "Panel.qml")).read()
        lines = src.splitlines()
        problems = []
        for i, line in enumerate(lines):
            if not re.match(r"\s*Text\s*\{", line):
                continue
            depth, j, block = 0, i, []
            while j < len(lines):
                depth += lines[j].count("{") - lines[j].count("}")
                block.append(lines[j])
                if depth <= 0:
                    break
                j += 1
            body = "\n".join(block)
            # The text binding may continue on following lines.
            text_expr = re.findall(r"^\s*text:(.*(?:\n\s+[:?+(].*)*)", body, re.M)
            if any(self.DYNAMIC.search(t) for t in text_expr) and "Text.PlainText" not in body:
                problems.append("Panel.qml:%d %s" % (i + 1, text_expr[0].strip()[:60]))
        self.assertEqual(problems, [])


if __name__ == "__main__":
    unittest.main()
