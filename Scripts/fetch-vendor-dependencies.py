#!/usr/bin/env python3
"""Retrieve pinned dependency inputs, preserving their upstream SHA-256 values."""
import json
from pathlib import Path

from build_validation import sha256
from verified_download import download_verified

ROOT = Path(__file__).resolve().parent.parent


def digest(path):
    return sha256(path)


def main():
    lock = json.loads((ROOT / 'Vendor/dependency-downloads.json').read_text())
    for item in lock['archives']:
        target = ROOT / item['path']
        if not target.resolve().is_relative_to(ROOT):
            raise SystemExit('Invalid dependency path')
        if target.is_file() and digest(target) == item['sha256']:
            print('Ready: ' + item['path'])
            continue
        download_verified(item['url'], item['sha256'], target)
        print('Prepared: ' + item['path'])


if __name__ == '__main__':
    main()
