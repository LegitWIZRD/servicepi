"""Regression tests for the --folder storage fallback in setup-nvme-storage.sh
and the folder guard in uninstall.sh. Dry-run only: nothing is formatted,
mounted, or written, and dry runs do not require root. Stdlib only.
"""
import json, os, subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SETUP = REPO / 'scripts' / 'setup-nvme-storage.sh'
UNINSTALL = REPO / 'scripts' / 'uninstall.sh'

def run_setup(*args, env=None):
    full_env = dict(os.environ); full_env.pop('SERVICEPI_STORAGE_FOLDER', None)
    if env: full_env.update(env)
    return subprocess.run(['bash', str(SETUP), *args], capture_output=True, text=True, env=full_env)

def test_folder_dry_run_accepts_existing_folder(tmp_path):
    result = run_setup('--folder', str(tmp_path), '--dry-run')
    assert result.returncode == 0, result.stderr
    assert f'{tmp_path}/docker' in result.stdout
    assert 'no formatting' in result.stdout

def test_folder_dry_run_accepts_env_var(tmp_path):
    result = run_setup('--dry-run', env={'SERVICEPI_STORAGE_FOLDER': str(tmp_path)})
    assert result.returncode == 0, result.stderr
    assert f'{tmp_path}/docker' in result.stdout


import pytest


@pytest.mark.parametrize('bad', ['relative/path', '/', '/boot', '/etc', '/var', '/opt', '/var/lib/docker', '/opt/servicepi/data', '/nonexistent-parent-xyz/data'])
def test_folder_dry_run_rejects_unsafe_paths(bad):
    assert run_setup('--folder', bad, '--dry-run').returncode != 0, bad


def test_folder_dry_run_rejects_file(tmp_path):
    target = tmp_path / 'a-file'
    target.write_text('x')
    assert run_setup('--folder', str(target), '--dry-run').returncode != 0


def test_folder_missing_value_fails():
    assert run_setup('--folder').returncode != 0
    assert run_setup('--folder', '--dry-run').returncode != 0


def test_help_documents_folder():
    result = run_setup('--help')
    assert result.returncode == 0
    assert '--folder' in result.stdout
    assert 'SERVICEPI_STORAGE_FOLDER' in result.stdout

def _extract_detection(tmp_path):
    src = UNINSTALL.read_text()
    funcs = src[src.index('configured_data_root()'):src.index('validate_storage_target()')]
    target = tmp_path / 'funcs.sh'
    target.write_text(funcs)
    return target


def test_uninstall_detects_folder_storage(tmp_path):
    funcs = _extract_detection(tmp_path)
    daemon = tmp_path / 'daemon.json'
    daemon.write_text(json.dumps({'data-root': '/mnt/data/docker'}))
    env = dict(os.environ, DOCKER_DAEMON_CONFIG=str(daemon), NVME_MOUNT_POINT='/opt/docker-storage')
    result = subprocess.run(['bash', '-c', '. ' + str(funcs) + '; is_folder_storage'], capture_output=True, text=True, env=env)
    assert result.returncode == 0, result.stderr


def test_uninstall_detects_nvme_storage(tmp_path):
    funcs = _extract_detection(tmp_path)
    daemon = tmp_path / 'daemon.json'
    daemon.write_text(json.dumps({'data-root': '/opt/docker-storage/docker'}))
    env = dict(os.environ, DOCKER_DAEMON_CONFIG=str(daemon), NVME_MOUNT_POINT='/opt/docker-storage')
    result = subprocess.run(['bash', '-c', '. ' + str(funcs) + '; is_folder_storage'], capture_output=True, text=True, env=env)
    assert result.returncode != 0
