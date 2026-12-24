"""The walk on Windows."""

import csv
import io
import os
import re
import shutil
import subprocess
import time
import winreg
import zipfile
from pathlib import Path

import bench
import manual
from bench import BUNDLE, CUT, DIRECT, HELPER, NAME, PROXIED, run

INSTALLED = Path(os.environ['ProgramFiles']) / NAME
DOWNLOADED = Path.home() / 'Downloads' / 'Myntra'
OTHER_DRIVE = Path('D:\\Apps') / NAME
HOME = Path(os.environ['APPDATA']) / BUNDLE
SYSTEM = Path(os.environ['SystemRoot']) / 'System32'
SERVICE = rf'SYSTEM\CurrentControlSet\Services\{HELPER}'
SUBLAYER = '6d796e74-7261-0002-6b69-6c6c73776974'
INTERNET = r'Software\Microsoft\Windows\CurrentVersion\Internet Settings'
UNINSTALL = r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
CHROME = Path(os.environ['ProgramFiles']) / 'Google/Chrome/Application/chrome.exe'
OLD_SHELL = 'powershell.exe -NoLogo'
NEW_SHELL = 'pwsh.exe -NoLogo'
PROMPT = 'cmd.exe'
TITLES = {
    OLD_SHELL: 'Windows PowerShell',
    NEW_SHELL: 'PowerShell 7',
    PROMPT: '命令提示符',
}


def value(place, key, name):
    try:
        with winreg.OpenKey(place, key, 0, winreg.KEY_READ | 0x100) as opened:
            return winreg.QueryValueEx(opened, name)[0]
    except OSError:
        return None


def exists(key):
    try:
        winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key, 0, winreg.KEY_READ | 0x100).Close()
        return True
    except OSError:
        return False


class Win:
    system = 'Windows'

    def __init__(self, exam, package, repair, docs, before, portable):
        self.exam, self.package, self.repair = exam, package, repair
        self.docs, self.before, self.portable = docs, before, portable
        self.keep = exam.folder.parent / 'rescue-keep'
        self.keep.mkdir(exist_ok=True)
        self.node = bench.Node()
        self.home = INSTALLED
        self.command = self.where = self.pushd = self.leftover = ''
        self.lines = ()

    # What a person has and does.

    def install(self, folder=INSTALLED):
        """The first setup picks the folder itself, which has to be the manual's."""
        self.home = folder
        if (folder / f'{HELPER}.exe').exists() and (folder / f'{NAME}.exe').exists():
            return
        kept = self.keep / f'{HELPER}.exe'
        code, said = run(
            *(self.package, '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-'),
            *((f'/DIR={folder}',) if kept.exists() else ()),
            seconds=240,
        )
        if code != 0:
            raise RuntimeError(f'setup exited with {code}: {said}')
        if not kept.exists():
            shutil.copy(folder / f'{HELPER}.exe', kept)

    def unpack(self, folder):
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(self.portable) as archive:
            archive.extractall(folder)
        self.home = next(folder.rglob(f'{HELPER}.exe')).parent

    def install_helper(self):
        _, said = run('whoami', '/user', '/fo', 'csv', '/nh')
        sid = next(csv.reader(io.StringIO(said)))[1]
        code, said = run(
            *(self.home / f'{HELPER}.exe', 'install', '--owner-sid', sid), seconds=90
        )
        if code != 0:
            raise RuntimeError(f'the helper was not installed: {said}')

    def launch(self):
        subprocess.Popen(
            [str(self.home / f'{NAME}.exe')],
            env={**os.environ, 'FLCLASH_ACCEPT_DISCLAIMER': '1'},
            creationflags=0x8 | 0x200,
            close_fds=True,
        )

    def running(self):
        _, said = run(
            *('tasklist', '/FI', f'IMAGENAME eq {NAME}.exe', '/FO', 'CSV', '/NH')
        )
        return NAME in said

    def quit(self):
        code, said = run('taskkill', '/IM', f'{NAME}.exe')
        for _ in range(60):
            if not self.running():
                break
            time.sleep(0.5)
        quit_itself = not self.running()
        self.exam.check('软件能正常退出', quit_itself, f'{code} {said}')
        if not quit_itself:
            self.kill()

    def kill(self):
        if self.running():
            run('taskkill', '/F', '/IM', f'{NAME}.exe')
            time.sleep(1)

    def delete(self):
        """As Explorer does with a file in use: the rest goes, that one stays."""
        kept = []
        for path in sorted(self.home.rglob('*'), key=lambda at: -len(at.parts)):
            try:
                path.rmdir() if path.is_dir() else path.unlink()
            except OSError as error:
                kept.append(f'{path.name}（{error.winerror}）')
        try:
            self.home.rmdir()
        except OSError:
            pass
        self.exam.say(f'直接删文件夹，删不掉的：{kept or "没有"}')

    def strict_on(self):
        """Asks the helper as the app does; it only listens to the app's place."""
        app, aside = self.home / f'{NAME}.exe', self.home / 'aside.exe'
        port = None
        for _ in range(50):
            port = value(winreg.HKEY_LOCAL_MACHINE, rf'{SERVICE}\Runtime', 'Port')
            if port:
                break
            time.sleep(0.2)
        app.rename(aside)
        try:
            shutil.copy(SYSTEM / 'curl.exe', app)
            _, said = run(
                *(app, '--silent', '--show-error', '--max-time', '40'),
                *('--header', 'Content-Type: application/json'),
                *('--data', '{"lan":[]}', f'http://127.0.0.1:{port}/guard/strict'),
            )
            app.unlink()
        finally:
            aside.rename(app)
        if not self.exam.check('严格模式打开了', '"strict":true' in said, said):
            raise RuntimeError('strict mode is not on')

    def connect(
        self,
        strict=True,
        system_proxy=False,
        quietly=False,
        portable=None,
        folder=INSTALLED,
    ):
        self.unpack(portable) if portable else self.install(folder)
        self.install_helper()
        bench.seed(HOME, self.node.port, system_proxy)
        if strict:
            self.strict_on()
        self.launch()
        connected = self.exam.expect(PROXIED, '连上了，网走的是假服务器', seconds=90)
        if not connected:
            self.shot('没连上')
            raise RuntimeError('the app did not connect')
        for _ in range(60):
            if self.proxy().startswith('开着') == system_proxy:
                break
            time.sleep(0.3)
        if not quietly:
            self.exam.say(f'现状：{self.state()}')

    def shot(self, name):
        there = self.exam.folder / f'{name}.png'
        run(
            *('powershell', '-NoProfile', '-Command'),
            'Add-Type -AssemblyName System.Windows.Forms,System.Drawing;'
            '$b=[Windows.Forms.SystemInformation]::VirtualScreen;'
            '$i=New-Object Drawing.Bitmap $b.Width,$b.Height;'
            '[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,'
            f"[Drawing.Point]::Empty,$b.Size);$i.Save('{there}')",
        )

    # What is on the machine.

    def service(self):
        code, said = run('sc', 'query', HELPER)
        if code != 0:
            return '没有'
        found = re.search(r'STATE\s*:\s*\d+\s+(\w+)', said)
        return found[1] if found else said

    def rules(self):
        there = self.keep / 'filters.xml'
        run('netsh', 'wfp', 'show', 'filters', f'file={there}', seconds=90)
        text = there.read_text('utf-8', 'replace').lower() if there.exists() else ''
        return text.count(SUBLAYER)

    def proxy(self):
        on = value(winreg.HKEY_CURRENT_USER, INTERNET, 'ProxyEnable')
        pac = value(winreg.HKEY_CURRENT_USER, INTERNET, 'AutoConfigURL')
        server = value(winreg.HKEY_CURRENT_USER, INTERNET, 'ProxyServer')
        return (f'开着，指着 {server}' if on else '关着') + (f'，脚本 {pac}' if pac else '')

    def listed(self):
        names = []
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, UNINSTALL) as opened:
            for at in range(winreg.QueryInfoKey(opened)[0]):
                name = winreg.EnumKey(opened, at)
                shown = value(
                    winreg.HKEY_LOCAL_MACHINE, rf'{UNINSTALL}\{name}', 'DisplayName'
                )
                if str(shown).startswith('Myntra'):
                    names.append(shown)
        return names

    def state(self):
        files = self.files()
        return {
            '系统服务': self.service(),
            '拦截规则条数': self.rules(),
            '严格模式': value(winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\Myntra\Strict', 'On') == 1,
            '虚拟系统的备份': exists(r'SOFTWARE\Myntra\WSLGuard'),
            '系统代理': self.proxy(),
            '程序文件': files if len(files) < 6 else f'{len(files)} 个',
            '应用列表里': self.listed(),
        }

    def files(self):
        return sorted(at.name for at in self.home.iterdir()) if self.home.exists() else []

    def clean(self, what='执行后不留东西', proxy='关着'):
        state = self.state()
        self.exam.say(f'执行后：{state}')
        self.exam.check(f'{what}：系统服务没了', state['系统服务'] == '没有')
        self.exam.check(f'{what}：拦截规则没了', state['拦截规则条数'] == 0)
        self.exam.check(f'{what}：严格模式关了', not state['严格模式'])
        self.exam.check(f'{what}：虚拟系统的设置还原了', not state['虚拟系统的备份'])
        self.exam.check(f'{what}：系统代理', state['系统代理'] == proxy, state['系统代理'])

    # The window.

    def window(self, lines, how, program, ordinary, folder, ending=None):
        """One window, which gets the lines one after another."""
        import window_windows

        window = window_windows.Window(program, ordinary, folder)
        answers = []
        try:
            kind = '普通' if ordinary else '管理员'
            for line in lines:
                self.exam.say(f'在{kind}的“{TITLES[program]}”窗口里{how}：{line}')
                said, red = window.run(line, ending=ending)
                self.exam.shows(said)
                self.exam.say(f'    （{"有红字" if red else "没有红字"}）')
                answers.append((said, red))
        finally:
            window.close()
        return answers

    def paste(
        self, text, program=OLD_SHELL, ordinary=False, folder='C:\\', ending=None
    ):
        return self.window([text], '粘贴', program, ordinary, folder, ending)[0]

    def type(self, lines, program, ordinary=False):
        """Windows opens an administrator window in its own folder."""
        return self.window(lines, '打', program, ordinary, str(SYSTEM))

    def reset(self):
        self.kill()
        helper = self.keep / f'{HELPER}.exe'
        if helper.exists():
            run(helper, 'uninstall', seconds=90)
            run(helper, '--release-kill-switch', seconds=120)
        self.proxies_off()
        for folder in {INSTALLED, self.home}:
            shutil.rmtree(folder, ignore_errors=True)

    def proxies_off(self):
        access = winreg.KEY_SET_VALUE
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, INTERNET, 0, access) as opened:
            winreg.SetValueEx(opened, 'ProxyEnable', 0, winreg.REG_DWORD, 0)
            try:
                winreg.DeleteValue(opened, 'AutoConfigURL')
            except OSError:
                pass

    # The questions.

    def prepare(self):
        _, version = run('cmd', '/c', 'ver')
        self.exam.say(version)
        elevation = value(
            winreg.HKEY_LOCAL_MACHINE,
            r'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System',
            'EnableLUA',
        )
        self.exam.say(f'这台机器的管理员确认（EnableLUA）：{elevation}')
        found = manual.commands(self.docs, self.system)
        self.command = next(iter(found.values()))
        self.exam.say(f'说明书里的命令：{self.command}')
        same = len(set(found.values())) == 1
        self.exam.check('六份说明书里的命令一字不差', same, list(found))
        missing = manual.silent(self.docs, self.system)
        self.exam.check('六份说明书都写了窗口可能回什么、该怎么办', not missing, missing)
        found = manual.by_hand(self.docs)
        self.lines, self.where, self.pushd, self.leftover = next(iter(found.values()))
        self.exam.say(f'说明书里手打的几行：{" ／ ".join(self.lines)}')
        self.exam.say(
            f'装在别处的，先 {self.where}，再 {self.pushd}；修复工具之后，{self.leftover}'
        )
        same = len(set(found.values())) == 1
        self.exam.check('六份说明书里手打的几行一字不差', same, list(found))
        self.exam.expect(DIRECT, '一开始能直接上网')
        for ordinary in (True, False):
            lines, _ = self.paste(
                '$PSVersionTable.PSVersion.ToString(); [Security.Principal.WindowsPrincipal]'
                '::new([Security.Principal.WindowsIdentity]::GetCurrent())'
                ".IsInRole('Administrators')",
                ordinary=ordinary,
            )
            right = lines[-1:] == ['False' if ordinary else 'True']
            self.exam.check(f'{"普通" if ordinary else "管理员"}窗口是真的', right, lines)
        self.install()
        self.exam.say(f'装好以后：{self.state()}')
        _, shown = run(
            *('powershell', '-NoProfile', '-Command'),
            f"(Get-Item '{INSTALLED / HELPER}.exe').VersionInfo"
            ' | Format-List FileDescription, ProductName, OriginalFilename',
        )
        self.exam.say(f'系统服务程序自带的名称：{" ".join(shown.split())}')
        self.launch()
        settings = HOME / 'shared_preferences.json'
        for _ in range(200):
            if settings.exists() and 'flutter.config' in settings.read_text('utf-8'):
                break
            time.sleep(0.2)
        time.sleep(6)
        self.exam.check('软件开得起来', (HOME / 'database.sqlite').exists())
        self.exam.say(f'第一次打开以后，系统服务：{self.service()}')
        self.kill()
        self.reset()

    def strict_then_deleted(self):
        self.connect(system_proxy=True)
        self.exam.check('系统代理开着', self.proxy().startswith('开着'), self.proxy())
        path = value(winreg.HKEY_LOCAL_MACHINE, SERVICE, 'ImagePath')
        self.exam.say(f'系统服务登记的程序：{path}')
        self.quit()
        self.exam.check('正常退出会关掉系统代理', self.proxy() == '关着', self.proxy())
        self.exam.cut('开着严格模式退出，网是断的')
        self.delete()
        self.exam.cut('没卸载就直接删掉，网还是断的')
        self.exam.say(f'删掉以后：{self.state()}')
        folder = str(self.home) if self.home.exists() else 'C:\\'
        for line in manual.former(self.before, self.system):
            self.paste(line, folder=folder)
        self.exam.cut('照原来的说明书做完，网还是断的')
        for program in (OLD_SHELL, PROMPT):
            lines, _ = self.paste(self.command, program, ordinary=True)
            told = any('os error 5' in line for line in lines)
            self.exam.check('普通窗口报的是 os error 5', told)
            self.exam.cut(f'普通的“{TITLES[program]}”窗口里执行，网还是断的')
        self.rescue(OLD_SHELL)
        self.clean()
        self.delete()
        self.exam.check('剩下的文件这时删得掉', not self.files(), self.files())
        for program in (OLD_SHELL, PROMPT):
            self.paste(self.command, program)
            self.exam.expect(DIRECT, '再执行一遍，网还是通的')

    def rescue(self, program, lines=None):
        answers = (
            self.type(lines, program) if lines else [self.paste(self.command, program)]
        )
        quiet = not any(said or red for said, red in answers)
        self.exam.check('什么都没显示', quiet, None if quiet else answers)
        what = f'管理员的“{TITLES[program]}”窗口里执行后网恢复了'
        self.exam.expect(DIRECT, what)
        if bench.ask(bench.NAMED) != DIRECT:
            for command in (('nslookup', bench.NAMED), ('ipconfig', '/displaydns')):
                _, said = run(*command)
                at = said.lower().find(bench.NAMED)
                self.exam.say(f'{command[0]}：{" ".join(said[max(at, 0):][:400].split())}')
        self.exam.expect(DIRECT, '网址也打得开', 120, bench.NAMED)

    def in_window(self, program):
        self.connect(quietly=True)
        self.quit()
        self.delete()
        self.exam.cut('删掉以后网是断的')
        self.rescue(program)
        self.clean()

    def by_hand(self, program):
        self.connect(quietly=True)
        self.quit()
        self.delete()
        self.exam.cut('删掉以后网是断的')
        answers = self.type(self.lines, program, ordinary=True)
        told = all('os error 5' in ' '.join(said) for said, _ in answers[1:])
        self.exam.check('普通窗口里手打，报的是 os error 5', told)
        self.exam.cut('普通窗口里手打，网还是断的')
        self.rescue(program, self.lines)
        self.clean('手打以后不留东西')

    def elsewhere(self, program, folder, portable=False):
        """Not where the first line looks: the manual says how to find it."""
        if portable:
            self.connect(quietly=True, portable=folder)
        else:
            self.closed_to_others(folder.parent)
            self.connect(quietly=True, folder=folder)
        self.exam.say(f'装在 {self.home}')
        self.quit()
        self.delete()
        self.exam.cut('删掉以后网是断的')
        first, where = self.type([self.lines[0], self.where], program)
        self.exam.check('第一行说找不到路径', bool(first[0]), first[0][:1])
        shown = ''.join(''.join(where[0]).split())
        place = ''.join(str(self.home).split())
        self.exam.check('看得出装在哪个文件夹', place in shown)
        moved = self.pushd.split('"')[0] + f'"{self.home}"'
        self.rescue(program, (moved, *self.lines[1:]))
        self.clean('装在别处')

    def closed_to_others(self, folder):
        """The helper refuses a folder that other accounts may change or move."""
        run('icacls', folder.anchor, '/remove:g', '*S-1-5-11', seconds=300)
        folder.mkdir(parents=True, exist_ok=True)
        run(
            *('icacls', folder, '/inheritance:r', '/grant', '*S-1-5-18:(OI)(CI)F'),
            *('*S-1-5-32-544:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX'),
        )
        for place in (folder.anchor, folder):
            self.exam.say(' '.join(run('icacls', place)[1].split()))

    def still_installed(self):
        self.connect()
        self.quit()
        self.exam.cut('退出后网是断的')
        self.rescue(OLD_SHELL)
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
            time.sleep(20)
            seen = watch.stop()
            final = bench.ask()
            self.exam.say(
                f'第 {turn} 次：{seen}；最后{final}，拦截规则 {self.rules()} 处，'
                f'系统服务{self.service()}'
            )
            if final != DIRECT:
                blocked += 1
            if turn == 1:
                self.shot('软件还开着时执行')
            self.reset()
            self.exam.expect(DIRECT, '收拾完网是通的')
        self.exam.check(
            f'软件还开着时执行 {rounds} 次，没有一次又断回去', blocked == 0, blocked
        )

    def system_proxy_left(self):
        self.connect(strict=False, system_proxy=True)
        left = self.proxy()
        self.exam.check('系统代理开着', left.startswith('开着'), left)
        self.node.asked.clear()
        self.browse()
        asked = any(bench.NAMED in line for line in self.node.asked)
        self.exam.check('这时浏览器走的是假服务器', asked)
        self.kill()
        self.delete()
        self.exam.cut('没开严格模式，连着的时候硬关再删，网是断的')
        self.rescue(NEW_SHELL)
        self.clean('没开严格模式', left)
        page = self.browse()
        self.exam.check('系统代理还开着，浏览器打不开网页', page != DIRECT, page)
        self.proxies_off()
        page = self.browse()
        self.exam.check('照说明书关掉系统代理，浏览器打得开网页', page == DIRECT, page)

    def browse(self):
        return bench.browse(CHROME, self.keep / f'chrome-{time.time_ns()}')

    def portable_deleted(self):
        folder = Path.home() / 'Downloads' / '翻墙软件' / 'Myntra便携版'
        self.connect(portable=folder)
        path = value(winreg.HKEY_LOCAL_MACHINE, SERVICE, 'ImagePath')
        self.exam.say(f'系统服务登记的程序：{path}')
        self.quit()
        self.delete()
        self.exam.cut('便携版直接删掉，网是断的')
        self.rescue(PROMPT)
        self.clean('便携版')

    def thrown_away(self, program):
        """The Delete key on the whole folder, with the service still at work."""
        self.connect(quietly=True)
        self.quit()
        plain = self.keep / '对照'
        plain.mkdir(exist_ok=True)
        (plain / 'a.txt').write_text('a')
        self.in_explorer(plain)
        self.exam.check('换个普通文件夹，删得进回收站', not plain.exists())
        self.in_explorer(self.home)
        left = self.files()
        self.exam.say(f'在资源管理器里删除，原处剩下 {len(left)} 个：{left[:4]}')
        self.exam.say(f'系统服务{self.service()}')
        self.exam.cut('在资源管理器里删除以后，网是断的')
        if f'{HELPER}.exe' in left:
            self.rescue(program)
            self.clean('在资源管理器里删除')
            return
        self.paste(self.command, program)
        self.type((self.lines[0], self.where), program)
        self.exam.say(f'这时网{bench.ask()}')
        self.repaired(program)

    def in_explorer(self, folder):
        """The Delete key in Explorer, and a picture of what it answers."""
        shell = subprocess.Popen(
            [
                *('powershell', '-NoProfile', '-Command'),
                f"(New-Object -ComObject Shell.Application).Namespace('{folder.parent}')"
                f".ParseName('{folder.name}').InvokeVerb('delete'); Start-Sleep 60",
            ],
            **bench.HIDDEN,
        )
        for _ in range(40):
            time.sleep(0.5)
            if not folder.exists():
                break
        self.shot(f'在资源管理器里删除 {folder.name}')
        shell.kill()

    def helper_alive(self, program):
        """Somebody who goes for the repair tool without trying the command."""
        self.connect(quietly=True)
        self.quit()
        self.delete()
        self.exam.cut('删掉以后网是断的')
        self.repaired(program)

    def repaired(self, program):
        self.paste(f"& '{self.repair}'", ending='Press Enter to close this window.')
        self.exam.expect(DIRECT, '照说明书改用修复工具，网恢复了')
        self.exam.say(f'修复工具之后：{self.state()}')
        self.exam.check('修复工具漏下了系统服务', self.service() != '没有')
        self.paste(self.leftover, program)
        if self.service() != '没有':
            self.exam.say(f'删掉以后，重启以前：{self.service()}')
            run('taskkill', '/F', '/IM', f'{HELPER}.exe')
            time.sleep(3)
        self.exam.check('系统服务的登记删掉了', self.service() == '没有', self.service())
        self.exam.expect(DIRECT, '删掉登记以后，网还是通的')

    def helper_gone(self, program):
        self.connect()
        self.quit()
        run('sc', 'stop', HELPER)
        for _ in range(60):
            if self.service() == 'STOPPED':
                break
            time.sleep(0.5)
        self.delete()
        self.exam.cut('连系统服务的程序也删了，网还是断的')
        self.paste(self.command)
        self.exam.cut('没有程序可用，命令撤不掉')
        self.repaired(program)

    def walk(self):
        questions = [
            ('准备', self.prepare),
            ('开严格模式，退出，直接删文件夹', self.strict_then_deleted),
            ('老式的命令提示符窗口', self.in_window, PROMPT),
            ('手打三行', self.by_hand, OLD_SHELL),
            ('手打三行，老式的命令提示符窗口', self.by_hand, PROMPT),
            ('软件还装着、没开着', self.still_installed),
            ('软件还开着', self.still_running, int(os.environ.get('ROUNDS', '3'))),
            ('没开严格模式，系统代理开着', self.system_proxy_left),
            ('便携版', self.portable_deleted),
            ('便携版，手打', self.elsewhere, OLD_SHELL, DOWNLOADED, True),
            ('便携版，老式的命令提示符窗口里手打', self.elsewhere, PROMPT, DOWNLOADED, True),
            ('在资源管理器里删除', self.thrown_away, OLD_SHELL),
            ('没用命令，直接用修复工具', self.helper_alive, PROMPT),
            ('系统服务的程序也没了', self.helper_gone, OLD_SHELL),
            ('系统服务的程序也没了，老式的命令提示符窗口', self.helper_gone, PROMPT),
            ('装在另一个盘，手打', self.elsewhere, PROMPT, OTHER_DRIVE),
        ]
        for title, body, *arguments in questions:
            self.exam.case(title, body, *arguments)
            self.reset()
