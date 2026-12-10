# Pantoufles

*Slip into your dotfiles.* Pantoufles is an [Omarchy](https://omarchy.org) bar widget for
[chezmoi](https://www.chezmoi.io): it shows how many managed files differ from chezmoi,
lets you read each diff, and decide file by file — or all at once when you're sure.

![Pantoufles panel](preview.png)

## Features

- **Bar badge** with the number of files that differ from chezmoi (dimmed when everything is in sync).
  While an action runs, the icon turns into a spinner and its tooltip says where it is; if it
  fails with the panel closed, the icon turns urgent until you open the panel.
- **Always says what it's doing**: a status bar at the bottom of the panel shows the running
  action, its stage (`2/4 · Pushing to origin/main`) and how long it has taken; results fade,
  failures stay until dismissed, with **Retry**. An action that ends while the panel is closed
  sends a notification (click it to open the panel).
- **Colored diff per file**, following your theme: `−` is chezmoi's version, `+` is this machine's.
- **Decide file by file**: the file under the cursor opens its diff; the resolved file leaves the
  list and the next one opens, so a review is just `j`, `s`, `a`…
  - **Keep mine** — copy this machine's version into chezmoi (`chezmoi re-add`). Offered only
    when the file changed on this machine; when the difference comes from chezmoi (a pull, an
    edit), re-adding would undo it.
  - **Take chezmoi's** — overwrite the local file (`chezmoi apply --force`)
  - **Merge…** — three-way merge in a terminal (`chezmoi merge`)
  - **Edit source…** — open the source file (`chezmoi edit`)
  - **Create it here / Forget** for files chezmoi has but this machine lacks
- **Bulk actions**, each behind a confirmation: **Keep all mine** re-adds the files changed on
  this machine, **Apply all** applies the listed files. Both pass the exact files they list to
  chezmoi (`--recursive=false`) and refuse a status they can't read in full. **Scripts are never
  run** from the panel — what they change can't be backed up; run `chezmoi apply` for those.
- **Backups**, before anything is overwritten or removed:
  - apply: the local files, links and whole directories (chezmoi can remove a directory or
    replace it by a file);
  - Keep mine and Forget: the chezmoi source files they replace or delete, even uncommitted ones
    (under `chezmoi-source/` in the set).

  Sets go to `~/.local/state/x99.pantoufles/backups/<timestamp>/` (private, `0700`/`0600`; last
  20 kept). A copy is all or nothing: if it can't be completed (disk nearly full, unsafe
  directory, more than 512 MiB or 50,000 entries), the partial set is removed and nothing is
  changed.
- **Undo** (`u`, or the button next to the result): puts back what the last Keep mine, Take
  chezmoi's, Forget, Keep all mine or Apply all changed, from the backup made before it. Only
  until the next action, only for plain files and links, and only if every file is still exactly
  what the action left: anything changed since refuses the whole undo. What the undo overwrites is
  backed up first. After undoing an apply, chezmoi sees the file as changed on this machine (its
  own record of the last apply isn't rolled back). Pull and Commit & push can't be undone.
- **Dotfiles repo**: branch, ahead/behind, every uncommitted file, **Pull**
  (`git pull --rebase --autostash`) and **Commit & push** with an optional message
  (an automatic one otherwise), plus one-click lazygit. Commit & push commits exactly the files
  listed on screen (every one is listed; scroll for more than eight), as they were when listed: it
  refuses if any of them changed since, keeps whatever you staged yourself elsewhere, and never
  commits submodule or nested-repository changes. The commit is checked before anything else
  happens: if a commit hook changed it, it isn't pushed and your index is left as it was; staging
  you changed while it was committing is kept too. The panel shows where the push goes, resolved
  the way git does (`branch.<name>.pushRemote`, `remote.pushDefault`, `push.default`), and the
  action is bound to it: if the destination or its URL changed after it was shown, nothing is
  committed or pushed. It only pushes commits made and checked from the panel, counted against
  that destination, and pushes exactly that commit there
  (`git push <url> <commit>:<branch>`: fast-forward only, from the exact branch tip it checked,
  no tags, no HTTP redirects; history is checked as git transfers it, without replacement refs,
  and grafted or shallow repos aren't pushed). Your own `pre-push` hook still runs. Anything else waiting to be pushed, or a
  destination the panel can't check (a URL, an unfetched branch), goes through lazygit
  (including panel commits that a later pull rebased, since they get new hashes). A pull that conflicts is undone
  and its cause shown; if only your uncommitted changes conflict with it, they stay in the
  stash and the panel says so. While the repo is mid-rebase or mid-merge, the panel changes
  nothing.
- Templates (`.tmpl`) and age-encrypted files are labeled. Encrypted files show no diff in the
  panel (chezmoi would show them decrypted); Merge shows them in a terminal. Secrets that
  templates pull from a password manager aren't detected and do appear in diffs. Templates can't be re-added
  automatically, so they get Merge and Edit source instead of Keep mine.
- English and French.

## Dependencies

- Omarchy 4.6 or newer
- [`chezmoi`](https://www.chezmoi.io) on `PATH`, already initialized (`chezmoi init`)
- `python3` (standard library only)
- `git`, for the repo section
- Optional: `lazygit` (repo button, middle-click on the bar icon)
- A merge tool for **Merge…**: chezmoi has no built-in merge and uses `merge.command`
  (default `vimdiff`). Omarchy ships Neovim but not Vim, so when the configured tool is
  `vimdiff` and it's missing, Pantoufles runs `nvim -d` instead. Any other `merge.command`
  is used as is.

## Install

```bash
omarchy plugin add https://github.com/XNinety9/pantoufles.git
omarchy plugin enable x99.pantoufles
```

The widget lands in the right section of the bar. Move it with
`omarchy bar move x99.pantoufles --section <left|centerBegin|centerEnd|right>`.

## Usage

Click the house icon to open the panel. Right-click refreshes, middle-click opens the
source repo in lazygit.

| Key | Action |
| --- | --- |
| `j` / `k` | Move between files (the selected file's diff opens) |
| `Enter` / `Space` | Open or close the diff |
| `s` | Keep mine (`chezmoi re-add`) |
| `a` | Take chezmoi's (`chezmoi apply --force`) |
| `m` | Merge in a terminal |
| `e` | Edit the source file |
| `f` | Forget a file missing on this machine |
| `S` / `A` | Keep all mine / Apply all |
| `p` | Pull the dotfiles repo |
| `c` | Write a commit message (`Enter` commits and pushes) |
| `L` | Open lazygit |
| `b` | Open the backups folder |
| `r` | Refresh |
| `x` | Dismiss the status message |
| `u` | Undo the last action (until the next one) |

Settings (Setup › Plugins, or `omarchy bar set x99.pantoufles <key> <value>`):

| Key | Default | |
| --- | --- | --- |
| `refreshIntervalSec` | `120` | Background `chezmoi status` interval; the panel also refreshes when it opens |
| `showCount` | `true` | Number next to the bar icon |
| `maxDiffLines` | `400` | Diff lines shown per file |
| `panelWidth` | `760` | Panel width in px |
| `panelMaxHeight` | `860` | Panel max height in px |

IPC: `omarchy-shell x99.pantoufles toggle|open|close|refresh|status`.

### How it works

All chezmoi and git calls go through `bin/pantoufles`, a small Python script run with
`python3 -I`. The QML never builds a shell command, and every path the panel sends is
checked against the current `chezmoi status` before anything touches it. Pushes run
non-interactively (`GIT_TERMINAL_PROMPT=0`, `ssh -o BatchMode=yes`); if your key needs a
passphrase that isn't in an agent, push from lazygit instead.

Every call has a deadline (and each command a total time budget); on timeout the whole
process group is stopped. Output is read with size caps, and very large diffs are cut —
the panel says so and Merge shows the full file.

## Remove

```bash
omarchy plugin remove x99.pantoufles
```

Backups, if you want them gone too: `rm -rf ~/.local/state/x99.pantoufles`.

## Development

```bash
python3 -I -m unittest discover -s tests   # backend + plain-text guard
node --test tests/                          # Model.js
for t in tests/qml/tst_*.qml; do            # SafeTextField.qml, Service.qml
  QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -import tests/qml/imports -input "$t"
done
omarchy plugin validate .
```

## License

[WTFPL](LICENSE)
