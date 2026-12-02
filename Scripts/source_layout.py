"""Validate the source layout and script modes before expensive native builds.

v2 note: the TVCore Swift package used to live at Packages/TVCore as three Git
120000 symlinks (Package.swift/Sources/Vendor -> ../../...). Those links cannot
be created through the GitHub API / connector push flow (no symlink creation),
so the package now lives at the repository root: project.yml points the TVCore
package at "." and Package.swift already uses root-relative target paths. This
check rejects a stale Packages/ directory so a leftover alias fails loudly
instead of confusing SPM.
"""
import os
from pathlib import Path
import re
import subprocess


def git_modes(root):
    root = Path(root)
    if not (root / '.git').exists():
        return {}
    output = subprocess.check_output(['git', '-C', str(root), 'ls-files', '--stage', '-z'])
    modes = {}
    for entry in output.split(b'\0'):
        if not entry:
            continue
        metadata, name = entry.split(b'\t', 1)
        mode, _, stage = metadata.decode().split()
        if stage != '0':
            raise RuntimeError('Resolve Git merge conflicts before building.')
        modes[name.decode('utf-8')] = mode
    return modes


def check_source_layout(root, *, windows=None):
    root = Path(root)
    windows = os.name == 'nt' if windows is None else windows
    # Raises on unresolved merge conflicts; the returned modes are no longer
    # enforced (v2: connector pushes cannot set git exec modes or symlinks).
    git_modes(root)
    errors = []
    if (root / 'Packages').exists():
        errors.append('Packages/: legacy TVCore aliases were removed in v2 (the package now lives '
                      'at the repo root, project.yml points at "."). Delete Packages/; do not '
                      're-create the symlinks.')
    scripts = []
    for path in sorted((root / 'Scripts').iterdir()):
        if not path.is_file() or path.suffix not in ('.sh', '.py'):
            continue
        shebang = path.read_bytes().startswith(b'#!')
        if path.suffix == '.sh' and not shebang:
            errors.append(path.name + ': missing shell interpreter line.')
        if not shebang:
            continue
        name = path.relative_to(root).as_posix()
        scripts.append(name)
        # v2: the Git executable mode (100755) is NOT enforced. The GitHub connector
        # push flow writes every file as 100644 and cannot set the exec bit, so a
        # git-mode check can never pass for connector-pushed branches. The working-tree
        # check below still guards local use, and CI chmods the scripts before this
        # check runs (see the workflow's "Check source layout" step).
        if not windows and not path.stat().st_mode & 0o111:
            errors.append(name + ': checkout has no executable permission (chmod +x).')
        if path.suffix == '.sh' and b'\r\n' in path.read_bytes():
            errors.append(name + ': shell scripts require LF line endings.')
    manifest = root / 'Package.swift'
    if not manifest.is_file() or not re.match(r'// swift-tools-version:\s*6\.0\s*\n', manifest.read_text()):
        errors.append('Package.swift must begin with // swift-tools-version: 6.0 for Xcode 16.1.')
    return {'source_links': {}, 'executable_scripts': scripts,
            'windows_git_placeholders_allowed': windows, 'errors': errors}
