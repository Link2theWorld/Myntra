"""The recovery commands, as the manual prints them."""

import re
import sys
import textwrap
from pathlib import Path

PAGES = (
    'README_zh_CN.md',
    'README_yue.md',
    'README.md',
    'README_ru.md',
    'docs/KILL_SWITCH_AND_RECOVERY.md',
    'llms-full.txt',
)
FENCES = {'Windows': 'powershell', 'macOS': 'bash'}
REPLIES = {
    'Windows': ('`os error 5`', 'MyntraRepair-windows-amd64.exe'),
    'macOS': ('`command not found`', 'MyntraRepair-macos.zip'),
}
HELPER = 'MyntraConcordHelper'


def _segments(text, system):
    starts = rf'^(?:- \*\*{system}:?\*\*|### {system}$)'
    for start in re.finditer(starts, text, re.M):
        rest = text[start.end() :]
        end = re.search(r'^(?:- \*\*|#{1,4} )', rest, re.M)
        yield rest[: end.start()] if end else rest


def command(root, page, system):
    text = (Path(root) / page).read_text(encoding='utf-8')
    for segment in _segments(text, system):
        fence = re.search(
            rf'^[ \t]*```{FENCES[system]}\n(.*?)^[ \t]*```', segment, re.M | re.S
        )
        if fence:
            return textwrap.dedent(fence[1]).strip()
        for code in re.findall(r'`([^`\n]+)`', segment):
            if HELPER in code and ' ' in code:
                return code
    raise LookupError(f'{page} has no command for {system}')


def commands(root, system):
    return {page: command(root, page, system) for page in PAGES}


def silent(root, system):
    """The pages that leave out what the window may answer, or what to do then."""
    missing = []
    for page in PAGES:
        text = (Path(root) / page).read_text(encoding='utf-8')
        told = ' '.join(_segments(text, system))
        missing += [(page, reply) for reply in REPLIES[system] if reply not in told]
    return missing


def former(root, system):
    """The lines the manual gave before, which this exam also runs once."""
    text = (Path(root) / 'docs/KILL_SWITCH_AND_RECOVERY.md').read_text(
        encoding='utf-8'
    )
    segment = next(_segments(text, system))
    fence = re.search(
        rf'^[ \t]*```{FENCES[system]}\n(.*?)^[ \t]*```', segment, re.M | re.S
    )
    lines = textwrap.dedent(fence[1]).strip().splitlines()
    inline = [
        code
        for code in re.findall(r'`([^`\n]+)`', segment)
        if code.startswith('sudo MyntraCore')
    ]
    return inline + lines


if __name__ == '__main__':
    for name in FENCES:
        found = commands(sys.argv[1], name)
        for page, line in found.items():
            print(f'{name} {page}: {line}')
        if len(set(found.values())) != 1:
            sys.exit(f'the pages differ on {name}')
        if missing := silent(sys.argv[1], name):
            sys.exit(f'left out: {missing}')
