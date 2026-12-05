import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'gemini_service.dart';
import 'notice_engine.dart';

const _limit = 10 * 1024 * 1024;
const _badLink = NoticeFailure(
  'Use a public HTTPS link to a direct PDF, or choose a photo of the notice.',
);

Uri publicPdfUri(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      value.length > 4000 ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !uri.host.contains('.') ||
      uri.host.toLowerCase().endsWith('.local')) {
    throw _badLink;
  }
  return uri;
}

bool isPublicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 16) {
    // Require global unicast. Exclude transition and special-purpose ranges.
    return bytes[0] & 0xe0 == 0x20 &&
        !(bytes[0] == 0x20 && bytes[1] == 0x02) &&
        !(bytes[0] == 0x20 &&
            bytes[1] == 0x01 &&
            (bytes[2] < 2 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) &&
        !(bytes[0] == 0x3f && bytes[1] == 0xff);
  }
  final [a, b, c, _] = bytes.toList();
  return a > 0 &&
      a < 224 &&
      a != 10 &&
      a != 127 &&
      !(a == 100 && b >= 64 && b <= 127) &&
      !(a == 169 && b == 254) &&
      !(a == 172 && b >= 16 && b <= 31) &&
      !(a == 192 &&
          (b == 168 ||
              (b == 0 && (c == 0 || c == 2)) ||
              (b == 88 && c == 99))) &&
      !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
      !(a == 203 && b == 0 && c == 113);
}

Future<GeminiAttachment> downloadPdf(String url) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, _, _) async {
    final addresses = await InternetAddress.lookup(uri.host);
    if (addresses.isEmpty ||
        addresses.any((address) => !isPublicAddress(address))) {
      throw _badLink;
    }
    // Pin the DNS result while retaining the original hostname for TLS and SNI.
    final address =
        addresses
            .where((ip) => ip.type == InternetAddressType.IPv4)
            .firstOrNull ??
        addresses.first;
    final connection = await Socket.startConnect(address, uri.port);
    Socket? connected;
    var canceled = false;
    final tls = connection.socket.then<Socket>((socket) async {
      if (canceled) {
        socket.destroy();
        throw const SocketException('Download canceled.');
      }
      connected = socket;
      return SecureSocket.secure(socket, host: uri.host);
    });
    return ConnectionTask.fromSocket<Socket>(tls, () {
      canceled = true;
      connected?.destroy();
      connection.cancel();
    });
  };
  try {
    return await _download(client, url).timeout(const Duration(seconds: 35));
  } on NoticeFailure {
    rethrow;
  } on TimeoutException {
    throw const NoticeFailure(
      'The PDF download timed out. Check your connection and retry.',
    );
  } catch (_) {
    throw const NoticeFailure(
      'Could not download this PDF. Check the link or choose a photo.',
    );
  } finally {
    client.close(force: true);
  }
}

Future<GeminiAttachment> _download(HttpClient client, String url) async {
  var uri = publicPdfUri(url);
  for (var hop = 0; hop <= 4; hop++) {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    if (response.isRedirect) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.listen(null).cancel();
      if (location == null) throw _badLink;
      uri = publicPdfUri(uri.resolve(location).toString());
      continue;
    }
    if (response.statusCode != 200) throw _badLink;
    if (response.contentLength > _limit) {
      throw const NoticeFailure('Choose a PDF up to 10 MiB.');
    }
    final output = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (output.length + chunk.length > _limit) {
        throw const NoticeFailure('Choose a PDF up to 10 MiB.');
      }
      output.add(chunk);
    }
    final bytes = output.takeBytes();
    final footer = String.fromCharCodes(
      bytes.skip(bytes.length > 1024 ? bytes.length - 1024 : 0),
    );
    if (bytes.length < 8 ||
        String.fromCharCodes(bytes.take(5)) != '%PDF-' ||
        !footer.contains('%%EOF')) {
      throw _badLink;
    }
    return GeminiAttachment(bytes: bytes, mimeType: 'application/pdf');
  }
  throw _badLink;
}
