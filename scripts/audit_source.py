#!/usr/bin/env python3
"""Inventory versioned source and trace Dart directives; never deletes files.

Reachability is a review aid, not deletion authority: tests, conditional imports,
manifest entries, build source sets, generated registration and runtime paths
must also be checked. No file contents or local credentials are emitted.
"""
import argparse
import collections
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parent.parent
SOURCE_EXTENSIONS = set('.dart .kt .java .rs .py .c .cpp .h .hpp .cc .swift .m .mm .S .asm .js'.split())
DIRECTIVE = re.compile(r"(?:^|\n)\s*(?:import|export|part(?!\s+of))\s+([\'\"][^\'\"\n]+[\'\"][^;]*);", re.MULTILINE)
QUOTED = re.compile(r"['\"]([^'\"]+)['\"]")


def versioned_files(revision=None):
    args = ['git', 'ls-tree', '-r', '--name-only', '-z', revision] if revision else ['git', 'ls-files', '--cached', '--others', '--exclude-standard', '-z']
    paths = subprocess.check_output(args, cwd=ROOT).decode().split('\0')
    return sorted({p for p in paths if p and (revision or (ROOT / p).is_file())})


def role(path):
    if path.startswith(('test/', 'integration_test/')) or '/src/test/' in path or '/src/androidTest/' in path:
        return 'test-or-fixture'
    if path.startswith(('third_party/', 'youtube-dl-master/', 'caption extractor android/')) or '/vendor/' in path or '/_deps/' in path:
        return 'vendored-source-or-license'
    if path.endswith('.g.dart'):
        return 'generated-source-retained'
    if path.startswith(('lib/', 'android/app/src/', 'rust_backend/crates/')):
        return 'application-source-or-resource'
    return 'tooling-configuration-or-documentation'


def inventory():
    paths = versioned_files()
    edges = {}
    package_users = collections.defaultdict(list)
    for name in paths:
        if not name.endswith('.dart') or not name.startswith(('lib/', 'test/', 'integration_test/', 'scripts/')):
            continue
        refs = []
        for directive in DIRECTIVE.findall((ROOT / name).read_text()):
            for uri in QUOTED.findall(directive):
                if uri.startswith('package:'):
                    package = uri[8:].split('/')[0]
                    package_users[package].append(name)
                if uri.startswith('package:muses/'):
                    refs.append('lib/' + uri[len('package:muses/'):])
                elif ':' not in uri and uri.endswith('.dart'):
                    refs.append(os.path.normpath(str(Path(name).parent / uri)))
        edges[name] = sorted(set(refs))
    reachable, pending = set(), ['lib/main.dart']
    while pending:
        name = pending.pop()
        if name not in reachable:
            reachable.add(name)
            pending.extend(edges.get(name, []))
    lib = {p for p in edges if p.startswith('lib/')}
    consumers = collections.defaultdict(list)
    for source, targets in edges.items():
        for target in targets:
            consumers[target].append(source)
    return {
        'definition': 'Versioned and non-ignored project files; generated caches excluded. Candidate lists require manual runtime review.',
        'source_extensions': sorted(SOURCE_EXTENSIONS),
        'file_count': len(paths),
        'source_file_count': sum(Path(p).suffix in SOURCE_EXTENSIONS for p in paths),
        'files_by_top_level': dict(sorted(collections.Counter(p.split('/')[0] for p in paths).items())),
        'files': [{'path': p, 'role': role(p)} for p in paths],
        'dart_app_reachable': sorted(reachable),
        'dart_not_reachable_from_main': [{'path': p, 'directive_consumers': sorted(consumers[p])} for p in sorted(lib - reachable)],
        'dart_missing_local_directives': [{'source': source, 'target': target} for source, targets in edges.items() for target in targets if not (ROOT / target).is_file()],
        'package_imports': {p: sorted(set(users)) for p, users in sorted(package_users.items())},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--baseline', help='Git checkpoint to count using the same source definition')
    args = parser.parse_args()
    report = inventory()
    if args.baseline:
        original = versioned_files(args.baseline)
        report['baseline'] = {'revision': args.baseline, 'file_count': len(original), 'source_file_count': sum(Path(p).suffix in SOURCE_EXTENSIONS for p in original), 'files': [{'path': p, 'role': role(p)} for p in original]}
    content = json.dumps(report, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(content)
    else:
        print(content, end='')


if __name__ == '__main__':
    main()
