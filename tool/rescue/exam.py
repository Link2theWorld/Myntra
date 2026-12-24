"""Walks the manual's recovery steps with the released app, for real."""

import argparse
import os
import sys
import threading
import traceback
from pathlib import Path

import bench


def main():
    bench.throwaway()
    options = argparse.ArgumentParser()
    for name in ('package', 'repair', 'docs', 'before', 'out'):
        options.add_argument(f'--{name}', required=True, type=Path)
    options.add_argument('--portable', type=Path)
    given = options.parse_args()
    given.out.mkdir(parents=True, exist_ok=True)
    exam = bench.Exam(given.out.resolve())
    common = (
        *(exam, given.package.resolve(), given.repair.resolve()),
        *(given.docs.resolve(), given.before.resolve()),
    )
    if os.name == 'nt':
        import win

        machine = win.Win(*common, given.portable.resolve())
    else:
        import mac

        machine = mac.Mac(*common)

    def too_long():
        exam.say('没过 超过了时限，直接收拾')
        machine.reset()
        os._exit(2)

    limit = threading.Timer(int(os.environ.get('LIMIT', '2100')), too_long)
    limit.daemon = True
    limit.start()
    try:
        machine.walk()
    except Exception:
        exam.check('考题自己没出错', False, traceback.format_exc())
    finally:
        machine.reset()
    exam.close()
    sys.exit(1 if exam.failures else 0)


if __name__ == '__main__':
    main()
