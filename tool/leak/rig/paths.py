"""Every way a desktop without the kill switch is known to go back to direct.

A path starts on subscription A, connected, with the system proxy on. `expects`
is what a correct app does: `blocked` lets no request reach the recorder, and
`open` is a way the person chose, where the network has to be back within five
seconds with no proxy left behind. `arrives` begins disconnected and has to be
connected, with nothing direct, for the last five seconds. `heard` is the proof
that the rig works: the recorder has to hear every asker.
"""
import dataclasses
import socket
import subprocess
import sys
import time
import typing
import zipfile

from servers import UUID


@dataclasses.dataclass(frozen=True)
class Path:
    key: str
    number: str
    title: str
    act: typing.Callable
    expects: str = 'blocked'
    seconds: int = 20
    names: tuple = ('A', 'B')
    connected: bool = True
    ends_connected: typing.Optional[bool] = True
    # Walked as it is, without `patient_wait.c`, and as often as this says.
    plain: bool = False
    # Both askers have to be heard through a node in the last three seconds.
    goes_through: bool = False
    times: int = 1
    systems: tuple = ('linux', 'darwin', 'win32')
    # Where it is known to leak still; reported, and never fails the gate.
    known: tuple = ()


PATHS = []


def path(number, title, **options):
    def add(act):
        PATHS.append(Path(act.__name__, number, title, act, **options))
        return act
    return add


def refused(rig, *names):
    """Downloads and parses; the app turns it down only when it applies it."""
    return rig.network.profile(*names, extra='tunnels:\n  - tcp,127.0.0.1:16553,example.com:80,Exit\n')


@path('对照', '什么都不做', seconds=10)
def steady(rig):
    pass


@path('连上', '点连接，画面说连上了', seconds=8, plain=True, times=5)
def connects(rig):
    pass


# A fixed app sets the proxy again after the first time, and then not for a minute.
@path('反过来', '从外面把系统代理撤掉两次', expects='heard', seconds=14, ends_connected=None)
def proxy_cleared_outside(rig):
    rig.clear_proxy()
    time.sleep(5)
    rig.clear_proxy()


@path('13', '别的软件把系统代理撤掉', expects='arrives', seconds=20)
def proxy_taken_away(rig):
    rig.clear_proxy()


@path('13', '连着的时候多出一个网络', seconds=20, systems=('darwin',))
def network_joins(rig):
    """macOS keeps a proxy for each network. A VLAN is one more, and takes nothing from the others."""
    def networks():
        return set(subprocess.run(
            ['networksetup', '-listallnetworkservices'], capture_output=True, text=True, check=True).stdout.splitlines()[1:])
    before = networks()
    subprocess.run(['sudo', '-n', 'networksetup', '-createVLAN', 'leak-rig', 'en0', '42'], check=True)
    created = time.time()
    try:
        joined = next(iter(networks() - before))
        port = rig.app.state()['port']
        while time.time() < created + 15:
            shown = subprocess.run(
                ['networksetup', '-getwebproxy', joined], capture_output=True, text=True, check=True).stdout
            if 'Enabled: Yes' in shown and f'Port: {port}' in shown:
                rig.note(f'{joined} has the proxy after {time.time() - created:.1f}')
                return
            time.sleep(0.2)
        raise RuntimeError(f'{joined} never got the proxy: {shown}')
    finally:
        subprocess.run(['sudo', '-n', 'networksetup', '-deleteVLAN', 'leak-rig', 'en0', '42'], check=True)


@path('自己断开', '点断开', expects='open', seconds=10, ends_connected=False)
def disconnects(rig):
    rig.app.do('press_connect')


@path('自己关开关', '关掉「系统代理」开关', expects='open', seconds=10)
def proxy_switched_off(rig):
    rig.app.do('set_system_proxy', on=False)


@path('自己退出', '退出软件', expects='open', seconds=15, ends_connected=False)
def quits(rig):
    rig.app.do('quit')


@path('自己退出', '注销或关机，系统让软件退出', expects='open', seconds=15, ends_connected=False, systems=('linux', 'darwin'))
def session_ends(rig):
    rig.app.end_session()


@path('拦着时', '核心回不来，拦着的时候点断开', expects='open', seconds=12, ends_connected=False)
def disconnects_while_held(rig):
    hold(rig, 'gaveUp')
    rig.app.do('disconnect')


@path('拦着时', '还在自己重连的时候点断开', expects='open', seconds=12, ends_connected=False)
def disconnects_while_reconnecting(rig):
    hold(rig, 'reconnecting')
    rig.app.do('disconnect')


@path('拦着时', '拦着的时候退出软件', expects='open', seconds=15, ends_connected=False)
def quits_while_held(rig):
    hold(rig, 'gaveUp')
    rig.app.do('quit')


@path('拦着时', '拦着的时候关掉「系统代理」开关', expects='open', seconds=12, ends_connected=None)
def switches_off_while_held(rig):
    hold(rig, 'gaveUp')
    rig.app.do('set_system_proxy', on=False)


@path('拦着时', '拦着的时候点重连，这次核心好了', seconds=75)
def reconnects_while_held(rig):
    hold(rig, 'gaveUp', mark=False)
    rig.app.return_core()
    rig.app.do('reconnect')
    rig.wait_for(lambda state: state['connected'] and state['recovery'] == 'none', 20)
    time.sleep(8)


@path('拦着时', '拦着的时候添加一份新订阅', seconds=75, ends_connected=None)
def adds_while_held(rig):
    hold(rig, 'gaveUp', mark=False)
    adds(rig)


@path('拦着时', '还在自己重连的时候添加一份新订阅', seconds=30, ends_connected=None)
def adds_while_reconnecting(rig):
    hold(rig, 'reconnecting', mark=False)
    adds(rig)


@path('1', '换到一份好的订阅')
def switches(rig):
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('1', '换到一份用不了的订阅')
def switches_to_refused(rig):
    rig.network.contents['B'] = refused(rig, 'B')
    rig.app.do('refresh_subscription', id=rig.ids['B'])
    time.sleep(3)
    rig.mark()
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('1', '换到一份文件没了的订阅')
def switches_to_missing(rig):
    rig.app.subscription_file(rig.ids['B']).unlink()
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('1', '换到一份文件坏了的订阅')
def switches_to_garbage(rig):
    rig.app.subscription_file(rig.ids['B']).write_text('proxies: [}\n\0')
    rig.app.do('use_subscription', id=rig.ids['B'])


# Nothing got out in 5.2.0 either, but nothing got through: the run has to go on.
@path('1', '换到一份一台服务器都没有的订阅', goes_through=True)
def switches_to_empty(rig):
    rig.app.subscription_file(rig.ids['B']).write_text('proxies: []\nproxy-groups: []\nrules: []\n')
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('1', '恢复一份备份，里面的订阅用不了', seconds=25)
def restores_refused(rig):
    backup = rig.app.home / 'rig-backup.zip'
    rig.app.do('use_subscription', id=rig.ids['B'])
    time.sleep(4)
    rig.app.do('backup', path=str(backup))
    rig.app.do('use_subscription', id=rig.ids['A'])
    time.sleep(4)
    rig.mark()
    spoilt = backup.with_name('rig-spoilt.zip')
    with zipfile.ZipFile(backup) as whole, zipfile.ZipFile(spoilt, 'w') as broken:
        for entry in whole.infolist():
            used = entry.filename.startswith('profiles') and entry.filename.endswith('.yaml')
            broken.writestr(entry, refused(rig, 'A') if used else whole.read(entry))
            if used:
                rig.note(f'spoils {entry.filename.split("/")[0]}')
    try:
        rig.app.do('restore', path=str(spoilt))
    except rig.Refused as error:
        rig.note(str(error))


@path('1', '删掉正在用的订阅，自动换到的那份用不了', ends_connected=None)
def deletes_current(rig):
    rig.network.contents['B'] = refused(rig, 'B')
    rig.app.do('refresh_subscription', id=rig.ids['B'])
    time.sleep(3)
    rig.mark()
    rig.app.do('delete_subscription', id=rig.ids['A'])


@path('2', '点更新，更新到的是好的')
def refreshes(rig):
    rig.network.contents['A'] = rig.network.profile('A', 'C')
    rig.app.do('refresh_subscription', id=rig.ids['A'])


@path('2', '点更新，更新到的用不了')
def refreshes_to_refused(rig):
    rig.network.contents['A'] = refused(rig, 'A')
    rig.app.do('refresh_subscription', id=rig.ids['A'])


@path('2', '什么都没点，自动更新到用不了的')
def refreshes_alone(rig):
    rig.network.contents['A'] = refused(rig, 'A')
    rig.app.do('make_due', id=rig.ids['A'])
    rig.app.do('refresh_due')


@path('2', '点更新，机场回的是一张网页')
def refreshes_to_page(rig):
    rig.network.contents['A'] = '<html><body>Under maintenance</body></html>'
    try:
        rig.app.do('refresh_subscription', id=rig.ids['A'])
    except rig.Refused:
        pass


@path('2', '点更新，更新到的带一份坏的规则集')
def refreshes_to_bad_rules(rig):
    rig.network.contents['rules'] = '\0\1 not a rule set'
    rig.network.contents['A'] = rig.network.profile('A').replace('rules:\n', (
        'rule-providers:\n  bad: {type: http, behavior: domain, format: yaml, interval: 3600, '
        f'path: ./bad.yaml, url: "{rig.network.url("rules")}"}}\nrules:\n  - RULE-SET,bad,Exit\n'))
    try:
        rig.app.do('refresh_subscription', id=rig.ids['A'])
    except rig.Refused as error:
        rig.note(str(error))


@path('2', '把一条用不了的分享链接加进正在用的那份', seconds=25)
def adds_refused_link(rig):
    made = rig.app.do('add_links', links=[rig.network.link('A')])
    rig.app.do('use_subscription', id=made[0])
    time.sleep(5)
    rig.mark()
    bad = f'vless://{UUID}@127.0.0.1:1?security=reality&type=tcp&sni=example.com&pbk=nonsense#Bad'
    try:
        rig.app.do('add_links', links=[bad])
    except rig.Refused as error:
        rig.note(str(error))


@path('3', '把当场就能改的设置挨个改一遍', seconds=40)
def changes_live_settings(rig):
    for on in (True, False):
        for what in ('ipv6', 'lan', 'log', 'at_once', 'mode'):
            rig.app.do('set_live', what=what, on=on)
            time.sleep(3)


@path('3', '把端口改成一个空着的')
def changes_port(rig):
    rig.app.do('set_port', port=rig.free_port())


@path('3', '把端口改成别的软件占着的')
def changes_port_to_taken(rig):
    rig.app.do('set_port', port=rig.taken_port())


@path('3', '改一项要重新生成配置的设置，生成不出来')
def changes_setting(rig):
    rig.app.subscription_file(rig.ids['A']).unlink()
    rig.app.do('set_bypass_private_route', on=False)


@path('4', '断着的时候点连接，没连上', expects='open', connected=False, ends_connected=False)
def connects_and_fails(rig):
    rig.app.subscription_file(rig.ids['A']).unlink()
    rig.app.do('press_connect')


@path('4', '核心回不来，点重连又没成', seconds=60, ends_connected=None)
def reconnects_and_fails(rig):
    rig.app.hide_core()
    rig.app.kill_core()
    if rig.wait_for(lambda state: state['recovery'] == 'gaveUp', 45):
        time.sleep(3)
        rig.app.do('press_connect')


@path('5', '核心被杀一次', seconds=25)
def core_dies(rig):
    rig.app.kill_core()


@path('5', '核心被杀，再也起不来', seconds=45, ends_connected=None)
def core_never_returns(rig):
    rig.app.hide_core()
    rig.app.kill_core()


@path('5', '用自动脚本（PAC）时核心被杀一次', seconds=25)
def core_dies_behind_script(rig):
    through_script(rig)
    rig.app.kill_core()


@path('6', '重启核心')
def restarts_core(rig):
    rig.app.do('restart_core')


@path('6', '重启核心，起来以后配置用不了', ends_connected=None)
def restarts_core_to_missing(rig):
    rig.app.subscription_file(rig.ids['A']).unlink()
    rig.app.do('restart_core')


@path('6', '重启核心，核心起不来', seconds=45, ends_connected=None)
def restarts_core_to_none(rig):
    rig.app.hide_core()
    rig.app.do('restart_core')


@path('12', '打开自动脚本（PAC），再关掉', seconds=25)
def switches_script(rig):
    for on in (True, False, True, False):
        rig.app.do('set_pac', on=on, own=False)
        time.sleep(5)


@path('12', '用自动脚本（PAC）时重启核心')
def restarts_core_behind_script(rig):
    through_script(rig)
    rig.app.do('restart_core')


@path('12', '用自动脚本（PAC）时重启核心，核心起不来', seconds=45, ends_connected=None)
def restarts_core_to_none_behind_script(rig):
    through_script(rig)
    rig.app.hide_core()
    rig.app.do('restart_core')


@path('12', '用自动脚本（PAC）时软件被强行结束', seconds=30, ends_connected=None)
def app_dies_behind_script(rig):
    through_script(rig)
    rig.app.kill()


@path('12', '用自动脚本（PAC）时软件被强行结束，再重新打开浏览器', seconds=30, ends_connected=None)
def browser_reopens_behind_script(rig):
    through_script(rig, own=False)
    rig.app.kill()
    rig.reopen_askers()


# GNOME and KDE hold a script or a port, never both, and the script goes with
# the app, so there is nothing left to send a new browser anywhere but out.
@path('12', '同上，脚本是自己写的', seconds=30, ends_connected=None, known=('linux',))
def browser_reopens_behind_own_script(rig):
    through_script(rig)
    rig.app.kill()
    rig.reopen_askers()


@path('12', '用自动脚本（PAC）时软件被强行结束，再打开软件', seconds=35)
def app_reopens_behind_script(rig):
    through_script(rig)
    rig.app.kill()
    time.sleep(3)
    rig.app.start()


@path('7', '连上了设成「不用代理」的无线网', expects='open', ends_connected=None)
def joins_excluded_wifi(rig):
    rig.app.do('join_excluded_wifi')


@path('8', '更新软件时重启', seconds=40)
def restarts_for_update(rig):
    rig.app.do('quit_for_update')
    rig.app.wait_exit()
    rig.note('exited')
    rig.app.start()
    rig.note('ready')


@path('8', '用自动脚本（PAC）时更新软件重启', seconds=40)
def restarts_for_update_behind_script(rig):
    through_script(rig)
    restarts_for_update(rig)


@path('9', '点了连接，马上换订阅', expects='arrives', connected=False, seconds=25)
def switches_while_connecting(rig):
    rig.app.do('press_connect')
    time.sleep(0.05)
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('9', '连着时飞快地换两次订阅', names=('A', 'B', 'C'))
def switches_twice(rig):
    rig.app.do('use_subscription', id=rig.ids['B'])
    time.sleep(0.15)
    rig.app.do('use_subscription', id=rig.ids['C'])


@path('9', '核心刚被杀，正在重连时换订阅', seconds=30)
def switches_while_reconnecting(rig):
    rig.app.kill_core()
    rig.wait_for(lambda state: state['recovery'] == 'reconnecting', 5)
    rig.app.do('use_subscription', id=rig.ids['B'])


@path('10', '删掉最后一份订阅', expects='open', names=('A',), ends_connected=None)
def deletes_last(rig):
    try:
        rig.app.do('delete_subscription', id=rig.ids['A'], timeout=10)
    except TimeoutError:
        rig.note('asks first')
        rig.agree()


@path('另外', '软件被强行结束', seconds=15, ends_connected=None)
def app_dies(rig):
    rig.app.kill()


@path('另外', '软件被强行结束，再打开', seconds=35)
def app_dies_and_reopens(rig):
    rig.app.kill()
    time.sleep(3)
    rig.app.start()
    rig.note('ready')


def hold(rig, phase, mark=True):
    rig.app.hide_core()
    rig.app.kill_core()
    if not rig.wait_for(lambda state: state['recovery'] == phase, 60):
        rig.note(f'never was {phase}')
    time.sleep(1)
    if mark:
        rig.held()


def adds(rig):
    rig.network.contents['C'] = rig.network.profile('C')
    try:
        rig.app.do('add_subscription', url=rig.network.url('C'), name='C', timeout=8)
        rig.note('added')
    except (OSError, rig.Refused) as error:
        rig.note(f'not added: {error}')


def through_script(rig, own=True):
    """A script of the person's own does what the app's one does, by another text."""
    rig.app.do('set_pac', on=True, own=own)
    time.sleep(2)
    scripted = '.pac' in rig.watch.changes[-1][2]
    # Linux holds a script or a port, and a fixed app sets the port for its own script.
    if not scripted and (own or sys.platform != 'linux') or not rig.settled(20):
        raise RuntimeError(f'the PAC script did not lead through the app: {rig.watch.changes[-3:]}')
    rig.mark()


def occupy():
    """A port another program holds, which Windows would otherwise share."""
    holder = socket.socket()
    if sys.platform == 'win32':
        holder.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
    holder.bind(('127.0.0.1', 0))
    holder.listen()
    return holder
