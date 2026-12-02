#!/usr/bin/env python3
"""Two simulated sandboxes (two HERMES_HOME) + one shared dir."""
import json, os, subprocess, sys, tempfile, time, unittest

TOOL = os.path.join(os.path.dirname(__file__), "..", "sandbox", "kits", "hermes",
                    "files", "home", ".local", "bin", "hermes-sync")


class T(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        r = self.tmp.name
        self.a, self.b, self.sh = (os.path.join(r, x) for x in ("a", "b", "shared"))
        for d in (self.a, self.b, self.sh):
            os.makedirs(d)

    def tearDown(self):
        self.tmp.cleanup()

    def run_sync(self, which, cmd="once"):
        home = {"a": self.a, "b": self.b}[which]
        env = dict(os.environ, HERMES_HOME=home, HERMES_SYNC_DIR=self.sh, HERMES_SYNC_HOST=which)
        p = subprocess.run([sys.executable, TOOL, cmd], env=env, capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout

    def w(self, home, rel, data, mtime=None):
        p = os.path.join(home, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(data)
        if mtime:
            os.utime(p, (mtime, mtime))

    def r(self, home, rel):
        try:
            with open(os.path.join(home, rel)) as f:
                return f.read()
        except FileNotFoundError:
            return None

    def cycle(self):
        for _ in range(2):
            self.run_sync("a"); self.run_sync("b")

    def test_push_pull_and_profiles(self):
        self.w(self.a, "skills/x/SKILL.md", "one")
        self.w(self.a, "profiles/p1/SOUL.md", "soul")
        self.w(self.a, "memories/m.md", "mem")
        self.cycle()
        self.assertEqual(self.r(self.b, "skills/x/SKILL.md"), "one")
        self.assertEqual(self.r(self.b, "profiles/p1/SOUL.md"), "soul")
        self.assertEqual(self.r(self.sh, "memories/m.md"), "mem")
        self.w(self.b, "skills/x/SKILL.md", "two")  # update flows back
        self.cycle()
        self.assertEqual(self.r(self.a, "skills/x/SKILL.md"), "two")
        self.assertFalse(os.path.islink(os.path.join(self.b, "skills/x/SKILL.md")))

    def test_union_first_run_never_deletes(self):
        self.w(self.a, "skills/a.md", "A")
        self.w(self.b, "skills/b.md", "B")
        self.cycle()
        for h in (self.a, self.b):
            self.assertEqual(self.r(h, "skills/a.md"), "A")
            self.assertEqual(self.r(h, "skills/b.md"), "B")

    def test_conflict_newer_wins_loser_saved(self):
        self.w(self.a, "SOUL.md", "base"); self.cycle()
        now = time.time()
        self.w(self.a, "SOUL.md", "from-a", now - 100)
        self.w(self.b, "SOUL.md", "from-b", now)
        self.run_sync("a"); self.run_sync("b"); self.run_sync("a")
        self.assertEqual(self.r(self.a, "SOUL.md"), "from-b")
        self.assertEqual(self.r(self.b, "SOUL.md"), "from-b")
        # b detects the conflict (a pushed first); the loser copy lives in b
        saved = os.listdir(os.path.join(self.b, "sync-conflicts"))
        self.assertEqual(len(saved), 1)
        self.assertEqual(self.r(self.b, "sync-conflicts/" + saved[0]), "from-a")

    def test_delete_propagates_only_if_synced(self):
        self.w(self.a, "skills/d.md", "D"); self.cycle()
        os.remove(os.path.join(self.a, "skills/d.md")); self.cycle()
        self.assertIsNone(self.r(self.sh, "skills/d.md"))
        self.assertIsNone(self.r(self.b, "skills/d.md"))
        self.assertIn("skills/d.md", json.load(open(os.path.join(self.sh, ".tombstones.json"))))
        # shared dir wiped without tombstone: local copy is restored, not deleted
        self.w(self.a, "skills/k.md", "K"); self.cycle()
        os.remove(os.path.join(self.sh, "skills/k.md")); self.cycle()
        self.assertEqual(self.r(self.a, "skills/k.md"), "K")
        self.assertEqual(self.r(self.sh, "skills/k.md"), "K")

    def test_exclusions(self):
        for rel in ("state.db", "skills/x.db", "skills/x.db-wal", "skills/y.sqlite3",
                    "sessions/s.md", "logs/l.md", "cron/c.md", ".env", "auth.json",
                    "profiles/p/auth.json", "profiles/p/config.yaml", "config.yaml",
                    "skills/__pycache__/m.md", "skills/f.lock", "profiles/p/state.db"):
            self.w(self.a, rel, "x")
        self.w(self.a, "skills/ok.md", "ok")
        self.cycle()
        synced = sorted(os.path.relpath(os.path.join(d, f), self.sh)
                        for d, _, fs in os.walk(self.sh) for f in fs
                        if not f.startswith("."))
        self.assertEqual(synced, ["skills/ok.md"])
        self.assertIsNone(self.r(self.b, "state.db"))

    def test_status_and_symlink_ignored(self):
        os.symlink("/etc/hostname", os.path.join(self.a, "SOUL.md"))
        self.assertIn("pending=0", self.run_sync("a", "status"))
        self.run_sync("a")
        self.assertIsNone(self.r(self.sh, "SOUL.md"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
