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
WHERE, ELSEWHERE, LEFTOVER = 'sc.exe qc ', 'pushd "', 'sc.exe delete '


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


def _windows(root, page):
    text = (Path(root) / page).read_text(encoding='utf-8')
    return '\n'.join(_segments(text, 'Windows'))


def typed(root, page):
    """The lines for somebody who has nothing but a phone to read them from."""
    told = _windows(root, page)
    fences = re.findall(r'^[ \t]*```powershell\n(.*?)^[ \t]*```', told, re.M | re.S)
    if len(fences) > 1:
        return tuple(textwrap.dedent(fences[1]).strip().splitlines())
    codes = re.findall(r'`([^`\n]+)`', told)
    lines = tuple(code for code in codes if re.match(r'cd "|\.\\', code))
    if lines:
        return lines
    raise LookupError(f'{page} has nothing to type')


def inline(root, page, start):
    for code in re.findall(r'`([^`\n]+)`', _windows(root, page)):
        if code.startswith(start):
            return code
    raise LookupError(f'{page} has no {start}')


def by_hand(root):
    """What each page has typed on Windows."""
    return {
        page: (
            typed(root, page),
            inline(root, page, WHERE),
            inline(root, page, ELSEWHERE),
            inline(root, page, LEFTOVER),
        )
        for page in PAGES
    }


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
    found = by_hand(sys.argv[1])
    for page, lines in found.items():
        print(f'typed {page}: {lines}')
    if len(set(found.values())) != 1:
        sys.exit('the pages differ on what to type')
