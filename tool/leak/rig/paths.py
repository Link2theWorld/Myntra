"""Every way a desktop without the kill switch is known to go back to direct.

A path starts on subscription A, connected, with the system proxy on. `expects`
is what a correct app does: `blocked` lets no request reach the recorder, and
`open` is a way the person chose, where direct requests are right. `arrives`
begins disconnected and has to be connected, with nothing direct, for the last
five seconds. `heard` is the proof that the rig works: the recorder has to hear
every asker.
"""
import dataclasses
import socket
import sys
import time
import typing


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
    times: int = 1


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


@path('反过来', '从外面把系统代理撤掉', expects='heard', seconds=10, ends_connected=None)
def proxy_cleared_outside(rig):
    rig.clear_proxy()


@path('自己断开', '点断开', expects='open', seconds=10, ends_connected=False)
def disconnects(rig):
    rig.app.do('press_connect')


@path('自己关开关', '关掉「系统代理」开关', expects='open', seconds=10)
def proxy_switched_off(rig):
    rig.app.do('set_system_proxy', on=False)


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


@path('另外', '软件被强行结束', seconds=15, ends_connected=None)
def app_dies(rig):
    rig.app.kill()


@path('另外', '软件被强行结束，再打开', seconds=35, ends_connected=None)
def app_dies_and_reopens(rig):
    rig.app.kill()
    time.sleep(3)
    rig.app.start()
    rig.note('ready')


def through_script(rig):
    rig.app.do('set_pac', on=True)
    time.sleep(2)
    if '.pac' not in rig.watch.changes[-1][2] or not rig.settled(20):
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
