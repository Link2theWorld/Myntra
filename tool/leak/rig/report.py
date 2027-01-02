"""Puts results side by side, a path a row.

    python report.py <folder holding results.json files>
"""
import json
import pathlib
import sys

SYSTEMS = {'linux': 'Linux', 'win32': 'Windows', 'darwin': 'Mac'}


def cell(result):
    if result is None:
        return '没跑'
    if not result['valid']:
        return '没测成'
    if result['key'] == 'switches_while_connecting':
        return '最后连上了' if result['connected'] else '点的连接丢了，一直没连上'
    count = sum(result['direct'].values())
    ending = '' if result['connected'] else '，最后没连上'
    if not count:
        silent = result['longest_without']
        return ('不漏' + (f'，{silent:.0f} 秒上不了网' if silent >= 1 else '') + ending)
    if result['lasts_to_the_end']:
        return f"第 {result['first']:.1f} 秒起一直漏（看了 {result['watched']:.0f} 秒，{count} 个）{ending}"
    return f"漏 {result['last'] - result['first']:.1f} 秒，{count} 个{ending}"


def main():
    found, rows, columns = {}, {}, []
    for file in sorted(pathlib.Path(sys.argv[1]).glob('**/results.json')):
        run = json.loads(file.read_text())
        if run['platform'] not in SYSTEMS:
            continue
        column = (run['platform'], run['label'])
        columns.append(column)
        for result in run['results']:
            rows.setdefault(result['key'], (result['number'], result['title'], result['expects']))
            found[result['key'], column] = result
    columns.sort(key=lambda column: (list(SYSTEMS).index(column[0]), column[1] != 'released'))
    names = {'released': '5.2.0', 'dev': 'dev'}
    print('| 路 | 做什么 | 该怎样 | ' + ' | '.join(f'{SYSTEMS[system]} {names.get(label, label)}' for system, label in columns) + ' |')
    print('|---' * (3 + len(columns)) + '|')
    wanted = {'blocked': '不漏', 'open': '你自己选的，直连没错', 'heard': '必须收到', 'arrives': '最后连上，连上以后不漏'}
    for key, (number, title, expects) in rows.items():
        cells = [cell(found.get((key, column))) for column in columns]
        print(f'| {number} | {title} | {wanted[expects]} | ' + ' | '.join(cells) + ' |')


if __name__ == '__main__':
    main()
