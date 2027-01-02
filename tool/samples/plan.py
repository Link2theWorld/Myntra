"""What the driver is told to do, and so what a sample has to hold."""

from fake_server import AGE_KEY, UUID

HOT_ACTIONS = [
    'start',
    'view',
    'mode',
    'proxy',
    'tun',
    'ruleMode',
    'globalMode',
    'directMode',
    'delayTest',
    'updateProfiles',
    'copyEnv',
    'exit',
]


def fresh_plan(base, platform):
    return {
        'kind': 'fresh',
        'platform': platform,
        'subscriptions': [{'url': f'{base}/sub/main'}],
        'connect': True,
        'sites': ['http://news.example.com/bytes/20000'],
        'backup': {'password': ''},
    }


def _settings(platform):
    desktop = platform in ('windows', 'macos', 'linux')
    return {
        'appSettingProps': {
            'locale': 'zh_CN',
            'dashboardWidgets': ['currentOutbound', 'networkSpeed', 'profiles', 'memoryInfo'],
            'onlyStatisticsProxy': True,
            'showNotificationStopAction': False,
            'autoLaunch': desktop,
            'silentLaunch': False,
            'autoRun': True,
            'protectionPaused': True,
            'openLogs': True,
            'closeConnections': False,
            'delayTestTimeout': 3000,
            'tabAnimation': 'slide',
            'floatingNavigationBar': False,
            'autoUpdate': False,
            'updateChannel': 'pre',
            'sidebarExpanded': True,
            'homeTipsShown': True,
            'minimizeOnExit': False,
            'hidden': True,
            'developerMode': True,
            'restoreStrategy': 'override',
            'showTrayTitle': False,
            'monochromeTrayIcon': False,
            'checkCertificate': False,
            'userAgents': ['clash-verge/v2.4.2', 'sample-agent/1.0'],
            'filters': [
                {'label': 'Sample filter', 'regex': '(?i)tokyo|东京'},
                {'label': 'Singapore', 'regex': '(?i)singapore'},
            ],
            'hideIp': True,
            'editorLineWrap': True,
            'editorFontSize': 'large',
            'serviceOrder': ['github', 'openai'],
            'disabledServices': ['netflix'],
            'tableColumnWidths': {'connections': {'host': 240.0, 'process': 120.0}},
            'aiCalmTalks': 2,
            'aiBusyTalks': 4,
            'recordsUsage': True,
            'usagePeriod': 'month',
            'fingerprintPersona': 'tokyo',
        },
        'networkProps': {
            'systemProxy': False,
            'localPort': True,
            'bypassDomain': ['localhost', '127.*', '*.corp.example.com', '192.168.*'],
            'pacMode': True,
            'bypassPrivateRoute': False,
            'appendSystemDns': True,
            'authentication': {
                'enable': False,
                'username': 'sample-user',
                'password': 'sample-password',
            },
            'lanAllowList': ['192.168.50.0/24', '10.0.0.8/32'],
        },
        'vpnProps': {
            'systemProxy': False,
            'ipv6': True,
            'dnsHijacking': True,
            'accessControlProps': {
                'enable': True,
                'mode': 'acceptSelected',
                'acceptList': ['com.example.browser', 'com.example.chat'],
                'rejectList': ['com.example.bank'],
                'sort': 'name',
                'isFilterSystemApp': False,
                'isFilterNonInternetApp': False,
            },
        },
        'themeProps': {
            'primaryColor': 0xFF1F7A4D,
            'primaryColors': [0xFF1F7A4D, 0xFFB83A73, 0xFF3A66B8],
            'themeMode': 'dark',
            'colorStyle': 'soft',
            'pureBlack': True,
            'sidebarBlur': True,
            'liquidGlass': 'ultra',
            'textScale': {'enable': True, 'scale': 1.1},
            'systemFontFamily': 'Arial',
        },
        'proxiesStyleProps': {
            'type': 'tab',
            'sortType': 'delay',
            'layout': 'tight',
            'iconStyle': 'plain',
            'cardType': 'compact',
            'hideTimeoutProxies': True,
        },
        'patchClashConfig': {
            'mixed-port': 17890,
            'log-level': 'info',
            'ipv6': True,
            'find-process-mode': 'always',
            'interface-name-mode': 'custom',
            'interface-name': 'sample0',
            'keep-alive-interval': 45,
            'keep-alive-idle': 20,
            'unified-delay': False,
            'tcp-concurrent': False,
            'tun': {
                'enable': True,
                'stack': 'gvisor',
                'mtu': 1500,
                'congestion-controller': 'bbr',
                'route-exclude-address': ['192.168.50.0/24'],
            },
            'dns': {
                'enable': True,
                'nameserver': ['https://dns.example.com/dns-query'],
                'fake-ip-filter': ['*.corp.example.com'],
            },
            'dns-override-keys': ['nameserver', 'fake-ip-filter'],
            'tun-override': {'mtu': 1400, 'udp-timeout': 120},
            'tun-override-keys': ['mtu', 'udp-timeout'],
            'geodata-loader': 'standard',
            'global-ua': 'sample-agent/1.0',
            'external-controller': '127.0.0.1:9090',
            'hosts': {'router.example.com': '192.168.50.1'},
            'test-url': 'http://probe.example.com/generate_204',
            'general-override-keys': ['test-url', 'ipv6'],
        },
        'excludeSSIDs': ['Sample Home', '办公室'],
        'hotKeyActions': [
            {'action': action, 'key': 0x00070004 + index, 'modifiers': ['control', 'shift', 'alt']}
            for index, action in enumerate(HOT_ACTIONS)
        ],
    }


_OVERRIDES = {
    'dns': {
        'enable': True,
        'enhanced-mode': 'fake-ip',
        'nameserver': ['https://dns.example.com/dns-query'],
        'nameserver-policy': {'+.corp.example.com': '192.168.50.1'},
        'fallback-filter': {'geoip': False, 'domain': ['+.example.org']},
    },
    'dns-override-keys': ['enable', 'enhanced-mode', 'nameserver', 'nameserver-policy'],
    'ntp': {'enable': True, 'server': 'time.example.com', 'interval': 60},
    'ntp-override-keys': ['enable', 'server', 'interval'],
    'sniffer': {
        'enable': True,
        'force-domain': ['+.video.example.com'],
        'skip-domain': ['push.example.com'],
        'sniff': {'TLS': {'ports': ['443', '8443']}, 'HTTP': {'ports': ['80', '8080-8880']}},
    },
    'sniffer-override-keys': ['enable', 'force-domain', 'sniff.TLS', 'sniff.HTTP'],
    'tun': {'mtu': 1420, 'strict-route': True, 'dns-hijack': ['any:53', 'tcp://any:53']},
    'tun-override-keys': ['mtu', 'strict-route', 'dns-hijack'],
}


def _panels():
    public_key = 'AAAAC3NzaC1lZDI1NTE5AAAAIAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8g'
    return {
        'servers': [
            {
                'id': 'sample-direct',
                'name': 'Sample direct',
                'transport': 'direct',
                'url': 'https://panel.example.net:2087',
                'fingerprint': '11' * 32,
                'visitorProfiles': {'1': 7, '2': 9},
                'group': '家里',
            },
            {
                'id': 'sample-ssh',
                'name': 'Sample over SSH',
                'transport': 'ssh',
                'sshHost': 'ssh.example.net',
                'sshPort': 2222,
                'sshUser': 'sample',
                'sshHostKey': f'ssh-ed25519 {public_key}',
                'panelAddress': '127.0.0.1:2087',
            },
        ],
        'secrets': {
            'sample-direct': {'token': 'sample-token'},
            'sample-ssh': {'token': 'sample-token-ssh', 'privateKey': 'not a real private key'},
        },
        'extras': {
            'sample-direct': {
                'region': 'jp',
                'clock': 'both',
                'hour12': True,
                'layout': [
                    {
                        'app': {'type': 'function', 'id': 'files'},
                        'frame': [40.0, 60.0, 720.0, 480.0],
                        'zoomed': False,
                        'minimized': False,
                    }
                ],
                'folders': ['', '/srv/app'],
                'plan': {'limitGb': 1000.0, 'resetDay': 15, 'uploadOnly': True},
            }
        },
        'knownHosts': {
            'ssh.example.net:2222': {
                'keyType': 'ssh-ed25519',
                'fingerprint': 'SHA256:' + 'A' * 43,
                'addedAt': '2026-12-01T00:00:00.000Z',
                'hostKey': f'ssh-ed25519 {public_key}',
            }
        },
    }


def used_plan(base, platform):
    plan = _used_plan(base, platform)
    if platform in ('android', 'ios'):
        # What only the desktop has.
        for name in ('panels', 'oldUsage', 'window'):
            del plan[name]
        del plan['settings']['hotKeyActions']
        if platform == 'ios':
            # A simulator has no tunnel to send anything through.
            del plan['sites']
        del plan['settings']['appSettingProps']['recordsUsage']
    return plan


def _used_plan(base, platform):
    return {
        'kind': 'used',
        'platform': platform,
        'subscriptions': [
            {
                'url': f'{base}/sub/main',
                'edit': {
                    'autoUpdateDuration': 6 * 3600,
                    'exitTargets': {'自定义出口': 'Streaming'},
                    'overrides': _OVERRIDES,
                },
            },
            {
                'url': f'{base}/sub/age',
                'label': '加密的订阅',
                'ageSecretKey': AGE_KEY,
                'edit': {'autoUpdate': False},
            },
        ],
        'file': {'label': '本地文件', 'from': f'{base}/sub/plain'},
        'links': [
            f'vless://{UUID}@link.example.net:443?security=tls&sni=www.example.com&type=tcp#Shared',
        ],
        'scripts': [
            {
                'label': '本地脚本',
                'content': "function main(config) {\n  config.mode = 'rule';\n  return config;\n}\n",
                'usedBy': '本地文件',
            },
            {'label': 'Remote script', 'url': f'{base}/scripts/remote.js'},
        ],
        'globalRules': [
            'DOMAIN-SUFFIX,ads.example.com,REJECT',
            'IP-CIDR,198.51.100.0/24,DIRECT,no-resolve',
            'PROCESS-NAME,sample-app,DIRECT',
        ],
        'disabledGlobalRule': 0,
        'profileRules': ['DOMAIN-KEYWORD,intranet,DIRECT'],
        'exitRules': ['DOMAIN-SUFFIX,stream.example.com,自定义出口'],
        'customProxies': [
            {
                'name': '自填 SS',
                'type': 'ss',
                'server': 'own.example.net',
                'port': 8388,
                'cipher': 'aes-128-gcm',
                'password': 'sample-password',
            },
            {
                'name': 'Own front',
                'type': 'socks5',
                'server': 'front.example.net',
                'port': 1080,
                'username': 'sample-user',
                'password': 'sample-password',
            },
        ],
        'ruleSets': [
            {'label': 'Ads', 'url': f'{base}/rules/ads.yaml'},
            {'label': 'CDN', 'url': f'{base}/rules/cdn.txt'},
            {'label': '本地规则集', 'content': 'payload:\n  - DOMAIN-SUFFIX,local.example.com\n'},
        ],
        'iconSets': {
            'url': f'{base}/icons.json',
            'file': {
                'name': '本地图标.json',
                'content': '{"name": "本地图标", "icons": [{"name": "a", "url": "%s/icons/a.png"}]}' % base,
            },
        },
        'custom': {
            'label': '手动配置',
            'groups': [
                {
                    'name': '手动选择',
                    'type': 'select',
                    'proxies': ['自动挑', '自填 SS', 'Own front'],
                    'icon': f'{base}/icons/0.png',
                },
                {
                    'name': '自动挑',
                    'type': 'url-test',
                    'proxies': ['自填 SS'],
                    'use': ['本地文件'],
                    'url': 'http://probe.example.com/generate_204',
                    'interval': 300,
                    'tolerance': 50,
                    'lazy': True,
                    'filter': '(?i)tokyo',
                },
                {
                    'name': '轮着来',
                    'type': 'load-balance',
                    'proxies': ['自填 SS', 'Own front'],
                    'strategy': 'consistent-hashing',
                },
            ],
            'rules': [
                'DOMAIN-SUFFIX,video.example.com,轮着来',
                'RULE-SET,Ads,REJECT',
                'MATCH,手动选择',
            ],
            'dialer': {'proxy': '自填 SS', 'target': 'Own front'},
            'overrides': {
                **_OVERRIDES,
                'proxy-providers': {
                    '本地文件': {
                        'health-check': {'url': 'http://probe.example.com/generate_204', 'interval': 600},
                        'filter': '(?i)tokyo|singapore',
                        'override': {'additional-prefix': '[本地] ', 'udp': True},
                    }
                },
            },
        },
        'panels': _panels(),
        'connect': True,
        'pick': {'first': 1, 'unfold': True},
        'renameOnUpdate': True,
        'sites': [
            'http://news.example.com/bytes/300000',
            'http://video.example.com/bytes/900000',
            'http://cdn.example.org/bytes/120000',
        ],
        'oldUsage': {
            'days': [1, 2, 20, 50, 100, 400],
            'apps': {'Sample Browser': '/opt/sample/browser', 'sample-chat': ''},
            'sites': ['news.example.com', 'video.example.com', ''],
            'nodes': ['Tokyo 01', 'DIRECT'],
        },
        'nodeUsage': {
            'Tokyo 01': {'up': 123456789, 'down': 9876543210},
            'Seoul HY2': {'up': 1024, 'down': 2048},
        },
        'nodeExits': {
            'Tokyo 01': {'country': 'JP', 'latitude': 35.68, 'longitude': 139.69, 'relayed': True},
            'Los Angeles SS': {'country': 'US'},
        },
        'quotas': {
            '127.0.0.1': {'resetDay': 31, 'limitGb': 500.0, 'days': {3: 1234567890, 40: 987654321}},
            'la.example.net': {'resetDay': 1, 'limitGb': 1024.5, 'days': {}},
        },
        'ipQuality': [
            {'ip': '203.0.113.7', 'source': 'ipApiCom', 'type': 'hosting', 'organization': 'Sample Hosting', 'asn': 64500, 'isVpn': True},
            {'ip': '2001:db8::7', 'source': 'ipQuery', 'type': 'residential'},
        ],
        'skippedUpdate': 'concord-v9.9.9',
        'dav': {
            'uri': f'{base}/dav',
            'user': 'sample-user',
            'password': 'sample-password',
            'fileName': 'sample-backup.zip',
        },
        'settings': _settings(platform),
        'mode': 'direct',
        'window': [60.0, 40.0, 1040.0, 700.0],
        'backup': {'password': 'sample-password'},
    }


def killed_plan(base, platform):
    """The same, still connected when the machine loses power."""
    plan = {**used_plan(base, platform), 'kind': 'killed', 'mode': 'rule', 'stay': True}
    plan['settings']['appSettingProps']['protectionPaused'] = False
    return plan


def grown_plan(base, platform):
    """The same, less what a library of schema 18 had no place for."""
    plan = {**used_plan(base, platform), 'kind': 'grown', 'ipQuality': []}
    # A profile with a script used to leave every global rule out.
    plan['skippedRules'] = 1 + len(plan['globalRules'])
    plan['subscriptions'][1] = {
        'url': f'{base}/sub/plain',
        'label': '加密的订阅',
        'edit': {'autoUpdate': False},
    }
    return plan


PLANS = {'fresh': fresh_plan, 'used': used_plan, 'killed': killed_plan, 'grown-18': grown_plan}
