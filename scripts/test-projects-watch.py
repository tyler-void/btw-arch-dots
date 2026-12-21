#!/usr/bin/env python3
"""Tests for home/.local/bin/projects-watch.

Everything runs in a throwaway folder: a fake Projects dir, a fake projects.md and a fake state dir.
No network (PROJECTS_NO_NETWORK), no notifications, and the real logbook is never touched.

  ./scripts/test-projects-watch.py [-v]
"""
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "home/.local/bin/projects-watch"
VERBOSE = "-v" in sys.argv

CATALOGUE = """# What's in `~/Documents/Projects`

Catalogue intro.

## Tools

| Project | What | Stack | Lives at |
|---|---|---|---|
| **known** | Already catalogued | Python | GitHub, private |
| **kinda-mid** (folder `renamed`) | Catalogued under another name | Rust | GitHub, public |

## Refreshing this page

Text.
"""


class Sandbox:
    def __init__(self):
        self.root = Path(tempfile.mkdtemp(prefix="projects-watch-test-"))
        self.projects = self.root / "Projects"
        self.projects.mkdir()
        self.catalogue = self.root / "projects.md"
        self.catalogue.write_text(CATALOGUE)
        for name in ("known", "renamed"):
            (self.projects / name).mkdir()
        self.env = dict(os.environ, PROJECTS_DIR=str(self.projects), PROJECTS_CATALOGUE=str(self.catalogue),
                        PROJECTS_STATE=str(self.root / "state"), PROJECTS_SETTLE="0",
                        PROJECTS_NO_NOTIFY="1", PROJECTS_NO_NETWORK="1")

    def run(self, *args, **env):
        p = subprocess.run([sys.executable, str(SCRIPT), *args], env=dict(self.env, **env),
                           capture_output=True, text=True, timeout=120)
        if VERBOSE:
            print(p.stdout, p.stderr, sep="")
        assert p.returncode == 0, p.stderr
        return p.stdout

    def text(self):
        return self.catalogue.read_text()

    def git_repo(self, name, readme):
        d = self.projects / name
        d.mkdir()
        (d / "README.md").write_text(readme)
        (d / "main.py").write_text("print(1)\n")
        (d / "app.ts").write_text("export {}\n")
        g = ["git", "-C", str(d), "-c", "user.name=t", "-c", "user.email=t@example.invalid"]
        subprocess.run(["git", "init", "-q", str(d)], check=True)
        subprocess.run(g + ["add", "."], check=True)
        subprocess.run(g + ["commit", "-qm", "init"], check=True)
        subprocess.run(g + ["remote", "add", "origin", "https://user:tok@github.com/example/demo.git"], check=True)
        return d

    def cleanup(self):
        shutil.rmtree(self.root, ignore_errors=True)


def rows(text):
    return [l for l in text.splitlines() if l.startswith("| `")]


def test_nothing_new_leaves_the_file_alone(s):
    s.run()
    assert s.text() == CATALOGUE


def test_new_folders_get_rows_before_the_first_section(s):
    s.git_repo("demo", "# Demo\n\n![badge](x.svg)\n\nA tool | with a pipe.\n")
    (s.projects / "loose").mkdir()
    s.run()
    t = s.text()
    r = rows(t)
    assert len(r) == 2, r
    demo = next(l for l in r if l.startswith("| `demo`"))
    assert "A tool \\| with a pipe." in demo, demo            # pipes escaped, badge skipped
    assert "py 1" in demo and "ts 1" in demo, demo
    assert "GitHub `example/demo`" in demo and "tok" not in demo, demo  # credentials stripped
    assert "1 commits, 0 uncommitted, 1 on no remote" in demo, demo
    loose = next(l for l in r if l.startswith("| `loose`"))
    assert "not a git repo" in loose and "no README" in loose, loose
    assert t.index("## Inbox: not yet catalogued") < t.index("## Tools")
    assert not any(l.startswith(("| `known`", "| `renamed`")) for l in r)  # catalogued, incl. 'folder `x`'


def test_rerun_is_idempotent(s):
    s.git_repo("demo", "Demo.\n")
    s.run()
    first = s.text()
    s.run()
    assert s.text() == first


def test_filing_a_row_drops_it_from_the_inbox(s):
    s.git_repo("demo", "Demo.\n")
    s.run()
    s.catalogue.write_text(s.text().replace("| **known** |", "| **demo** | Filed | Py | GitHub |\n| **known** |"))
    s.run()
    assert not rows(s.text())
    assert "## Inbox" not in s.text()                         # empty Inbox disappears


def test_new_folder_that_leaves_is_dropped(s):
    (s.projects / "loose").mkdir()
    s.run()
    assert len(rows(s.text())) == 1
    (s.projects / "loose").rmdir()
    s.run()
    assert s.text() == CATALOGUE


def test_catalogued_folder_that_leaves_gets_a_gone_row_until_it_returns(s):
    s.run()                                                   # records what was seen
    (s.projects / "known").rmdir()
    s.run()
    r = rows(s.text())
    assert len(r) == 1 and r[0].startswith("| `known` | gone |"), r
    s.run()
    assert len(rows(s.text())) == 1                           # not duplicated
    (s.projects / "known").mkdir()
    s.run()
    assert s.text() == CATALOGUE


def test_gone_row_drops_once_its_catalogue_row_is_deleted(s):
    s.run()
    (s.projects / "known").rmdir()
    s.run()
    assert rows(s.text())[0].startswith("| `known` | gone |")
    s.catalogue.write_text(s.text().replace("| **known** | Already catalogued | Python | GitHub, private |\n", ""))
    s.run()
    assert not rows(s.text()) and "## Inbox" not in s.text()


def test_first_run_reports_nothing_gone(s):
    (s.projects / "known").rmdir()                            # gone before any state existed
    s.run()
    assert s.text() == CATALOGUE


def test_dry_run_changes_nothing(s):
    (s.projects / "loose").mkdir()
    out = s.run("--dry-run")
    assert "+| `loose` | new |" in out, out
    assert s.text() == CATALOGUE and not (s.root / "state/seen").exists()


def test_waits_for_a_folder_that_is_still_filling(s):
    d = s.projects / "filling"
    d.mkdir()

    def fill():
        for i in range(6):
            (d / f"f{i}.py").write_text("x\n")
            time.sleep(0.4)

    t = threading.Thread(target=fill)
    t.start()
    s.run(PROJECTS_SETTLE="1")
    t.join()
    row = next(l for l in rows(s.text()) if l.startswith("| `filling`"))
    assert "py 6" in row, row                                 # catalogued after the writes stopped


def main():
    tests = [(n, f) for n, f in globals().items() if n.startswith("test_")]
    failed = 0
    for name, fn in tests:
        s = Sandbox()
        try:
            fn(s)
            print(f"ok    {name}")
        except AssertionError as e:
            failed += 1
            print(f"FAIL  {name}: {e}")
        finally:
            s.cleanup()
    print(f"{len(tests) - failed}/{len(tests)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
