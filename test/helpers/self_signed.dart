import 'dart:convert';
import 'dart:io';

// A throwaway self-signed certificate for 127.0.0.1, made for these tests only.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBoDCCAUagAwIBAgIUTAaOziE8VvWQcRe56toM6f9jAN4wCgYIKoZIzj0EAwIw
HDEaMBgGA1UEAwwRTXludHJhIHRlc3QgcGFuZWwwIBcNMjYxMjA2MDQyMTE5WhgP
MjEyNjExMTIwNDIxMTlaMBwxGjAYBgNVBAMMEU15bnRyYSB0ZXN0IHBhbmVsMFkw
EwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAETcSxwD+CdykQSrUxjafhRYgnWDd2LXzc
jKJ7CUcikITqPELYCpPrMp0dSW4kMZ8QXp+iomPgkvWSk06imUzi7aNkMGIwHQYD
VR0OBBYEFF8VauTBaANqs/GNSS7NmLyUGYBlMB8GA1UdIwQYMBaAFF8VauTBaANq
s/GNSS7NmLyUGYBlMA8GA1UdEwEB/wQFMAMBAf8wDwYDVR0RBAgwBocEfwAAATAK
BggqhkjOPQQDAgNIADBFAiEAmdBUJrvfQflaQto3UgukXKur31y8LSW26VmzXVrr
UNkCIFGSGztWGnkVmkeyjo/UAVX81Sik1yvGY/2GsQRkIXvg
-----END CERTIFICATE-----
''';
const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg01jy9SSl8LqZ5CZY
TkOt2ymv1rsECJt4QEzzbyF3LHihRANCAARNxLHAP4J3KRBKtTGNp+FFiCdYN3Yt
fNyMonsJRyKQhOo8QtgKk+synR1JbiQxnxBen6KiY+CS9ZKTTqKZTOLt
-----END PRIVATE KEY-----
''';

Future<HttpServer> bindSelfSigned() => HttpServer.bindSecure(
  InternetAddress.loopbackIPv4,
  0,
  SecurityContext()
    ..useCertificateChainBytes(utf8.encode(_certificate))
    ..usePrivateKeyBytes(utf8.encode(_key)),
);
