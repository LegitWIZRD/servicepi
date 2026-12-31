"""Top-level scripts must be 100755 in git, or fresh clones cannot run them."""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_top_level_scripts_are_executable():
    out = subprocess.check_output(['git', 'ls-files', '-s'], cwd=ROOT, text=True)
    bad = []
    for line in out.splitlines():
        mode, _sha, path = line.split(None, 2)
        rest = path[len('scripts/'):] if path.startswith('scripts/') else ''
        if rest and '/' not in rest and rest.rsplit('.', 1)[-1] in ('sh', 'py') and mode != '100755':
            bad.append(path)
    assert not bad, 'top-level scripts not 100755: %s' % bad
