import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notice_sathi/services/notice_engine.dart';
import 'package:notice_sathi/services/pdf_download.dart';

void main() {
  test('Accepts public HTTPS PDF URLs and rejects unsupported schemes', () {
    expect(publicPdfUri('https://www.w3.org/notice.pdf').host, 'www.w3.org');
    for (final url in [
      'http://example.org/file.pdf',
      'https://localhost/file.pdf',
      'https://admin:password@example.org/file.pdf',
      'https://example.org:8443/file.pdf',
    ]) {
      expect(() => publicPdfUri(url), throwsA(isA<NoticeFailure>()));
    }
  });

  test('Blocks private IPv4, IPv6, loopback and transition addresses', () {
    for (final address in [
      '127.0.0.1',
      '10.1.2.3',
      '172.18.0.1',
      '192.168.0.1',
      '169.254.169.254',
      '100.100.1.1',
      '::1',
      'fc00::1',
      'fe80::1',
      '::ffff:10.0.0.1',
      '2002:0a00:1::1',
    ]) {
      expect(
        isPublicAddress(InternetAddress(address)),
        isFalse,
        reason: address,
      );
    }
    expect(isPublicAddress(InternetAddress('1.1.1.1')), isTrue);
    expect(isPublicAddress(InternetAddress('2606:4700:4700::1111')), isTrue);
  });
}
