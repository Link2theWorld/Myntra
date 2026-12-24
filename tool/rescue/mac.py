"""The walk on macOS."""

import os
import re
import secrets
import shutil
import subprocess
import time
from pathlib import Path

import bench
import manual
from bench import BUNDLE, CUT, DIRECT, NAME, PROXIED, run

APP = Path(f'/Applications/{NAME}.app')
INSIDE = APP / 'Contents/MacOS'
TRASH = Path.home() / '.Trash'
HOME = Path.home() / 'Library/Application Support' / BUNDLE
SUPPORT = Path('/Library/Application Support')
JOB = f'system/{BUNDLE}.helper'
DAEMON = f'/Library/LaunchDaemons/{BUNDLE}.helper.plist'
BOOT_JOB = 'system/io.github.link2theworld.myntra.bootguard'
BOOT_DAEMON = '/Library/LaunchDaemons/io.github.link2theworld.myntra.bootguard.plist'
ANCHOR = 'com.apple/250.MyntraKillSwitch'
TOKEN = '/var/run/myntra-killswitch.token'
SOCKET = '/var/run/myntra-concord-helper.sock'
CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
ADMIN, PLAIN = 'rescueadmin', 'rescueplain'
KNOCK = r'''
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
int main(void) {
  struct sockaddr_un at = {.sun_family = AF_UNIX};
  strcpy(at.sun_path, "/var/run/myntra-concord-helper.sock");
  int line = socket(AF_UNIX, SOCK_STREAM, 0);
  if (connect(line, (struct sockaddr *)&at, sizeof at)) { perror("connect"); return 1; }
  const char ask[] = "POST /guard/strict HTTP/1.1\r\nHost: MyntraConcordHelper\r\n"
      "Content-Type: application/json\r\nContent-Length: 10\r\nConnection: close\r\n\r\n"
      "{\"lan\":[]}";
  write(line, ask, sizeof ask - 1);
  char part[4096];
  for (ssize_t n; (n = read(line, part, sizeof part)) > 0;) fwrite(part, 1, n, stdout);
  return 0;
}
'''


def root(*command, **options):
    return run('sudo', '-n', *command, **options)


class Mac:
    system = 'macOS'

    def __init__(self, exam, package, repair, docs, before):
        self.exam, self.package, self.repair = exam, package, repair
        self.docs, self.before = docs, before
        self.keep = exam.folder.parent / 'rescue-keep'
        self.node = bench.Node()
        self.app = None
        self.passwords = {name: secrets.token_hex(12) for name in (ADMIN, PLAIN)}
        self.command = ''

    # What a person has and does.

    def install(self):
        if APP.exists():
            return
        if not (self.keep / f'{NAME}.app').exists():
            self.keep.mkdir(parents=True, exist_ok=True)
            mount = self.keep / 'mount'
            mount.mkdir()
            code, said = run(
                *('hdiutil', 'attach', self.package, '-nobrowse', '-readonly'),
                *('-noautoopen', '-mountpoint', mount),
                seconds=180,
            )
            if code != 0:
                raise RuntimeError(said)
            run('ditto', mount / f'{NAME}.app', self.keep / f'{NAME}.app')
            run('hdiutil', 'detach', mount)
        run('ditto', self.keep / f'{NAME}.app', APP)

    def install_helper(self):
        code, said = root(
            INSIDE / bench.HELPER, 'install', '--owner-uid', str(os.getuid())
        )
        if code != 0:
            raise RuntimeError(f'the helper was not installed: {said}')

    def launch(self):
        log = open(self.exam.folder / 'app.txt', 'ab')
        self.app = subprocess.Popen(
            [str(INSIDE / NAME)],
            env={**os.environ, 'FLCLASH_ACCEPT_DISCLAIMER': '1'},
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=log,
            start_new_session=True,
        )

    def _gone(self, seconds):
        if self.app is None:
            return True
        try:
            self.app.wait(seconds)
        except subprocess.TimeoutExpired:
            return False
        self.app = None
        return True

    def quit(self):
        script = (
            'ObjC.import("AppKit"); const apps = $.NSRunningApplication'
            f'.runningApplicationsWithBundleIdentifier("{BUNDLE}").js;'
            'apps.map((app) => app.terminate).length'
        )
        code, said = run('osascript', '-l', 'JavaScript', '-e', script, seconds=20)
        quit_itself = self._gone(25)
        self.exam.check('软件能正常退出', quit_itself, f'{code} {said}')
        if not quit_itself:
            self.kill()

    def kill(self):
        run('pkill', '-9', '-x', NAME)
        self._gone(10)

    def trash(self):
        there = TRASH / f'{NAME}.app'
        shutil.rmtree(there, ignore_errors=True)
        TRASH.mkdir(exist_ok=True)
        try:
            os.rename(APP, there)
        except OSError as error:
            self.exam.say(f'拖不进废纸篓（{error}），改用管理员身份')
            root('mv', APP, there)

    def strict_on(self):
        """Asks the helper as the app does; it only listens to the app's place."""
        source, built = self.keep / 'knock.c', self.keep / 'knock'
        if not built.exists():
            source.write_text(KNOCK)
            code, said = run('clang', '-o', built, source)
            if code != 0:
                raise RuntimeError(said)
        there = INSIDE / f'{NAME} Dev'
        shutil.copy(built, there)
        try:
            for _ in range(40):
                code, said = run(there)
                if code == 0:
                    break
                time.sleep(0.25)
        finally:
            there.unlink()
        answer = said.split('\r\n\r\n')[-1].strip()
        if not self.exam.check('严格模式打开了', '"strict":true' in answer, answer):
            raise RuntimeError('strict mode is not on')

    def connect(self, strict=True, system_proxy=False, quietly=False):
        self.install()
        self.install_helper()
        bench.seed(HOME, self.node.port, system_proxy)
        if strict:
            self.strict_on()
        self.launch()
        what = '连上了，网走的是假服务器'
        connected = self.exam.expect(PROXIED, what, seconds=60)
        if not connected:
            self.shot('没连上')
            raise RuntimeError('the app did not connect')
        for _ in range(40):
            if self.rules() and bool(self.proxies()) == system_proxy:
                break
            time.sleep(0.3)
        if not quietly:
            self.exam.say(f'现状：{self.state()}')

    def shot(self, name):
        run('screencapture', '-x', self.exam.folder / f'{name}.png', seconds=20)

    # What is on the machine.

    def rules(self):
        _, said = root('pfctl', '-a', ANCHOR, '-sr')
        lines = [line for line in said.splitlines() if re.match('(pass|block) ', line)]
        return len(lines)

    def job(self, name=JOB):
        code, said = root('launchctl', 'print', name)
        if code != 0:
            return '没有'
        found = re.search(r'^\s*state = (.*)$', said, re.M)
        return found[1] if found else '有'

    def traces(self):
        found = []
        for path in (DAEMON, BOOT_DAEMON, TOKEN, SOCKET):
            if root('test', '-e', path)[0] == 0:
                found.append(path)
        for folder in ('Myntra', 'Myntra Concord'):
            _, said = root('find', SUPPORT / folder, '-print')
            found += [line for line in said.splitlines() if line.startswith('/')]
        return found

    def proxies(self):
        _, said = run('scutil', '--proxy')
        return re.findall(r'(\w+Enable) : 1', said)

    def state(self):
        _, enabled = root('pfctl', '-s', 'info')
        _, names = run('pgrep', '-lf', f'{NAME}|{bench.HELPER}|concord')
        return {
            '系统服务': self.job(),
            '开机守护': self.job(BOOT_JOB),
            '拦截规则条数': self.rules(),
            '防火墙': ''.join(re.findall(r'^Status: (\w+)', enabled, re.M)),
            '系统代理': self.proxies(),
            '留下的东西': self.traces(),
            '还在跑': len([1 for line in names.splitlines() if 'pgrep' not in line]),
        }

    def clean(self, what='执行后不留东西', proxies=()):
        state = self.state()
        folders = {str(SUPPORT / 'Myntra'), str(SUPPORT / 'Myntra Concord')}
        self.exam.say(f'执行后：{state}')
        self.exam.check(f'{what}：系统服务没了', state['系统服务'] == '没有')
        self.exam.check(f'{what}：开机守护没了', BOOT_DAEMON not in state['留下的东西'])
        self.exam.check(f'{what}：拦截规则没了', state['拦截规则条数'] == 0)
        self.exam.check(
            f'{what}：没有留下文件（空文件夹不算）',
            set(state['留下的东西']) <= folders,
            state['留下的东西'],
        )
        self.exam.check(
            f'{what}：系统代理', set(state['系统代理']) == set(proxies), state['系统代理']
        )

    # The window.

    def paste(self, text, account=ADMIN, seconds=90):
        import window_macos

        window = window_macos.Window(account, self.passwords[account])
        try:
            self.exam.say(f'在“终端”里（账户 {account}）粘贴：{text}')
            lines = window.run(text, seconds)
        finally:
            window.close()
        self.exam.shows(lines)
        return lines

    def accounts(self):
        for name, password in self.passwords.items():
            extra = ['-admin'] if name == ADMIN else []
            code, said = root(
                *('sysadminctl', '-addUser', name, '-password', password, *extra),
                seconds=120,
            )
            said = said.replace(password, '***')
            self.exam.say(f'新建账户 {name}：{code} {said.splitlines()[-1:]}')
            root('sh', '-c', f'touch ~{name}/.zshrc && chown {name} ~{name}/.zshrc')
        _, groups = run('id', '-Gn', ADMIN)
        self.exam.check('管理员账户是管理员', 'admin' in groups.split())
        rule = self.keep / 'sudoers'
        rule.write_text(f'{ADMIN} ALL=(ALL) PASSWD: ALL\n')
        root(
            *('sh', '-c', 'visudo -cf "$1" && install -m 440 "$1" "$2"', 'sh'),
            *(rule, '/etc/sudoers.d/zz-rescue'),
        )
        lines = self.paste('sudo whoami')
        asks = lines == ['Password:', 'root']
        self.exam.check('和普通的苹果电脑一样，要输开机密码', asks, lines)

    def reboot(self):
        """The kernel forgets pf's rules at a restart, and launchd starts anew."""
        root('launchctl', 'bootout', JOB)
        root('launchctl', 'bootout', BOOT_JOB)
        root('pfctl', '-a', ANCHOR, '-F', 'all')
        root('pfctl', '-d')
        root('rm', '-f', TOKEN, SOCKET)
        time.sleep(2)
        opened = bench.ask()
        for daemon in (BOOT_DAEMON, DAEMON):
            if root('test', '-e', daemon)[0] == 0:
                root('launchctl', 'bootstrap', 'system', daemon)
        time.sleep(4)
        self.exam.say(f'假装重启：规则清掉时{opened}，开机要做的都做完了')

    def reset(self):
        self.kill()
        root('launchctl', 'bootout', BOOT_JOB)
        helper = self.keep / f'{NAME}.app/Contents/MacOS' / bench.HELPER
        if helper.exists():
            root(helper, 'uninstall')
            time.sleep(1)
            root(helper, '--release-kill-switch')
        self.proxies_off()
        shutil.rmtree(APP, ignore_errors=True)

    def proxies_off(self):
        _, said = run('networksetup', '-listallnetworkservices')
        for service in said.splitlines()[1:]:
            for kind in ('webproxy', 'securewebproxy', 'socksfirewallproxy', 'autoproxy'):
                root('networksetup', f'-set{kind}state', service.lstrip('*'), 'off')

    # The questions.

    def prepare(self):
        _, version = run('sw_vers')
        self.exam.say(' '.join(version.split()))
        found = manual.commands(self.docs, self.system)
        self.command = next(iter(found.values()))
        self.exam.say(f'说明书里的命令：{self.command}')
        same = len(set(found.values())) == 1
        self.exam.check('六份说明书里的命令一字不差', same, list(found))
        missing = manual.silent(self.docs, self.system)
        self.exam.check('六份说明书都写了窗口可能回什么、该怎么办', not missing, missing)
        self.exam.expect(DIRECT, '一开始能直接上网')
        self.exam.say(f'一开始：{self.state()}')
        self.keep.mkdir(parents=True, exist_ok=True)
        self.accounts()
        self.install()
        self.install_helper()
        self.launch()
        settings = HOME / 'shared_preferences.json'
        for _ in range(150):
            if settings.exists() and 'flutter.config' in settings.read_text('utf-8'):
                break
            time.sleep(0.2)
        time.sleep(5)
        self.exam.check('软件开得起来', (HOME / 'database.sqlite').exists())
        self.kill()
        self.reset()

    def strict_then_trashed(self):
        self.connect(system_proxy=True)
        self.exam.check('系统代理开着', bool(self.proxies()), self.proxies())
        self.quit()
        self.exam.check('正常退出会关掉系统代理', not self.proxies(), self.proxies())
        self.exam.cut('开着严格模式退出，网是断的')
        self.trash()
        time.sleep(2)
        self.exam.cut('没卸载就把软件拖进废纸篓，网还是断的')
        self.exam.say(f'删掉以后：{self.state()}')
        for line in manual.former(self.before, self.system):
            self.paste(line)
        self.exam.cut('照原来的说明书做完，网还是断的')
        self.paste(self.command, PLAIN)
        self.exam.cut('不是管理员的账户执行，网还是断的')
        self.rescue('管理员账户')
        self.clean()
        self.paste(self.command)
        self.exam.expect(DIRECT, '再执行一遍，网还是通的')
        self.reboot()
        self.exam.expect(DIRECT, '重启以后网还是通的')

    def rebooted_first(self):
        self.connect()
        self.kill()
        self.trash()
        self.reboot()
        self.exam.cut('删掉软件再重启，网还是断的')
        self.exam.say(f'重启以后：{self.state()}')
        self.rescue('重启以后')
        self.clean()

    def still_installed(self):
        self.connect()
        self.quit()
        self.exam.cut('退出后网是断的')
        self.rescue('软件还在、没开着的时候')
        self.clean()
        self.connect(strict=False)
        self.exam.say('软件重新打开、重新授权后又连得上')

    def still_running(self, rounds):
        blocked = 0
        for turn in range(1, rounds + 1):
            self.connect(quietly=True)
            time.sleep(turn * 0.7 % 5)
            watch = bench.Watch()
            self.paste(self.command)
            time.sleep(12)
            seen = watch.stop()
            final = bench.ask()
            helper = root('test', '-e', SUPPORT / NAME / bench.HELPER)[0] == 0
            self.exam.say(
                f'第 {turn} 次：{seen}；最后{final}，拦截规则 {self.rules()} 条，'
                f'系统服务{self.job()}，能撤拦截的程序{"还在" if helper else "没了"}'
            )
            if final != DIRECT:
                blocked += 1
            if turn == 1:
                self.shot('软件还开着时执行')
                self.exam.say(f'第 1 次执行后：{self.state()}')
            self.reset()
            self.exam.expect(DIRECT, '收拾完网是通的')
        self.exam.check(
            f'软件还开着时执行 {rounds} 次，没有一次又断回去', blocked == 0, blocked
        )

    def slow_hands(self):
        """The app puts the block back between the two halves of the line."""
        slow = self.command.replace('&& sudo', '&& sleep 12 && sudo')
        self.connect(quietly=True)
        self.paste(slow)
        time.sleep(8)
        final = bench.ask()
        self.exam.say(
            f'软件还开着、两步之间故意隔 12 秒：最后{final}，拦截规则 {self.rules()} 条'
        )
        if final == DIRECT:
            return
        self.kill()
        self.trash()
        self.paste(self.command)
        self.exam.say(f'关掉软件再执行一遍：{bench.ask()}')
        self.repair_tool()

    def system_proxy_left(self):
        self.connect(strict=False, system_proxy=True)
        self.exam.check('系统代理开着', bool(self.proxies()), self.proxies())
        self.node.asked.clear()
        self.browse()
        asked = any(bench.NAMED in line for line in self.node.asked)
        self.exam.check('这时浏览器走的是假服务器', asked)
        left = self.proxies()
        self.kill()
        self.trash()
        self.exam.cut('没开严格模式，连着的时候硬关再删，网是断的')
        self.rescue('没开严格模式')
        self.clean('没开严格模式', left)
        page = self.browse()
        self.exam.check('系统代理还开着，浏览器打不开网页', page != DIRECT, page)
        self.proxies_off()
        time.sleep(1)
        page = self.browse()
        self.exam.check('照说明书关掉系统代理，浏览器打得开网页', page == DIRECT, page)

    def browse(self):
        return bench.browse(CHROME, self.keep / f'chrome-{time.time_ns()}')

    def helper_gone(self):
        self.connect()
        self.quit()
        self.trash()
        root('launchctl', 'bootout', JOB)
        root('rm', '-rf', SUPPORT / NAME)
        self.exam.cut('连系统服务的文件夹也删了，网还是断的')
        self.paste(self.command)
        self.exam.cut('没有系统服务可用，命令撤不掉')
        self.repair_tool()

    def rescue(self, who):
        lines = self.paste(self.command)
        self.exam.check('除了问密码，什么都没显示', lines == ['Password:'], lines)
        self.exam.expect(DIRECT, f'{who}执行后网恢复了')
        self.exam.expect(DIRECT, '网址也打得开', 120, bench.NAMED)

    def repair_tool(self):
        there = Path('/Users') / ADMIN / 'MyntraRepair.command'
        root('cp', self.repair, there)
        root('chown', ADMIN, there)
        self.paste(f"sudo sh '{there}'")
        self.exam.expect(DIRECT, '照说明书改用修复工具，网恢复了')
        self.exam.say(f'修复工具之后：{self.state()}')

    def walk(self):
        questions = [
            ('准备', self.prepare),
            ('开严格模式，退出，拖进废纸篓', self.strict_then_trashed),
            ('删掉以后先重启过', self.rebooted_first),
            ('软件还装着、没开着', self.still_installed),
            ('软件还开着', self.still_running, int(os.environ.get('ROUNDS', '10'))),
            ('软件还开着，手慢', self.slow_hands),
            ('没开严格模式，系统代理开着', self.system_proxy_left),
            ('系统服务的程序也没了', self.helper_gone),
        ]
        for title, body, *arguments in questions:
            self.exam.case(title, body, *arguments)
            self.reset()
            if bench.ask() != DIRECT:
                time.sleep(5)
                self.reset()
