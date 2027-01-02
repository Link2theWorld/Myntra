import 'dart:io';

import 'package:fl_clash/common/cidr.dart';
import 'package:fl_clash/common/punycode.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';

/// Endings that people register names under, such as `example.co.uk`.
final _registries = _words('''
  ac.cn com.cn edu.cn gov.cn mil.cn net.cn org.cn
  com.hk edu.hk gov.hk idv.hk net.hk org.hk com.mo edu.mo gov.mo net.mo org.mo
  com.tw edu.tw gov.tw idv.tw net.tw org.tw
  ac.jp ad.jp co.jp ed.jp go.jp gr.jp lg.jp ne.jp or.jp
  ac.kr co.kr go.kr ne.kr or.kr pe.kr re.kr
  ac.uk co.uk gov.uk ltd.uk me.uk net.uk nhs.uk org.uk plc.uk sch.uk
  com.au edu.au gov.au id.au net.au org.au
  ac.nz co.nz geek.nz govt.nz net.nz org.nz
  com.sg edu.sg gov.sg net.sg org.sg com.my edu.my gov.my net.my org.my
  ac.id co.id go.id my.id or.id sch.id web.id ac.th co.th go.th in.th or.th
  com.vn edu.vn gov.vn net.vn org.vn com.ph edu.ph gov.ph net.ph org.ph
  ac.in co.in edu.in firm.in gen.in gov.in ind.in net.in nic.in org.in res.in
  com.pk edu.pk gov.pk net.pk org.pk com.bd edu.bd gov.bd net.bd org.bd
  ac.ir co.ir gov.ir net.ir org.ir sch.ir com.sa edu.sa gov.sa net.sa org.sa
  ac.ae co.ae gov.ae net.ae org.ae ac.il co.il gov.il net.il org.il
  bel.tr com.tr edu.tr gen.tr gov.tr net.tr org.tr
  com.ua edu.ua gov.ua in.ua kiev.ua net.ua org.ua pp.ua
  com.ru msk.ru net.ru org.ru pp.ru spb.ru
  com.pl edu.pl gov.pl net.pl org.pl waw.pl
  com.br edu.br gov.br net.br org.br com.ar edu.ar gob.ar net.ar org.ar
  com.mx edu.mx gob.mx net.mx org.mx com.co edu.co gov.co net.co org.co
  com.pe edu.pe gob.pe net.pe org.pe com.bo com.do com.ec com.gt com.py com.uy
  com.ve co.cr com.ni com.pa com.sv
  com.es edu.es gob.es nom.es org.es com.pt edu.pt gov.pt org.pt
  asso.fr com.fr gouv.fr co.at or.at co.hu com.cy com.gr com.mt com.ro
  com.by com.ge com.kz com.uz
  ac.za co.za gov.za net.za org.za com.gh com.ng gov.ng co.ke or.ke co.tz co.ug
  co.zw com.eg edu.eg gov.eg co.ma com.ly
  com.bh com.jo com.kw com.lb com.om com.qa com.kh com.lk com.mm com.np
  cn.com uk.com us.com dpdns.org eu.org qzz.io us.kg
''');

/// Hosts under which every name belongs to somebody else.
final _sharedHosts = {
  ..._words('''
    akamai.net akamaiedge.net akamaihd.net akamaized.net edgekey.net
    edgesuite.net azureedge.net azurefd.net b-cdn.net cdn77.org cloudfront.net
    fastly.net fastlylb.net kxcdn.com llnwd.net stackpathcdn.com
    clouddn.com kunlunaq.com qiniucdn.com qiniudns.com upaiyun.com wscdns.com
    deno.dev fly.dev netlify.app now.sh onrender.com pages.dev r2.dev surge.sh
    up.railway.app vercel.app workers.dev
    github.dev github.io githubusercontent.com gitee.io gitlab.io
    glitch.me repl.co replit.app replit.dev stackblitz.io
    framer.app gitbook.io hf.space notion.site readthedocs.io streamlit.app
    webflow.io wixsite.com myshopify.com blogspot.com
    appspot.com cloudfunctions.net firebaseapp.com googleusercontent.com
    run.app web.app azurestaticapps.net azurewebsites.net herokuapp.com
    supabase.co
    duckdns.org ngrok-free.app ngrok.app ngrok.io no-ip.org trycloudflare.com
  '''),
  ..._storageHosts,
};

/// Shared hosts with regions in between, where a name can hold others' too.
final _storageHosts = _words('''
  aliyuncs.com amazonaws.com backblazeb2.com bcebos.com digitaloceanspaces.com
  linodeobjects.com myhuaweicloud.com myqcloud.com r2.cloudflarestorage.com
  volces.com wasabisys.com windows.net
''');

/// The endings longer than two letters that people do type on their own.
final _endings = _words('''
  academy agency app art asia bank bet bid biz blog cafe cam cat center chat
  city click cloud club codes com company cool design dev digital edu email
  finance fun fyi games gov group guru help host icu inc info ink int jobs life
  link live llc love ltd market media mil mobi moe monster name net network news
  ninja one online org page party photo pics plus press pro pub red rocks run
  shop site social space store stream studio systems team tech tel tips today
  tools top travel uno video vip wang wiki win work world wtf xxx xyz zip zone
''');

final _localEndings = _words(
  'home.arpa internal intranet lan local localdomain localhost',
);

Set<String> _words(String text) => text.trim().split(RegExp(r'\s+')).toSet();

const _loopbackPrefixes = ['0.0.0.0/8', '127.0.0.0/8'];

const _maxDomain = 253;
const _maxLabel = 63;
const _shortestPrefix = 8;
const _addressBits = 32;

final _scheme = RegExp('^(?:[a-z][a-z0-9+.-]*:)*//');
final _path = RegExp(r'[/?#\\].*$', dotAll: true);
final _port = RegExp(r':\d*$');
final _subsites = RegExp(r'^(?:[*+]?\.)+|\.+$');
final _range = RegExp(r'^[\d.]+/\d+$');
final _label = RegExp(r'^[a-z0-9_](?:[a-z0-9_-]*[a-z0-9_])?$');
final _writtenLabel = RegExp(r'^[\p{L}\p{M}\p{N}_-]+$', unicode: true);
final _number = RegExp(r'^\d+$');
final _country = RegExp(r'^[a-z]{2}$');

enum SiteKind { site, address, range, lan, tooWide, invalid }

class SiteAddress {
  final SiteKind kind;

  /// The name as it was asked for, `www.` included.
  final String host;

  final String site;

  /// What was registered, such as `example.com` for `cdn.a.example.com`. On a
  /// shared host that is [site] itself.
  final String main;

  const SiteAddress._(this.kind, this.host, {String? site, String? main})
    : site = site ?? host,
      main = main ?? site ?? host;

  bool get isUsable =>
      kind == SiteKind.site ||
      kind == SiteKind.address ||
      kind == SiteKind.range;
}

/// Reads what was typed or pasted, from a bare name to a whole link.
SiteAddress parseSiteAddress(String text) {
  final typed = halfWidth(text).toLowerCase();
  if (_range.hasMatch(typed)) {
    return _parseRange(typed);
  }
  var host = typed.replaceFirst(_scheme, '').replaceFirst(_path, '');
  host = host
      .substring(host.lastIndexOf('@') + 1)
      .replaceFirst(_port, '')
      .trim()
      .replaceAll(_subsites, '');
  if (isCidr('$host/$_addressBits') && !host.contains(':')) {
    return _isLocal('$host/$_addressBits')
        ? SiteAddress._(SiteKind.lan, host)
        : SiteAddress._(SiteKind.address, host);
  }
  return _parseDomain(host);
}

SiteAddress _parseRange(String typed) {
  final [address, bits] = typed.split('/');
  if (!isCidr(typed)) {
    return SiteAddress._(SiteKind.invalid, typed);
  }
  final prefix = int.parse(bits);
  final mask = prefix == 0 ? 0 : -1 << (_addressBits - prefix);
  final value = InternetAddress(
    address,
  ).rawAddress.fold(0, (value, octet) => value << 8 | octet);
  final start = [
    for (var shift = 24; shift >= 0; shift -= 8) (value & mask) >> shift & 0xFF,
  ].join('.');
  final range = '$start/$prefix';
  if (_isLocal(range)) {
    return SiteAddress._(SiteKind.lan, range);
  }
  if (prefix < _shortestPrefix) {
    return SiteAddress._(SiteKind.tooWide, range);
  }
  return prefix == _addressBits
      ? SiteAddress._(SiteKind.address, start)
      : SiteAddress._(SiteKind.range, range);
}

bool _isLocal(String cidr) =>
    [...lanPrefixes, ..._loopbackPrefixes].any((lan) => cidrWithin(cidr, lan));

SiteAddress _parseDomain(String typed) {
  final labels = <String>[];
  for (final written in typed.split('.')) {
    final label =
        written.runes.every((rune) => rune < firstEncodedRune) ||
            !_writtenLabel.hasMatch(written)
        ? written
        : '$punycodePrefix${punycodeEncode(written)}';
    if (label.length > _maxLabel || !_label.hasMatch(label)) {
      return SiteAddress._(SiteKind.invalid, typed);
    }
    labels.add(label);
  }
  final host = labels.join('.');
  if (host.length > _maxDomain || _number.hasMatch(labels.last)) {
    return SiteAddress._(SiteKind.invalid, typed);
  }
  if (_localEndings.any((ending) => isSiteUnder(host, ending))) {
    return SiteAddress._(SiteKind.lan, host);
  }
  if (_isEnding(host)) {
    return SiteAddress._(SiteKind.tooWide, host);
  }
  if (labels.length == 1) {
    return SiteAddress._(SiteKind.invalid, typed);
  }
  final rest = labels.skip(1).join('.');
  final isOwned =
      rest.contains('.') &&
      !_registries.contains(rest) &&
      !_sharedHosts.contains(rest);
  final site = labels.first == 'www' && isOwned ? rest : host;
  return SiteAddress._(
    SiteKind.site,
    host,
    site: site,
    main: _mainDomain(site),
  );
}

bool _isEnding(String domain) => domain.contains('.')
    ? _registries.contains(domain)
    : _country.hasMatch(domain) || _endings.contains(domain);

String _mainDomain(String site) {
  if (_sharedHosts.any((host) => isSiteUnder(site, host))) {
    return site;
  }
  final labels = site.split('.');
  final ending = labels.sublist(labels.length - 2).join('.');
  final kept = _registries.contains(ending) ? 3 : 2;
  return labels.sublist(labels.length - kept).join('.');
}

/// Where most sites have the page that a bare domain opens. Null for a name
/// that is no domain of its own.
String? wwwOf(String domain) {
  final www = 'www.$domain';
  final SiteAddress(:site, :main) = parseSiteAddress(www);
  final isOwn =
      site == domain &&
      main == domain &&
      !_sharedHosts.any((host) => isSiteUnder(domain, host));
  return isOwn ? www : null;
}

bool isSiteUnder(String site, String parent) =>
    site == parent || site.endsWith('.$parent');

/// Whether a rule for [site] can be written as it stands, which its lines and
/// their order rely on.
bool isRuleSite(String site) {
  final parsed = parseSiteAddress(site);
  return parsed.isUsable && parsed.host == site;
}

bool isSiteAddress(String site) =>
    _number.hasMatch(site.split('/').first.split('.').last);

enum DirectRefusal { checksAddress, sharedHost, address }

/// Why [site] must not see the real address; null when it may.
DirectRefusal? directRefusalOf(String site, {required bool exact}) {
  if (isSiteAddress(site)) {
    return DirectRefusal.address;
  }
  if (concordSafeguardedDomains.any((domain) => isSiteUnder(site, domain))) {
    return DirectRefusal.checksAddress;
  }
  final holdsOthers =
      _sharedHosts.any((host) => isSiteUnder(host, site)) ||
      _storageHosts.any((host) => isSiteUnder(site, host));
  return !exact && holdsOthers ? DirectRefusal.sharedHost : null;
}
