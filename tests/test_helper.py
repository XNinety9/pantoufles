"""Tests for bin/pantoufles. Run: python3 -I -m unittest discover -s tests"""

import json
import glob
import signal
import os
import re
import stat
import sys
import time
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
if cmd == "status" and os.environ.get("STUB_STATUS_LINES"):
    for i in range(int(os.environ["STUB_STATUS_LINES"])):
        sys.stdout.write("MM .config/generated/file-%06d.conf\\n" % i)
elif cmd == "status":
    flood = int(os.environ.get("STUB_STDERR_MB", "0"))
    for _ in range(flood):
        sys.stderr.write("e" * (1 << 20))
    sys.stderr.flush()
    out("status")
elif cmd == "diff":
    gen = os.environ.get("STUB_DIFF_LINES")
    if gen:
        n = int(gen)
        for path in os.environ["STUB_DIFF_FILES"].split(","):
            sys.stdout.write("diff --git a/%s b/%s\\n--- a/%s\\n+++ b/%s\\n@@ -1 +1,%d @@\\n" % (path, path, path, path, n))
            sys.stdout.write("+%s\\n" % ("x" * 60) * n)
    else:
        out("diff")
elif cmd == "source-path":
    home = os.environ["HOME"]
    targets = args[2:] if args[1:2] == ["--"] else []
    if not targets:
        print(os.path.join(d, "src"))
    for t in sorted(targets):
        rel = os.path.relpath(t, home)
        print(os.path.join(d, "src", "/".join(("dot_" + p[1:]) if p.startswith(".") else p for p in rel.split("/"))))
elif cmd == "managed" and "--include=encrypted" in args and os.environ.get("STUB_ENC_FAIL"):
    sys.exit(1)
elif cmd == "managed":
    if "--include=templates" in args: print(".zshrc")
    if "--include=encrypted" in args: print(os.environ.get("STUB_ENCRYPTED", ".config/new.conf"))
elif cmd == "git" and os.environ.get("STUB_REAL_GIT") and os.environ.get("STUB_AFTER_LSREMOTE") \
        and "ls-remote" in args:
    import subprocess
    code = subprocess.call(["git", "-C", os.environ["STUB_REAL_GIT"]] + args[2:])
    subprocess.check_call(os.environ["STUB_AFTER_LSREMOTE"], shell=True)
    sys.exit(code)
elif cmd == "git" and os.environ.get("STUB_REAL_GIT"):
    os.execvp("git", ["git", "-C", os.environ["STUB_REAL_GIT"]] + args[2:])
elif cmd == "git":
    g = args[2:]
    if g[:1] == ["status"]:
        sep = "\\0" if "-z" in g else "\\n"
        recs = ["# branch.head main", "# branch.upstream origin/main", "# branch.ab +2 -1",
                "1 .M N... 100644 100644 100644 aa bb dot_zshrc", "? dot_new"]
        sys.stdout.write(sep.join(recs) + sep)
    elif g[:2] == ["diff", "--cached"] and "--raw" in g:
        z = "0" * 40
        sys.stdout.write(":100644 100644 %s %s M\\0dot_zshrc\\0" % ("a" * 40, os.environ.get("STUB_BLOB", "b" * 40)))
        sys.stdout.write(":000000 100644 %s %s A\\0dot_new\\0" % (z, "c" * 40))
    elif g[:2] == ["diff", "--cached"]:
        print("dot_zshrc")
        if os.environ.get("STUB_EXTRA_STAGED"): print("private_dot_ssh/private_id_ed25519")
    elif g[:1] == ["write-tree"] or (g[:1] == ["rev-parse"] and g[-1].endswith("^{tree}")):
        print("t" * 40)
    elif g[:1] == ["symbolic-ref"]:
        print("refs/heads/main")
    elif g[:1] == ["config"] and g[1:2] != ["--type=bool"]:
        v = {"branch.main.remote": os.environ.get("STUB_REMOTE", "origin"),
             "branch.main.merge": "refs/heads/main",
             "remote.origin.url": "https://u:secret@example.invalid/dots.git",
             "remote.origin.fetch": "+refs/heads/*:refs/remotes/origin/*"}.get(g[-1], "")
        if not v: sys.exit(1)
        print(v)
    elif g[:2] == ["rev-parse", "--symbolic-full-name"]:
        print("refs/remotes/origin/main")
    elif g[:2] == ["remote", "get-url"]:
        print(os.environ.get("STUB_PUSHURL", "https://u:secret@example.invalid/dots.git"))
    elif g[:2] == ["rev-list", "--count"]:
        print("1")
    elif g[:1] == ["ls-remote"]:
        print("%s\trefs/heads/main" % ("1" * 40))
    elif g[:1] in (["cat-file"], ["merge-base"]):
        pass
    elif g[:2] == ["config", "--type=bool"]:
        print("false")
    elif g[:2] == ["rev-parse", "--is-shallow-repository"]:
        print("false")
    elif g[-1:] == ["refs/remotes/origin/main^{commit}"]:
        print("1" * 40)
    elif g[-1:] in (["HEAD"], ["HEAD^{commit}"]) and g[:1] == ["rev-parse"]:
        print("2" * 40)
    elif g[:1] == ["rev-list"]:
        print("2" * 40)
    elif g[:1] == ["rev-parse"] and "--git-path" in g:
        print(os.path.join(os.environ.get("STUB_GITDIR") or os.path.join(d, "gitdir-none"), g[-1]))
    elif g[:1] == ["rev-parse"]:
        if os.environ.get("STUB_REVPARSE") == "fail":
            sys.stderr.write("fatal: unable to read index\\n"); sys.exit(128)
        if os.environ.get("STUB_REVPARSE") == "norepo":
            sys.stderr.write("fatal: not a git repository (or any parent)\\n"); sys.exit(128)
        print(os.environ.get("STUB_GITDIR") or os.path.join(d, "gitdir-none"))
    elif g[:1] == ["pull"] and os.environ.get("STUB_STASH_CONFLICT"):
        open(os.path.join(os.environ["STUB_GITDIR"], "MERGE_HEAD"), "w").close()
    elif g[:1] == ["pull"] and os.environ.get("STUB_PULL_FAIL"):
        os.makedirs(os.path.join(os.environ["STUB_GITDIR"], "rebase-merge"), exist_ok=True)
        sys.stderr.write("CONFLICT (content): Merge conflict in dot_f\\nchezmoi: git: exit status 1\\n")
        sys.exit(1)
    elif g[:2] == ["rebase", "--abort"]:
        import shutil
        shutil.rmtree(os.path.join(os.environ["STUB_GITDIR"], "rebase-merge"), ignore_errors=True)
elif cmd == "dump-config":
    print('{"merge": {"command": "%s"}}' % os.environ.get("STUB_MERGE", "vimdiff"))
elif cmd == "merge":
    import shutil
    tool = os.environ.get("STUB_MERGE", "vimdiff")
    with open(log, "a") as f: f.write("merge-tool %s\\n" % shutil.which(tool))
elif cmd in ("apply", "re-add", "forget") and os.environ.get("STUB_ACT"):
    # Really act on the files, so undo has something to undo.
    home = os.environ["HOME"]
    for t in args[args.index("--") + 1:]:
        rel = os.path.relpath(t, home)
        src = os.path.join(d, "src", "/".join(("dot_" + p[1:]) if p.startswith(".") else p for p in rel.split("/")))
        if cmd == "apply":
            os.makedirs(os.path.dirname(t), exist_ok=True)
            with open(t, "w") as f: f.write("chezmoi content\\n")
        elif cmd == "re-add":
            os.makedirs(os.path.dirname(src), exist_ok=True)
            with open(t) as i, open(src, "w") as f: f.write(i.read())
            sp = os.path.join(d, "status")
            lines = [l for l in open(sp).read().splitlines(True) if l[3:].strip() != rel]
            with open(sp, "w") as f: f.write("".join(lines))
        else:
            os.remove(src)
elif cmd in ("apply", "re-add", "forget"): pass
"""


class StubCase(unittest.TestCase):
    """A temp HOME with a fake chezmoi on CHEZMOI_PANEL_BIN; no tests here."""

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

    def run_helper(self, *args, raw=False, **extra):
        env = dict(os.environ, HOME=self.home, CHEZMOI_PANEL_BIN=self.stub,
                   STUB_DIR=self.stub_dir, STUB_LOG=self.log,
                   XDG_STATE_HOME=os.path.join(self.home, ".local", "state"), **extra)
        p = subprocess.run(["python3", "-I", HELPER] + list(args), env=env,
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
        if raw:
            return p
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def isolated_path(self, *tools):
        """A PATH holding python3 and the named fake tools, nothing else."""
        bindir = os.path.join(self.tmp.name, "bin")
        os.makedirs(bindir, exist_ok=True)
        os.symlink(sys.executable, os.path.join(bindir, "python3"))
        for t in tools:
            path = os.path.join(bindir, t)
            with open(path, "w") as f:
                f.write("#!/bin/sh\nexit 0\n")
            os.chmod(path, 0o755)
        return bindir

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return f.read().splitlines()


class UndoTest(StubCase):
    def act(self, *args):
        return self.run_helper(*args, STUB_ACT="1")

    def read(self, *parts):
        with open(os.path.join(*parts)) as f:
            return f.read()

    def sets(self):
        d = os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups")
        return sorted(os.listdir(d)) if os.path.isdir(d) else []

    def test_apply_then_undo_puts_the_local_file_back(self):
        path = os.path.join(self.home, ".config", "app.conf")
        os.chmod(path, 0o640)
        r = self.act("apply", ".config/app.conf")
        self.assertTrue(r["ok"], r)
        self.assertRegex(r["undo"], r"^\d{8}-\d{6}-\d{6}$")
        self.assertEqual(self.read(path), "chezmoi content\n")
        u = self.act("undo", r["undo"])
        self.assertTrue(u["ok"], u)
        self.assertIn("changed on this machine", u["message"])
        self.assertNotIn("undo", u)
        self.assertEqual(self.read(path), "local content\n")
        self.assertEqual(stat.S_IMODE(os.lstat(path).st_mode), 0o640)
        # What the undo replaced was backed up in a set of its own.
        self.assertEqual(len(self.sets()), 2)
        self.assertEqual(self.read(self.home, ".local", "state", "x99.pantoufles", "backups",
                                   self.sets()[-1], ".config", "app.conf"), "chezmoi content\n")
        again = self.act("undo", r["undo"])
        self.assertFalse(again["ok"])
        self.assertIn("already undone", again["message"])

    def test_undo_refuses_a_file_changed_since(self):
        path = os.path.join(self.home, ".config", "app.conf")
        r = self.act("apply", ".config/app.conf")
        with open(path, "w") as f:
            f.write("edited after the apply\n")
        u = self.act("undo", r["undo"])
        self.assertFalse(u["ok"])
        self.assertIn("changed since", u["message"])
        self.assertEqual(self.read(path), "edited after the apply\n")
        self.assertEqual(len(self.sets()), 1)

    def test_undo_of_a_created_file_removes_it(self):
        path = os.path.join(self.home, ".config", "new.conf")
        r = self.act("apply", ".config/new.conf")
        self.assertTrue(os.path.exists(path))
        u = self.act("undo", r["undo"])
        self.assertTrue(u["ok"], u)
        self.assertFalse(os.path.lexists(path))

    def test_undo_never_writes_through_a_swapped_in_link(self):
        r = self.act("apply", ".config/app.conf")
        elsewhere = os.path.join(self.tmp.name, "elsewhere")
        os.rename(os.path.join(self.home, ".config"), elsewhere)
        os.symlink(elsewhere, os.path.join(self.home, ".config"))
        u = self.act("undo", r["undo"])
        self.assertFalse(u["ok"])
        self.assertEqual(self.read(elsewhere, "app.conf"), "chezmoi content\n")

    def test_keep_mine_then_undo_puts_the_source_back(self):
        src = os.path.join(self.stub_dir, "src", "dot_config", "app.conf")
        os.makedirs(os.path.dirname(src))
        with open(src, "w") as f:
            f.write("source before\n")
        r = self.act("readd", ".config/app.conf")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.read(src), "local content\n")
        u = self.act("undo", r["undo"])
        self.assertTrue(u["ok"], u)
        self.assertEqual(self.read(src), "source before\n")
        self.assertEqual(self.read(self.home, ".local", "state", "x99.pantoufles", "backups", self.sets()[-1],
                                   "chezmoi-source", "dot_config", "app.conf"), "local content\n")

    def test_apply_all_is_undone_as_a_whole(self):
        r = self.act("apply-all")
        self.assertTrue(r["ok"], r)
        for rel in (".config/app.conf", ".config/new.conf", ".zshrc"):
            self.assertEqual(self.read(self.home, rel), "chezmoi content\n")
        u = self.act("undo", r["undo"])
        self.assertTrue(u["ok"], u)
        self.assertIn("them", u["message"])
        self.assertEqual(self.read(self.home, ".config", "app.conf"), "local content\n")
        self.assertFalse(os.path.lexists(os.path.join(self.home, ".config", "new.conf")))
        self.assertFalse(os.path.lexists(os.path.join(self.home, ".zshrc")))

    def test_directories_get_no_undo(self):
        with open(os.path.join(self.stub_dir, "status"), "w") as f:
            f.write("MM .config\n")
        r = self.run_helper("apply", ".config")
        self.assertTrue(r["ok"], r)
        self.assertNotIn("undo", r)

    def undo_in_process(self, stamp, during_backup):
        """undo(stamp) in this process, with `during_backup` run right after
        undo has checked every target and backed it up."""
        h = load_helper()
        h.HOME = self.home
        h.STATE_BASE = os.path.join(self.home, ".local", "state")
        h.require_idle_repo = lambda: None
        real_backup = h.backup

        def racing_backup(*a, **k):
            r = real_backup(*a, **k)
            during_backup()
            return r
        h.backup = racing_backup
        return h.undo(stamp)

    def test_undo_stops_if_a_file_is_written_during_its_backup(self):
        path = os.path.join(self.home, ".config", "app.conf")
        r = self.act("apply", ".config/app.conf")

        def edit():
            with open(path, "w") as f:
                f.write("newer, from an editor\n")
        with self.assertRaisesRegex(RuntimeError, "changed during the undo"):
            self.undo_in_process(r["undo"], edit)
        self.assertEqual(self.read(path), "newer, from an editor\n")
        self.assertEqual(os.listdir(os.path.dirname(path)), ["app.conf"])   # no temp left
        # Not marked undone: the set stays usable.
        sdir = os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups", r["undo"])
        self.assertFalse(os.path.lexists(os.path.join(sdir, "undone")))

    def test_undo_stops_if_a_file_is_replaced_by_the_same_content(self):
        # Content alone isn't the check: another entry with equal bytes
        # (a sync tool's rename) also stops it.
        path = os.path.join(self.home, ".config", "app.conf")
        r = self.act("apply", ".config/app.conf")

        def swap():
            tmp = path + ".sync"
            with open(path) as f, open(tmp, "w") as g:
                g.write(f.read())
            os.rename(tmp, path)
        with self.assertRaisesRegex(RuntimeError, "changed during the undo"):
            self.undo_in_process(r["undo"], swap)
        self.assertEqual(self.read(path), "chezmoi content\n")

    def test_undo_never_replaces_a_file_that_appeared_during_it(self):
        # forget removed the file; something writes it again meanwhile.
        path = os.path.join(self.home, ".config", "new.conf")
        r = self.act("apply", ".config/new.conf")
        self.assertTrue(r["ok"], r)

        def recreate():
            os.unlink(path)
            with open(path, "w") as f:
                f.write("recreated\n")
        with self.assertRaisesRegex(RuntimeError, "changed during the undo"):
            self.undo_in_process(r["undo"], recreate)
        self.assertEqual(self.read(path), "recreated\n")

    def test_undo_in_process_succeeds_when_nothing_races(self):
        path = os.path.join(self.home, ".config", "app.conf")
        r = self.act("apply", ".config/app.conf")
        ok, msg = self.undo_in_process(r["undo"], lambda: None)
        self.assertTrue(ok)
        self.assertEqual(self.read(path), "local content\n")

    def test_undo_rejects_bad_set_names_and_missing_journals(self):
        for bad in ["../x", "", "20260101-000000-000000/..", "nope"]:
            self.assertFalse(self.act("undo", bad)["ok"], bad)
        self.assertIn("gone", self.act("undo", "20260101-000000-000000")["message"])


class HelperTest(StubCase):
    # ---- merge / edit in a terminal

    def test_merge_shims_vimdiff_with_nvim_when_missing(self):
        p = self.run_helper("term", "merge", ".config/app.conf", raw=True, PATH=self.isolated_path("nvim"))
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertIn("merge -- %s/.config/app.conf" % self.home, self.calls())
        shim = os.path.join(self.home, ".local", "state", "x99.pantoufles", "shims", "vimdiff")
        self.assertIn("merge-tool %s" % shim, self.calls())
        with open(shim) as f:
            self.assertIn('exec nvim -d "$@"', f.read())
        self.assertIn("nvim -d", p.stdout)

    def test_merge_keeps_a_configured_tool(self):
        p = self.run_helper("term", "merge", ".config/app.conf", raw=True,
                            PATH=self.isolated_path("meld"), STUB_MERGE="meld")
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertIn("merge-tool %s" % os.path.join(self.tmp.name, "bin", "meld"), self.calls())

    def test_merge_explains_a_missing_tool_instead_of_vanishing(self):
        p = self.run_helper("term", "merge", ".config/app.conf", raw=True, PATH=self.isolated_path())
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("merge tool 'vimdiff' not found", p.stdout)
        self.assertFalse(any(c.startswith("merge") for c in self.calls()))

    def test_merge_rejects_unknown_and_missing_files(self):
        for bad in ["../etc/passwd", ".bashrc", ".config/new.conf"]:
            p = self.run_helper("term", "merge", bad, raw=True, PATH=self.isolated_path("nvim") if bad == "../etc/passwd" else os.environ["PATH"])
            self.assertNotEqual(p.returncode, 0, bad)
        self.assertFalse(any(c.startswith("merge") for c in self.calls()))

    def test_edit_runs_chezmoi_edit(self):
        p = self.run_helper("term", "edit", ".zshrc", raw=True)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertIn("edit -- %s/.zshrc" % self.home, self.calls())


    def test_snapshot_shapes_files_and_git(self):
        d = self.run_helper("snapshot")
        self.assertTrue(d["ok"])
        files = {f["path"]: f for f in d["files"]}
        self.assertEqual(set(files), {".config/app.conf", ".config/new.conf", ".zshrc"})
        app = files[".config/app.conf"]
        self.assertEqual(app["kind"], "modified")
        self.assertFalse(app["encrypted"])
        self.assertTrue(files[".config/new.conf"]["encrypted"])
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
        self.assertIn("apply --force --recursive=false -- %s/.config/app.conf" % self.home, self.calls())
        backups = os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups")
        sets = os.listdir(backups)
        self.assertEqual(len(sets), 1)
        with open(os.path.join(backups, sets[0], ".config", "app.conf")) as f:
            self.assertEqual(f.read(), "local content\n")

    def stages(self, p):
        out = []
        for line in p.stderr.splitlines():
            if line.startswith("@progress "):
                out.append(json.loads(line[len("@progress "):]))
        return out

    def test_actions_report_their_stages_on_stderr(self):
        p = self.run_helper("apply", ".config/app.conf", raw=True)
        self.assertTrue(json.loads(p.stdout)["ok"])
        self.assertEqual(self.stages(p), [{"stage": "backup", "n": 1}, {"stage": "apply"}])
        g = self.run_helper("snapshot")["git"]
        p = self.run_helper("commit-push", g["fingerprint"], "", g["push"]["token"], raw=True)
        self.assertTrue(json.loads(p.stdout)["ok"], p.stdout)
        self.assertEqual([s["stage"] for s in self.stages(p)], ["check", "commit", "contact", "push"])
        # stdout stays the single JSON result line.
        self.assertEqual(len(p.stdout.strip().splitlines()), 1)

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
        g = self.run_helper("snapshot")["git"]
        self.assertEqual((g["push"]["remote"], g["push"]["branch"]), ("origin", "main"))
        self.assertNotIn("secret", g["push"]["url"])
        r = self.run_helper("commit-push", g["fingerprint"], "", g["push"]["token"])
        self.assertTrue(r["ok"], r)
        calls = self.calls()
        commit = [c for c in calls if c.startswith("git -- commit -q -m")]
        self.assertEqual(len(commit), 1)
        self.assertRegex(commit[0], r"Update dot_zshrc")
        self.assertIn("git -- push --no-follow-tags --recurse-submodules=no -- "
                      "https://u:secret@example.invalid/dots.git %s:refs/heads/main" % ("2" * 40), calls)
        self.assertFalse(any("force" in c for c in calls))

    def test_push_never_uses_a_local_upstream(self):
        g = self.run_helper("snapshot", STUB_REMOTE=".")["git"]
        self.assertIn("error", g["push"])
        r = self.run_helper("commit-push", g["fingerprint"], "", "", STUB_REMOTE=".")
        self.assertFalse(r["ok"])
        self.assertFalse(any(c.startswith("git -- push") for c in self.calls()))

    def test_changed_push_url_refuses_before_committing(self):
        g = self.run_helper("snapshot")["git"]
        r = self.run_helper("commit-push", g["fingerprint"], "", g["push"]["token"],
                            STUB_PUSHURL="https://example.invalid/elsewhere.git")
        self.assertFalse(r["ok"])
        self.assertIn("destination changed", r["message"])
        self.assertFalse(any(c.startswith("git -- commit") or c.startswith("git -- push") for c in self.calls()))


class BudgetTest(StubCase):
    """Memory: captures, diff shaping and the snapshot are all bounded."""

    def write_status(self, paths):
        with open(os.path.join(self.stub_dir, "status"), "w") as f:
            f.write("".join("MM %s\n" % p for p in paths))

    def test_large_diff_keeps_only_the_shown_rows(self):
        self.write_status([".config/app.conf"])
        d = self.run_helper("snapshot", "400", STUB_DIFF_LINES="50000", STUB_DIFF_FILES=".config/app.conf")
        f = d["files"][0]
        self.assertEqual(len(f["diff"]), 400)
        self.assertTrue(f["truncated"])
        self.assertEqual(f["added"], 50000)
        self.assertEqual(f["hiddenLines"], 50001 - 400)
        self.assertFalse(f["cut"])

    def test_diff_capture_stops_at_its_limit(self):
        # ~9 MiB of diff for the first file; the second never gets read.
        self.write_status([".a", ".b"])
        start = time.monotonic()
        p = self.run_helper("snapshot", raw=True, STUB_DIFF_LINES="150000", STUB_DIFF_FILES=".a,.b")
        self.assertLess(time.monotonic() - start, 20)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertLess(len(p.stdout.encode()), 3 << 20)
        files = {f["path"]: f for f in json.loads(p.stdout)["files"]}
        self.assertTrue(files[".a"]["cut"])
        self.assertTrue(files[".b"]["cut"])
        self.assertEqual(files[".b"]["diff"], [])

    def test_total_row_budget_across_files(self):
        paths = [".f%02d" % i for i in range(20)]
        self.write_status(paths)
        d = self.run_helper("snapshot", "400", STUB_DIFF_LINES="500", STUB_DIFF_FILES=",".join(paths))
        self.assertLessEqual(sum(len(f["diff"]) for f in d["files"]), 4000)
        self.assertTrue(all(f["truncated"] for f in d["files"]))

    def test_stderr_flood_neither_blocks_nor_grows(self):
        d = self.run_helper("snapshot", STUB_STDERR_MB="5")
        self.assertTrue(d["ok"])
        self.assertEqual(len(d["files"]), 3)

    def test_fit_output_drops_largest_diffs(self):
        helper = load_helper()
        row = {"t": "a", "s": "x" * 400}
        result = {"files": [dict(helper.empty_shape(), path="f%d" % i, diff=[row] * 1000) for i in range(10)]}
        data = helper.fit_output(result, limit=1 << 20)
        self.assertLessEqual(len(data.encode()), 1 << 20)
        self.assertTrue(any(f["cut"] for f in json.loads(data)["files"]))


class BackupSafetyTest(StubCase):
    """Backups hold private dotfiles: private tree, no symlinks, ours only."""

    def state(self, *parts):
        return os.path.join(self.home, ".local", "state", *parts)

    def outside(self):
        d = os.path.join(self.tmp.name, "outside")
        os.makedirs(d, exist_ok=True)
        return d

    def assert_refused(self, r):
        self.assertFalse(r["ok"], r)
        self.assertFalse(any(c.startswith("apply") for c in self.calls()), "applied without a backup")

    def test_backup_tree_and_files_are_private(self):
        self.assertTrue(self.run_helper("apply", ".config/app.conf")["ok"])
        for d in [self.state("x99.pantoufles"), self.state("x99.pantoufles", "backups")]:
            self.assertEqual(stat.S_IMODE(os.stat(d).st_mode), 0o700, d)
        (stamp,) = os.listdir(self.state("x99.pantoufles", "backups"))
        root = self.state("x99.pantoufles", "backups", stamp)
        self.assertEqual(stat.S_IMODE(os.stat(root).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(root, ".config")).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(root, ".config", "app.conf")).st_mode), 0o600)

    def test_existing_loose_dirs_are_tightened(self):
        os.makedirs(self.state("x99.pantoufles", "backups"))
        os.chmod(self.state("x99.pantoufles"), 0o755)
        os.chmod(self.state("x99.pantoufles", "backups"), 0o777)
        self.assertTrue(self.run_helper("apply", ".config/app.conf")["ok"])
        self.assertEqual(stat.S_IMODE(os.stat(self.state("x99.pantoufles")).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(self.state("x99.pantoufles", "backups")).st_mode), 0o700)

    def test_refuses_symlinked_state_dir(self):
        os.makedirs(self.state())
        os.symlink(self.outside(), self.state("x99.pantoufles"))
        self.assert_refused(self.run_helper("apply", ".config/app.conf"))
        self.assertEqual(os.listdir(self.outside()), [])

    def test_refuses_symlinked_backups_dir(self):
        os.makedirs(self.state("x99.pantoufles"))
        os.symlink(self.outside(), self.state("x99.pantoufles", "backups"))
        self.assert_refused(self.run_helper("apply", ".config/app.conf"))
        self.assertEqual(os.listdir(self.outside()), [])

    def test_refuses_a_state_base_others_can_write(self):
        os.makedirs(self.state())
        os.chmod(self.state(), 0o777)
        self.assert_refused(self.run_helper("apply", ".config/app.conf"))

    def test_symlinked_dotfile_is_backed_up_as_a_link(self):
        target = os.path.join(self.outside(), "secret")
        with open(target, "w") as f:
            f.write("not copied")
        os.remove(os.path.join(self.home, ".config", "app.conf"))
        os.symlink(target, os.path.join(self.home, ".config", "app.conf"))
        self.assertTrue(self.run_helper("apply", ".config/app.conf")["ok"])
        (stamp,) = os.listdir(self.state("x99.pantoufles", "backups"))
        saved = self.state("x99.pantoufles", "backups", stamp, ".config", "app.conf")
        self.assertTrue(os.path.islink(saved))
        self.assertEqual(os.readlink(saved), target)

    def test_prune_keeps_twenty_and_never_follows_links(self):
        backups = self.state("x99.pantoufles", "backups")
        os.makedirs(backups)
        for i in range(25):
            os.mkdir(os.path.join(backups, "20200101-0000%02d-000000" % i))
        keep = os.path.join(self.outside(), "keep")
        with open(keep, "w") as f:
            f.write("x")
        os.symlink(self.outside(), os.path.join(backups, "19990101-000000-000000"))
        self.assertTrue(self.run_helper("apply", ".config/app.conf")["ok"])
        real = [n for n in os.listdir(backups) if not os.path.islink(os.path.join(backups, n))]
        self.assertEqual(len(real), 20)
        self.assertTrue(os.path.exists(keep))

    def test_open_backups_creates_the_private_tree(self):
        bindir = self.isolated_path()
        marker = os.path.join(self.tmp.name, "opened")
        fake = os.path.join(bindir, "uwsm-app")
        with open(fake, "w") as f:
            f.write('#!/bin/sh\necho "$@" > %s\n' % marker)
        os.chmod(fake, 0o755)
        r = self.run_helper("open-backups", PATH=bindir)
        self.assertTrue(r["ok"], r)
        self.assertEqual(stat.S_IMODE(os.stat(self.state("x99.pantoufles", "backups")).st_mode), 0o700)
        for _ in range(50):
            if os.path.exists(marker):
                break
            time.sleep(0.1)
        with open(marker) as f:
            self.assertIn("xdg-open %s" % self.state("x99.pantoufles", "backups"), f.read())


class AuditTest(StubCase):
    """Second review round: deadlines, short writes, partial backups, and
    the issues found auditing the rest of the helper."""

    def helper(self):
        h = load_helper()
        h.HOME = self.home
        h.STATE_BASE = os.path.join(self.home, ".local", "state")
        h.STATE_DIR = os.path.join(h.STATE_BASE, h.PLUGIN_ID)
        h.BACKUP_DIR = os.path.join(h.STATE_DIR, "backups")
        return h

    def backups(self):
        d = os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups")
        return sorted(os.listdir(d)) if os.path.isdir(d) else []

    # ---- process deadline

    def test_child_that_closes_its_pipes_cannot_outlive_the_deadline(self):
        h = self.helper()
        pidfile = os.path.join(self.tmp.name, "grandchild")
        script = 'sleep 60 & echo $! > %s; exec >&- 2>&-; sleep 60' % pidfile
        start = time.monotonic()
        code, out, err, cut = h.capture(["sh", "-c", script], timeout=1)
        self.assertLess(time.monotonic() - start, 1 + h.KILL_GRACE)
        self.assertEqual(code, 124)
        self.assertIn("timed out", err)
        with open(pidfile) as f:
            pid = int(f.read())
        for _ in range(50):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                break
            time.sleep(0.05)
        else:
            self.fail("grandchild %d survived the timeout" % pid)

    def test_command_budget_caps_a_chain_of_calls(self):
        h = self.helper()
        h._deadline = time.monotonic() + 0.5
        start = time.monotonic()
        h.capture(["sleep", "5"], timeout=60)
        code, _, err, _ = h.capture(["sleep", "5"], timeout=60)
        self.assertLess(time.monotonic() - start, 0.5 + h.KILL_GRACE)
        self.assertEqual(code, 124)

    # ---- backup integrity

    def test_short_writes_still_produce_a_complete_backup(self):
        h = self.helper()
        data = os.urandom(200000)
        with open(os.path.join(self.home, ".config", "app.conf"), "wb") as f:
            f.write(data)
        real_write = os.write
        h.os.write = lambda fd, b: real_write(fd, bytes(b[:7]))  # tiny partial writes
        try:
            h.backup([".config/app.conf"])
        finally:
            h.os.write = real_write
        (stamp,) = self.backups()
        with open(os.path.join(h.BACKUP_DIR, stamp, ".config", "app.conf"), "rb") as f:
            self.assertEqual(f.read(), data)

    def test_failed_write_removes_the_partial_set_and_blocks_apply(self):
        h = self.helper()
        calls = []
        h.require_target = lambda p: {"path": p, "local": "M", "apply": "M"}
        h.cz = lambda *a, **k: calls.append(a) or (0, "", "")
        real_write = os.write
        def full_disk(fd, b):
            raise OSError(28, "No space left on device")
        h.os.write = full_disk
        try:
            with self.assertRaises(h.BackupError):
                h.action(["apply", ".config/app.conf"])
        finally:
            h.os.write = real_write
        self.assertEqual(calls, [], "applied after a failed backup")
        self.assertEqual(self.backups(), [])

    def test_zero_byte_write_is_an_error(self):
        h = self.helper()
        real_write = os.write
        h.os.write = lambda fd, b: 0
        try:
            with self.assertRaises(h.BackupError):
                h.backup([".config/app.conf"])
        finally:
            h.os.write = real_write
        self.assertEqual(self.backups(), [])

    def test_oversized_backup_is_refused_before_copying(self):
        h = self.helper()
        h.BACKUP_MAX_BYTES = 4
        with self.assertRaises(h.BackupError):
            h.backup([".config/app.conf"])
        self.assertEqual(self.backups(), [])

    def test_source_swapped_for_a_fifo_does_not_hang(self):
        h = self.helper()
        src = os.path.join(self.home, ".config", "app.conf")
        st = os.lstat(src)
        os.remove(src)
        os.mkfifo(src)
        out = os.open(self.tmp.name, os.O_RDONLY | os.O_DIRECTORY)
        sdir = os.open(os.path.dirname(src), os.O_RDONLY | os.O_DIRECTORY)
        try:
            start = time.monotonic()
            with self.assertRaises(h.BackupError):
                h.copy_regular(sdir, "app.conf", st, out)
            self.assertLess(time.monotonic() - start, 2)
        finally:
            os.close(out)
            os.close(sdir)

    # ---- found in the audit

    def test_apply_all_refuses_a_status_it_could_not_read_in_full(self):
        r = self.run_helper("apply-all", STUB_STATUS_LINES="40000")
        self.assertFalse(r["ok"])
        self.assertIn("more output", r["message"])
        self.assertFalse(any(c.startswith("apply") for c in self.calls()))

    def test_single_readd_is_not_recursive(self):
        self.run_helper("readd", ".config/app.conf")
        self.assertIn("re-add --recursive=false -- %s/.config/app.conf" % self.home, self.calls())

    def test_parse_raw_rejects_malformed_output(self):
        h = self.helper()
        with self.assertRaises(RuntimeError):
            h.parse_raw(":100644 100644 aa\0dot_a\0")
        self.assertEqual(h.parse_raw(":100644 100644 %s %s M\0dot a\0" % ("a" * 40, "b" * 40)),
                         [("M", "100644", "b" * 40, "dot a")])

    def test_quoted_diff_names_are_skipped(self):
        h = self.helper()
        self.assertEqual(h.diff_path('diff --git "a/caf\\303\\251" "b/caf\\303\\251"'), "")

    def test_commit_message_is_bounded(self):
        fp = self.run_helper("snapshot")["git"]["fingerprint"]
        self.run_helper("commit-push", fp, "x" * 10000)
        (commit,) = [c for c in self.calls() if c.startswith("git -- commit -q -m")]
        self.assertLessEqual(len(commit), len("git -- commit -q -m ") + 2000)


class DirectoryBackupTest(StubCase):
    """Third review round: chezmoi can remove a directory recursively or
    replace it by another type, so a directory is backed up whole."""

    def helper(self):
        return AuditTest.helper(self)

    def make_tree(self):
        root = os.path.join(self.home, ".config", "tool")
        os.makedirs(os.path.join(root, "sub", "deeper"))
        with open(os.path.join(root, "a.conf"), "w") as f:
            f.write("alpha")
        with open(os.path.join(root, "sub", "deeper", "b.conf"), "wb") as f:
            f.write(os.urandom(5000))
        os.symlink("/etc/passwd", os.path.join(root, "sub", "link"))
        os.mkfifo(os.path.join(root, "pipe"))
        return root

    def set_root(self, h, stamp):
        return os.path.join(h.BACKUP_DIR, stamp, ".config", "tool")

    def test_directory_is_backed_up_with_its_whole_content(self):
        h = self.helper()
        root = self.make_tree()
        h.backup([".config/tool"])
        (stamp,) = AuditTest.backups(self)
        copy = self.set_root(h, stamp)
        with open(os.path.join(copy, "a.conf")) as f:
            self.assertEqual(f.read(), "alpha")
        with open(os.path.join(root, "sub", "deeper", "b.conf"), "rb") as a, \
             open(os.path.join(copy, "sub", "deeper", "b.conf"), "rb") as b:
            self.assertEqual(a.read(), b.read())
        self.assertEqual(os.readlink(os.path.join(copy, "sub", "link")), "/etc/passwd")
        self.assertFalse(os.path.lexists(os.path.join(copy, "pipe")))
        for d, dirs, files in os.walk(copy):
            self.assertEqual(stat.S_IMODE(os.stat(d).st_mode), 0o700)
            for name in files:
                st = os.lstat(os.path.join(d, name))
                if not stat.S_ISLNK(st.st_mode):
                    self.assertEqual(stat.S_IMODE(st.st_mode), 0o600)

    def test_symlinked_directory_inside_the_tree_is_not_followed(self):
        h = self.helper()
        root = self.make_tree()
        outside = os.path.join(self.tmp.name, "outside")
        os.makedirs(outside)
        with open(os.path.join(outside, "secret"), "w") as f:
            f.write("x")
        os.symlink(outside, os.path.join(root, "elsewhere"))
        h.backup([".config/tool"])
        (stamp,) = AuditTest.backups(self)
        link = os.path.join(self.set_root(h, stamp), "elsewhere")
        self.assertTrue(os.path.islink(link))
        self.assertEqual(os.readlink(link), outside)

    def test_apply_on_a_directory_too_large_to_back_up_is_refused(self):
        h = self.helper()
        self.make_tree()
        h.BACKUP_MAX_BYTES = 1000
        calls = []
        h.require_target = lambda p: {"path": p, "local": " ", "apply": "D"}
        h.cz = lambda *a, **k: calls.append(a) or (0, "", "")
        with self.assertRaises(h.BackupError):
            h.action(["apply", ".config/tool"])
        self.assertEqual(calls, [])
        self.assertEqual(AuditTest.backups(self), [])

    def test_entry_and_depth_limits_refuse_the_apply(self):
        h = self.helper()
        self.make_tree()
        h.BACKUP_MAX_ENTRIES = 3
        with self.assertRaises(h.BackupError):
            h.backup([".config/tool"])
        h = self.helper()
        h.BACKUP_MAX_DEPTH = 1
        with self.assertRaises(h.BackupError):
            h.backup([".config/tool"])
        self.assertEqual(AuditTest.backups(self), [])

    def test_apply_backs_up_the_directory_before_applying(self):
        h = self.helper()
        self.make_tree()
        order = []
        real = h.backup
        h.backup = lambda paths, **k: order.append(("backup", paths)) or real(paths, **k)
        h.require_target = lambda p: {"path": p, "local": " ", "apply": "M"}
        h.cz = lambda *a, **k: order.append(("cz",) + a) or (0, "", "")
        h.action(["apply", ".config/tool"])
        self.assertEqual(order[0], ("backup", [".config/tool"]))
        self.assertEqual(order[1][:2], ("cz", "apply"))
        (stamp,) = AuditTest.backups(self)
        self.assertTrue(os.path.isfile(os.path.join(self.set_root(h, stamp), "a.conf")))

    def test_non_directory_ancestor_is_backed_up_too(self):
        h = self.helper()
        with open(os.path.join(self.home, ".config", "blocker"), "w") as f:
            f.write("I am a file")
        self.assertEqual(h.backup_roots([".config/blocker/inner.conf"]), [".config/blocker"])

    def test_nested_roots_are_copied_once(self):
        h = self.helper()
        self.make_tree()
        self.assertEqual(h.backup_roots([".config/tool/a.conf", ".config/tool"]), [".config/tool"])
        h.backup([".config/tool/a.conf", ".config/tool"])
        self.assertEqual(len(AuditTest.backups(self)), 1)

    def test_apply_all_backs_up_every_listed_entry_except_scripts(self):
        h = self.helper()
        self.make_tree()
        seen = []
        h.current_entries = lambda **k: {
            ".config/tool": {"path": ".config/tool", "local": " ", "apply": "D"},
            ".config/app.conf": {"path": ".config/app.conf", "local": "M", "apply": "A"},
            "run_once.sh": {"path": "run_once.sh", "local": " ", "apply": "R"},
        }
        h.backup = lambda paths, **k: seen.extend(paths) or ""
        h.cz = lambda *a, **k: (0, "", "")
        h.action(["apply-all"])
        self.assertEqual(sorted(seen), [".config/app.conf", ".config/tool"])


class ApplyAllScopeTest(StubCase):
    """Fourth review round: Apply all must not act on anything the status
    didn't account for."""

    def set_status(self, text):
        with open(os.path.join(self.stub_dir, "status"), "w") as f:
            f.write(text)

    def applied(self):
        return [c for c in self.calls() if c.startswith("apply")]

    def test_apply_all_applies_exactly_the_listed_targets(self):
        self.run_helper("apply-all")
        (call,) = self.applied()
        self.assertTrue(call.startswith("apply --force --recursive=false -- "), call)
        targets = call.split(" -- ", 1)[1].split(" ")
        listed = [l[3:] for l in STATUS.splitlines() if l.strip()]
        self.assertEqual(targets, [os.path.join(self.home, p) for p in listed])

    def test_overlong_path_refuses_apply_all(self):
        self.set_status(STATUS + " D .config/" + "x" * 1100 + "\n")
        r = self.run_helper("apply-all")
        self.assertFalse(r["ok"])
        self.assertIn("can't handle", r["message"])
        self.assertEqual(self.applied(), [])

    def test_malformed_line_refuses_apply_all(self):
        self.set_status(STATUS + "garbage\n")
        r = self.run_helper("apply-all")
        self.assertFalse(r["ok"])
        self.assertEqual(self.applied(), [])

    def test_control_character_in_path_refuses_apply_all(self):
        self.set_status(STATUS + " M .config/we\x1bird\n")
        r = self.run_helper("apply-all")
        self.assertFalse(r["ok"])
        self.assertEqual(self.applied(), [])

    def test_single_apply_still_works_next_to_an_unreadable_entry(self):
        self.set_status(STATUS + " D .config/" + "x" * 1100 + "\n")
        r = self.run_helper("apply", ".config/app.conf")
        self.assertTrue(r["ok"], r)

    def test_nothing_to_apply(self):
        self.set_status("")
        r = self.run_helper("apply-all")
        self.assertTrue(r["ok"])
        self.assertEqual(self.applied(), [])


class ReviewRound5Test(StubCase):
    """Local adversarial review before resubmitting: every path that
    changes files is either backed up, exact, or refused."""

    def set_status(self, text):
        with open(os.path.join(self.stub_dir, "status"), "w") as f:
            f.write(text)

    def src(self, rel, text="source\n"):
        path = os.path.join(self.stub_dir, "src", rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)
        return path

    def backups(self):
        return AuditTest.backups(self)

    def backup_file(self, rel):
        (stamp,) = self.backups()
        return os.path.join(self.home, ".local", "state", "x99.pantoufles", "backups", stamp, rel)

    def gitdir(self):
        g = os.path.join(self.tmp.name, "gitdir")
        os.makedirs(g, exist_ok=True)
        return g

    # ---- symlinked parent
    def test_single_apply_refuses_a_symlinked_parent(self):
        real = os.path.join(self.home, "real")
        os.makedirs(real)
        with open(os.path.join(real, "foo"), "w") as f:
            f.write("old")
        os.symlink(real, os.path.join(self.home, ".cfg"))
        self.set_status(" M .cfg\n M .cfg/foo\n")
        r = self.run_helper("apply", ".cfg/foo")
        self.assertFalse(r["ok"])
        self.assertIn("link", r["message"])
        self.assertFalse(any(c.startswith("apply") for c in self.calls()))

    # ---- keep mine
    def test_keep_mine_refuses_a_file_changed_only_in_chezmoi(self):
        r = self.run_helper("readd", ".zshrc")  # status " M"
        self.assertFalse(r["ok"])
        self.assertIn("only changed in chezmoi", r["message"])
        self.assertFalse(any(c.startswith("re-add") for c in self.calls()))

    def test_keep_mine_backs_up_the_source_first(self):
        self.src("dot_config/app.conf", "uncommitted source edit\n")
        # (the stub's re-add leaves the status unchanged, so the helper
        # reports a skipped template; what matters here is the order)
        self.run_helper("readd", ".config/app.conf")
        with open(self.backup_file("chezmoi-source/dot_config/app.conf")) as f:
            self.assertEqual(f.read(), "uncommitted source edit\n")
        self.assertIn("re-add --recursive=false -- %s/.config/app.conf" % self.home, self.calls())

    def test_keep_all_mine_passes_only_locally_changed_files(self):
        self.set_status("MM .config/app.conf\n M .zshrc\n A .config/new.conf\nM  .bashrc\n R run.sh\n")
        self.src("dot_config/app.conf")
        r = self.run_helper("readd-all")
        self.assertTrue(r["ok"], r)
        (call,) = [c for c in self.calls() if c.startswith("re-add")]
        self.assertEqual(call, "re-add --recursive=false -- %s/.config/app.conf %s/.bashrc" % (self.home, self.home))
        self.assertIn("left alone", r["message"])
        self.assertTrue(os.path.isfile(self.backup_file("chezmoi-source/dot_config/app.conf")))

    def test_keep_all_mine_refuses_an_unreadable_status(self):
        self.set_status("MM .config/app.conf\n" + "MM .x/" + "y" * 1100 + "\n")
        r = self.run_helper("readd-all")
        self.assertFalse(r["ok"])
        self.assertFalse(any(c.startswith("re-add") for c in self.calls()))

    # ---- forget
    def test_forget_only_for_missing_files(self):
        r = self.run_helper("forget", ".config/app.conf")  # MM
        self.assertFalse(r["ok"])
        self.assertFalse(any(c.startswith("forget") for c in self.calls()))

    def test_forget_backs_up_the_source_file(self):
        self.src("dot_config/new.conf", "keep me\n")
        r = self.run_helper("forget", ".config/new.conf")
        self.assertTrue(r["ok"], r)
        with open(self.backup_file("chezmoi-source/dot_config/new.conf")) as f:
            self.assertEqual(f.read(), "keep me\n")

    def test_forget_refuses_a_source_directory(self):
        os.makedirs(os.path.join(self.stub_dir, "src", "dot_config", "new.conf"))
        r = self.run_helper("forget", ".config/new.conf")
        self.assertFalse(r["ok"])
        self.assertFalse(any(c.startswith("forget") for c in self.calls()))

    # ---- scripts
    def test_apply_all_never_runs_scripts(self):
        self.set_status("MM .config/app.conf\n R run_hello.sh\n")
        r = self.run_helper("apply-all")
        self.assertTrue(r["ok"], r)
        (call,) = [c for c in self.calls() if c.startswith("apply")]
        self.assertNotIn("run_hello.sh", call)
        self.assertIn("script", r["message"])

    # ---- repo state
    def test_failed_pull_is_undone_and_explained(self):
        g = self.gitdir()
        r = self.run_helper("pull", STUB_PULL_FAIL="1", STUB_GITDIR=g)
        self.assertFalse(r["ok"])
        self.assertIn("CONFLICT", r["message"])
        self.assertIn("pull undone", r["message"])
        self.assertIn("git -- rebase --abort", self.calls())
        self.assertFalse(os.path.exists(os.path.join(g, "rebase-merge")))

    def test_actions_refuse_while_the_repo_is_mid_merge(self):
        g = self.gitdir()
        open(os.path.join(g, "MERGE_HEAD"), "w").close()
        fp = self.run_helper("snapshot", STUB_GITDIR=g)["git"]["fingerprint"]
        for args in (("apply", ".config/app.conf"), ("apply-all",), ("readd", ".config/app.conf"),
                     ("readd-all",), ("commit-push", fp, "")):
            r = self.run_helper(*args, STUB_GITDIR=g)
            self.assertFalse(r["ok"], args)
            self.assertIn("middle of a merge", r["message"])
        # (the snapshot's `git add` only targets a private index)
        self.assertFalse(any(c.split(" ")[0] in ("apply", "re-add") or "git -- commit" in c for c in self.calls()))

    # ---- commit & push
    def test_commit_refuses_a_change_set_the_panel_did_not_show(self):
        r = self.run_helper("commit-push", "0" * 64, "msg")
        self.assertFalse(r["ok"])
        self.assertIn("changed since", r["message"])
        self.assertFalse(any(c.startswith("git -- commit") for c in self.calls()))

    # ---- secrets and disk
    def test_encrypted_files_have_no_diff_rows(self):
        d = self.run_helper("snapshot", STUB_ENCRYPTED=".config/app.conf")
        app = [f for f in d["files"] if f["path"] == ".config/app.conf"][0]
        self.assertEqual(app["diff"], [])
        self.assertFalse(app["cut"])

    def test_backup_refuses_when_the_disk_is_nearly_full(self):
        h = AuditTest.helper(self)
        real = os.fstatvfs
        class Tiny:
            f_bavail = 1
            f_frsize = 4096
        h.os.fstatvfs = lambda fd: Tiny()
        try:
            with self.assertRaises(h.BackupError):
                h.backup([".config/app.conf"])
        finally:
            h.os.fstatvfs = real
        self.assertEqual(self.backups(), [])


class ReviewRound6Test(StubCase):
    """Second local review pass."""

    def gitdir(self):
        return ReviewRound5Test.gitdir(self)

    def test_pull_with_conflicting_autostash_is_not_a_success(self):
        g = self.gitdir()
        r = self.run_helper("pull", STUB_STASH_CONFLICT="1", STUB_GITDIR=g)
        self.assertFalse(r["ok"])
        self.assertIn("stash", r["message"])

    def test_unknown_repo_state_refuses_changes(self):
        r = self.run_helper("apply", ".config/app.conf", STUB_REVPARSE="fail")
        self.assertFalse(r["ok"])
        self.assertIn("couldn't check", r["message"])
        self.assertFalse(any(c.startswith("apply") for c in self.calls()))

    def test_source_without_git_is_not_blocked(self):
        r = self.run_helper("apply", ".config/app.conf", STUB_REVPARSE="norepo")
        self.assertTrue(r["ok"], r)

    def test_no_diff_rows_when_encrypted_list_is_unreadable(self):
        d = self.run_helper("snapshot", STUB_ENC_FAIL="1")
        self.assertTrue(d["ok"])
        self.assertTrue(all(f["diff"] == [] for f in d["files"]))


class CommitIndexTest(StubCase):
    """Commit & push with a real git repo: the real index is never used to
    stage, the fingerprint covers content, and refusals leave it intact."""

    def setUp(self):
        super().setUp()
        self.repo = os.path.join(self.tmp.name, "src")
        self.remote = os.path.join(self.tmp.name, "remote.git")
        self.genv = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
                         GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t", HOME=self.home)
        self.g("init", "-q", "--bare", "-b", "main", self.remote, cwd=self.tmp.name)
        os.makedirs(self.repo)
        self.g("init", "-q", "-b", "main")
        self.write("dot_a", "a1\n")
        self.g("add", "-A")
        self.g("commit", "-qm", "init")
        self.g("remote", "add", "origin", self.remote)
        self.g("push", "-qu", "origin", "main")

    def g(self, *args, cwd=None):
        return subprocess.run(["git"] + list(args), cwd=cwd or self.repo, env=self.genv, check=True,
                              capture_output=True, text=True).stdout

    def write(self, rel, text):
        path = os.path.join(self.repo, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def helper(self, *args):
        if args[:1] == ("commit-push",) and len(args) == 3:
            args = args + (getattr(self, "token", ""),)
        return self.run_helper(*args, STUB_REAL_GIT=self.repo, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
                               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")

    def snapshot_git(self):
        g = self.helper("snapshot")["git"]
        self.token = g.get("push", {}).get("token", "")
        return g

    def test_lists_every_untracked_file_and_commits_exactly_it(self):
        self.write("dot_a", "a2\n")
        self.write("private_dot_ssh/private_id_ed25519", "KEY\n")
        g = self.snapshot_git()
        self.assertEqual(sorted(d["path"] for d in g["dirty"]), ["dot_a", "private_dot_ssh/private_id_ed25519"])
        self.assertEqual(self.g("diff", "--cached", "--name-only"), "", "snapshot staged in the real index")
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.g("status", "--porcelain"), "")
        self.assertEqual(self.g("log", "-1", "--format=%s"), "msg\n")
        self.assertEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))

    def test_content_change_after_the_panel_view_is_refused(self):
        self.write("dot_a", "a2\n")
        g = self.snapshot_git()
        self.write("dot_a", "a3 — not what the panel showed\n")
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("changed since", r["message"])
        self.assertEqual(self.g("log", "--format=%s"), "init\n")

    def test_refusal_keeps_the_users_staging(self):
        self.write("dot_b", "staged only\n")
        self.g("add", "dot_b")
        os.remove(os.path.join(self.repo, "dot_b"))      # staged-only version
        self.write("dot_c", "c\n")
        self.g("add", "dot_c")                            # plain staged file
        before = self.g("ls-files", "-s")
        r = self.helper("commit-push", "0" * 64, "msg")
        self.assertFalse(r["ok"])
        self.assertEqual(self.g("ls-files", "-s"), before)

    def test_partially_staged_file_is_refused(self):
        self.write("dot_a", "staged\n")
        self.g("add", "dot_a")
        self.write("dot_a", "working copy\n")
        before = self.g("ls-files", "-s")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("staged changes", r["message"])
        self.assertEqual(self.g("ls-files", "-s"), before)
        self.assertEqual(self.g("log", "--format=%s"), "init\n")

    def test_success_keeps_unrelated_staged_only_entries(self):
        self.write("dot_b", "staged only\n")
        self.g("add", "dot_b")
        os.remove(os.path.join(self.repo, "dot_b"))
        self.write("dot_a", "a2\n")
        g = self.snapshot_git()
        self.assertEqual(sorted((d["code"], d["path"]) for d in g["dirty"]), [("AD", "dot_b"), ("M", "dot_a")])
        r = self.helper("commit-push", g["fingerprint"], "")
        self.assertTrue(r["ok"], r)
        self.assertIn("dot_b", self.g("diff", "--cached", "--name-only"))
        self.assertEqual(self.g("show", "HEAD:dot_a"), "a2\n", (r, self.g("log", "--oneline", "--all"), self.g("status", "--short")))

    def test_glob_like_names_are_literal(self):
        self.write("dot_star*", "x\n")
        self.write("dot_starfish", "y\n")
        g = self.snapshot_git()
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.g("status", "--porcelain"), "")

    def test_no_temporary_index_is_left_behind(self):
        self.write("dot_a", "a2\n")
        self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        tmp = os.path.join(self.home, ".local", "state", "x99.pantoufles", "tmp")
        self.assertEqual(os.listdir(tmp), [])
        self.assertEqual(stat.S_IMODE(os.stat(tmp).st_mode), 0o700)


    def test_non_ascii_partially_staged_file_is_refused(self):
        self.write("dot_café", "base\n")
        self.g("add", "dot_café")
        self.g("commit", "-qm", "café")
        self.write("dot_café", "staged\n")
        self.g("add", "dot_café")
        self.write("dot_café", "working copy\n")
        before = self.g("ls-files", "-s")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("staged changes", r["message"])
        self.assertEqual(self.g("ls-files", "-s"), before)

    def test_snapshot_writes_nothing_to_the_repo(self):
        self.write("dot_new", "x" * 100000)
        objects = lambda: sorted(os.path.relpath(os.path.join(d, f), self.repo)
                                 for d, _, fs in os.walk(os.path.join(self.repo, ".git", "objects")) for f in fs)
        before = objects()
        self.snapshot_git()
        self.snapshot_git()
        self.assertEqual(objects(), before)

    def test_hook_that_changes_the_commit_stops_the_push(self):
        hook = os.path.join(self.repo, ".git", "hooks", "pre-commit")
        with open(hook, "w") as f:
            f.write('#!/bin/sh\necho hooked > dot_hook\ngit add dot_hook\n')
        os.chmod(hook, 0o755)
        self.write("dot_a", "a2\n")
        before = self.g("ls-files", "-s")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("not pushed", r["message"])
        self.assertNotEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))
        # verified before syncing: the real index is left exactly as it was
        self.assertEqual(self.g("ls-files", "-s"), before)

    def test_staging_done_while_committing_is_kept(self):
        # The hook leaves the commit alone but stages another version of
        # dot_a in the real index, as a user could from a terminal.
        hook = os.path.join(self.repo, ".git", "hooks", "pre-commit")
        with open(hook, "w") as f:
            f.write('#!/bin/sh\nb=$(echo other | git hash-object -w --stdin)\n'
                    'GIT_INDEX_FILE=.git/index git update-index --cacheinfo 100644,"$b",dot_a\n')
        os.chmod(hook, 0o755)
        self.write("dot_a", "a2\n")
        self.write("dot_c", "c\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertTrue(r["ok"], r)
        self.assertIn("1 committed file", r["message"])
        self.assertEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))
        staged = self.g("ls-files", "-s", "dot_a").split()[1]
        self.assertEqual(staged, self.g("rev-parse", ":dot_a").strip())
        self.assertEqual(self.g("cat-file", "-p", staged), "other\n")
        # the other committed path is synced to HEAD
        self.assertEqual(self.g("diff", "--cached", "--name-only", "--", "dot_c"), "")
        self.assertFalse(os.path.exists(os.path.join(self.repo, ".git", "index.lock")))

    def test_push_goes_to_the_configured_push_remote_only(self):
        fork = os.path.join(self.tmp.name, "fork.git")
        self.g("init", "-q", "--bare", "-b", "main", fork, cwd=self.tmp.name)
        self.g("remote", "add", "fork", fork)
        self.g("push", "-q", "fork", "main")
        self.g("fetch", "-q", "fork")
        self.g("config", "branch.main.pushRemote", "fork")
        self.g("config", "push.followTags", "true")
        self.g("config", "push.default", "matching")
        self.g("branch", "side")
        self.g("tag", "-a", "-m", "t", "v9")
        self.write("dot_a", "a2\n")
        g = self.snapshot_git()
        self.assertEqual((g["push"]["remote"], g["push"]["branch"]), ("fork", "main"))
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.g("for-each-ref", "--format=%(refname)", cwd=fork).split(), ["refs/heads/main"])
        self.assertEqual(self.g("rev-parse", "main", cwd=fork), self.g("rev-parse", "HEAD"))
        # the tracking remote got nothing
        self.assertNotEqual(self.g("rev-parse", "main", cwd=self.remote), self.g("rev-parse", "HEAD"))

    def test_range_is_checked_at_the_push_url(self):
        # Fetch from origin, push to a separate public repo that lacks a
        # commit origin already has: that commit must not be published.
        public = os.path.join(self.tmp.name, "public.git")
        self.g("init", "-q", "--bare", "-b", "main", public, cwd=self.tmp.name)
        self.g("push", "-q", public, "main")
        self.write("dot_a", "private\n")
        self.g("commit", "-qam", "private commit")
        self.g("push", "-q", "origin", "main")
        self.g("fetch", "-q", "origin")
        self.g("config", "remote.origin.pushurl", public)
        self.write("dot_b", "b\n")
        g = self.snapshot_git()
        self.assertEqual(g["push"]["ahead"], 0)
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("not made from this panel", r["message"])
        self.assertEqual(self.g("log", "--format=%s", "main", cwd=public), "init\n")

    def test_several_push_urls_or_rewrites_are_not_pushed(self):
        self.g("remote", "set-url", "--add", "--push", "origin", self.remote)
        self.g("remote", "set-url", "--add", "--push", "origin", os.path.join(self.tmp.name, "x.git"))
        self.assertIn("several push URLs", self.snapshot_git()["push"]["error"])
        self.g("config", "--unset-all", "remote.origin.pushurl")
        self.g("config", "url.%s.pushInsteadOf" % self.tmp.name, self.tmp.name)
        self.assertIn("rewritten", self.snapshot_git()["push"]["error"])

    def test_sigterm_also_stops_the_running_git_command(self):
        hook = os.path.join(self.repo, ".git", "hooks", "pre-commit")
        with open(hook, "w") as f:
            f.write("#!/bin/sh\nsleep 3\n")
        os.chmod(hook, 0o755)
        self.write("dot_a", "a2\n")
        g = self.snapshot_git()
        env = dict(os.environ, HOME=self.home, CHEZMOI_PANEL_BIN=self.stub, STUB_DIR=self.stub_dir,
                   STUB_LOG=self.log, XDG_STATE_HOME=os.path.join(self.home, ".local", "state"),
                   STUB_REAL_GIT=self.repo, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
                   GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
        p = subprocess.Popen(["python3", "-I", HELPER, "commit-push", g["fingerprint"], "msg", self.token],
                             env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 10
        while not glob.glob(os.path.join(self.home, ".local", "state", "x99.pantoufles", "tmp", "index-*")):
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.05)
        time.sleep(1.5)  # inside git commit / the hook
        p.terminate()
        self.assertEqual(p.wait(timeout=10), 128 + signal.SIGTERM)
        time.sleep(3)
        self.assertEqual(self.g("log", "--format=%s"), "init\n")
        self.assertFalse(os.path.exists(os.path.join(self.repo, ".git", "index.lock")))

    def test_replacement_refs_cannot_hide_history(self):
        # H (not made by the panel) sits under P (made by the panel). A
        # replacement grafting P onto the remote tip would hide H from the
        # local view, while a push would still send it.
        base = self.g("rev-parse", "HEAD").strip()
        self.write("dot_a", "hidden\n")
        self.g("commit", "-qam", "hidden")
        self.write("dot_b", "b\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertIn("not made from this panel", r["message"])  # P committed, not pushed
        self.g("replace", "--graft", "HEAD", base)
        self.assertEqual(self.g("rev-list", "%s..HEAD" % base).split(), [self.g("rev-parse", "HEAD").strip()])
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "")
        self.assertFalse(r["ok"])
        self.assertIn("not made from this panel", r["message"])
        self.assertEqual(self.g("log", "--format=%s", "main", cwd=self.remote), "init\n")

    def test_redirects_stay_off_even_with_url_specific_config(self):
        url = "https://example.invalid/dots.git"
        self.g("config", "http.followRedirects", "true")
        self.g("config", "http.https://example.invalid/.followRedirects", "true")
        self.g("config", "http.%s.followRedirects" % url, "true")
        import importlib.machinery, importlib.util
        loader = importlib.machinery.SourceFileLoader("pantoufles_mod", HELPER)
        spec = importlib.util.spec_from_loader("pantoufles_mod", loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        e = dict(self.genv, **mod.no_redirect_env(url))
        out = subprocess.run(["git", "config", "--type=bool", "--get-urlmatch", "http.followRedirects", url],
                             cwd=self.repo, env=e, capture_output=True, text=True).stdout
        self.assertEqual(out.strip(), "false")
        # and the push itself still works on a normal remote
        self.write("dot_a", "a2\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertTrue(r["ok"], r)

    def test_shallow_history_is_not_pushed(self):
        open(os.path.join(self.repo, ".git", "shallow"), "w").write(self.g("rev-parse", "HEAD"))
        self.write("dot_a", "a2\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("shallow", r["message"])

    def test_grafts_of_a_linked_worktree_are_found(self):
        # git reads info/grafts from the common dir, not .git/worktrees/<name>
        wt = os.path.join(self.tmp.name, "wt")
        self.g("switch", "-q", "--detach")
        self.g("worktree", "add", "-q", wt, "main")
        with open(os.path.join(wt, "dot_a"), "w") as f:
            f.write("a2\n")
        open(os.path.join(self.repo, ".git", "info", "grafts"), "w").close()
        env = dict(STUB_REAL_GIT=wt, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
                   GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
        g = self.run_helper("snapshot", **env)["git"]
        r = self.run_helper("commit-push", g["fingerprint"], "msg", g["push"]["token"], **env)
        self.assertFalse(r["ok"])
        self.assertIn("grafted", r["message"])
        self.assertEqual(self.g("log", "--format=%s", "main", cwd=self.remote), "init\n")
        # without the graft file the same worktree pushes
        os.remove(os.path.join(self.repo, ".git", "info", "grafts"))
        with open(os.path.join(wt, "dot_a"), "w") as f:
            f.write("a3\n")
        g = self.run_helper("snapshot", **env)["git"]
        r = self.run_helper("commit-push", g["fingerprint"], "", g["push"]["token"], **env)
        self.assertTrue(r["ok"], r)

    def test_rewound_destination_is_not_pushed_onto(self):
        # The branch is rewound to an earlier ancestor between the tip check
        # and the push: a fast-forward from there would carry commits outside
        # the reviewed range, so the push must be refused.
        init = self.g("rev-parse", "HEAD").strip()
        self.write("dot_a", "a2\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "one")
        self.assertTrue(r["ok"], r)
        self.write("dot_a", "a3\n")
        g = self.snapshot_git()
        r = self.run_helper("commit-push", g["fingerprint"], "two", self.token, STUB_REAL_GIT=self.repo,
                            GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t",
                            GIT_COMMITTER_EMAIL="t@t",
                            STUB_AFTER_LSREMOTE="git -C '%s' update-ref refs/heads/main %s" % (self.remote, init))
        self.assertFalse(r["ok"])
        self.assertEqual(self.g("rev-parse", "main", cwd=self.remote).strip(), init)

    def test_repository_pre_push_hook_still_runs(self):
        hook = os.path.join(self.repo, ".git", "hooks", "pre-push")
        seen = os.path.join(self.tmp.name, "seen")
        with open(hook, "w") as f:
            f.write("#!/bin/sh\ncat > '%s'\nexit 1\n" % seen)
        os.chmod(hook, 0o755)
        self.write("dot_a", "a2\n")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        head = self.g("rev-parse", "HEAD").strip()
        with open(seen) as f:
            self.assertEqual(f.read().split()[:3], [head, head, "refs/heads/main"])
        self.assertEqual(self.g("log", "--format=%s", "main", cwd=self.remote), "init\n")

    def test_push_destination_changed_after_snapshot_refuses(self):
        fork = os.path.join(self.tmp.name, "fork.git")
        self.g("init", "-q", "--bare", "-b", "main", fork, cwd=self.tmp.name)
        self.g("remote", "add", "fork", fork)
        self.g("push", "-q", "fork", "main")
        self.write("dot_a", "a2\n")
        g = self.snapshot_git()
        self.assertEqual(g["push"]["remote"], "origin")
        self.g("config", "remote.pushDefault", "fork")
        r = self.helper("commit-push", g["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("destination changed", r["message"])
        self.assertEqual(self.g("log", "--format=%s"), "init\n")

    def test_held_index_lock_refuses_before_committing(self):
        self.write("dot_a", "a2\n")
        fp = self.snapshot_git()["fingerprint"]
        open(os.path.join(self.repo, ".git", "index.lock"), "w").close()
        r = self.helper("commit-push", fp, "msg")
        self.assertFalse(r["ok"])
        self.assertIn("index.lock", r["message"])
        self.assertEqual(self.g("log", "--format=%s"), "init\n")

    def test_stale_temp_files_are_removed(self):
        tmp = os.path.join(self.home, ".local", "state", "x99.pantoufles", "tmp")
        os.makedirs(tmp, mode=0o700, exist_ok=True)
        os.chmod(os.path.join(self.home, ".local", "state", "x99.pantoufles"), 0o700)
        dead = subprocess.Popen(["true"]); dead.wait()
        stale = os.path.join(tmp, "index-%d-abcdef" % dead.pid)
        open(stale, "w").close()
        self.write("dot_a", "a2\n")
        self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(os.path.exists(stale))


    def test_commits_not_made_here_are_not_pushed(self):
        self.write("dot_a", "made in a terminal\n")
        self.g("commit", "-qam", "outside")
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "")
        self.assertFalse(r["ok"])
        self.assertIn("not made from this panel", r["message"])
        self.assertNotEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))

    def test_hook_changed_commit_is_not_pushed_on_the_next_click_either(self):
        self.test_hook_that_changes_the_commit_stops_the_push()
        os.remove(os.path.join(self.repo, ".git", "hooks", "pre-commit"))
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "")
        self.assertFalse(r["ok"])
        self.assertNotEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))

    def test_a_failed_push_can_be_retried_from_the_panel(self):
        self.write("dot_a", "a2\n")
        fp = self.snapshot_git()["fingerprint"]
        self.g("remote", "set-url", "origin", os.path.join(self.tmp.name, "missing.git"))
        r = self.helper("commit-push", fp, "msg")
        self.assertFalse(r["ok"])
        self.g("remote", "set-url", "origin", self.remote)
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.g("rev-parse", "HEAD"), self.g("rev-parse", "origin/main"))

    def test_nested_repository_is_refused(self):
        nested = os.path.join(self.repo, "dot_vim")
        os.makedirs(nested)
        self.g("init", "-q", cwd=nested)
        with open(os.path.join(nested, "x"), "w") as f:
            f.write("x")
        self.g("add", "x", cwd=nested)
        self.g("commit", "-qm", "n", cwd=nested)
        r = self.helper("commit-push", self.snapshot_git()["fingerprint"], "msg")
        self.assertFalse(r["ok"])
        self.assertIn("nested", r["message"])

    def test_growing_file_is_not_fingerprinted(self):
        h = AuditTest.helper(self)
        path = os.path.join(self.repo, "dot_log")
        with open(path, "w") as f:
            f.write("x" * 10)
        real = os.lstat
        h.os.lstat = lambda p, *a, **k: os.stat_result((st := real(p)).__reduce__()[1][0][:6] + (2,) + st.__reduce__()[1][0][7:]) if p == path else real(p, *a, **k)
        try:
            self.assertIsNone(h.content_fingerprint(self.repo, [{"path": "dot_log", "code": "??", "orig": ""}]))
        finally:
            h.os.lstat = real


def load_helper():
    import importlib.machinery
    import importlib.util
    loader = importlib.machinery.SourceFileLoader("pantoufles_helper", HELPER)
    spec = importlib.util.spec_from_loader("pantoufles_helper", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class QmlPlainTextTest(unittest.TestCase):
    """Every Text that shows dynamic data must be PlainText (no rich-text sinks)."""

    # Anything that can carry file contents, paths, git output or messages.
    DYNAMIC = re.compile(r"\b(file|modelData|parts|body|lastError|resultText|git|strings|label|message)\b")

    def test_dynamic_text_is_plain(self):
        with open(os.path.join(PLUGIN, "Panel.qml")) as f:
            src = f.read()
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
